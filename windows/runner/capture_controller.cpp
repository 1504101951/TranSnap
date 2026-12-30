#include "capture_controller.h"

#include <commctrl.h>
#include <flutter/method_result_functions.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <stdexcept>
#include <utility>

#include "channel_values.h"
#include "channel_work.h"
#include "clipboard.h"
#include "image_io.h"
#include "message_window.h"
#include "ocr.h"
#include "screenshot_controller.h"
#include "text_encoding.h"

namespace {

using V = flutter::EncodableValue;
using List = flutter::EncodableList;
using Region = std::unique_ptr<std::remove_pointer_t<HRGN>, decltype(&::DeleteObject)>;
using channel_values::Get;
using channel_values::Require;
using namespace std::chrono_literals;

CaptureTarget Resolve(const Display& display, const flutter::EncodableMap& args,
                      const flutter::EncodableMap& preferences) {
  CaptureTarget target{};
  target.display = display;
  const auto kind = Require<std::string>(args, "kind");
  target.scrolling = Require<bool>(args, "scrolling");
  target.live = Require<bool>(args, "live");
  target.recording = !target.scrolling && (!target.live || Get<bool>(preferences, protocol::kLiveRecordingKey).value_or(true));
  target.automatic = target.scrolling &&
      Get<std::string>(preferences, protocol::kScrollCaptureModeKey) == protocol::kScrollAutomatic;
  if (target.scrolling && (kind != protocol::kTargetRegion || target.live)) {
    throw std::invalid_argument("请选择长截图区域。");
  }
  const auto& area = display.bounds;
  const RECT full{0, 0, area.right - area.left, area.bottom - area.top};
  target.region = full;
  if (kind == protocol::kTargetRegion) {
    const long x = std::lround(Require<double>(args, "x"));
    const long y = std::lround(Require<double>(args, "y"));
    const long width = std::lround(Require<double>(args, "width"));
    const long height = std::lround(Require<double>(args, "height"));
    if (width < 1 || height < 1 || x < 0 || y < 0 || x > full.right - width || y > full.bottom - height) {
      throw std::invalid_argument("请在同一显示器中选择有效区域。");
    }
    target.region = {x, y, x + width, y + height};
  } else if (kind == protocol::kTargetApplication) {
    target.application = Require<std::string>(args, "applicationID");
    if (target.application.empty()) throw std::invalid_argument("请选择要采集的应用。");
  } else if (kind != protocol::kTargetDisplay) {
    throw std::invalid_argument("采集目标无效。");
  }
  if (!target.live && !target.scrolling) {
    target.delay = Require<int>(args, "delay");
    if (target.delay != 0 && target.delay != 3 && target.delay != 5 && target.delay != 10) {
      throw std::invalid_argument("录制延时参数无效。");
    }
  }
  if (target.recording && target.application.empty() &&
      Get<bool>(preferences, protocol::kRecordingClickEffectEnabledKey).value_or(true)) {
    target.click_effect = Get<std::string>(preferences, protocol::kRecordingClickEffectKey)
                              .value_or(protocol::kEffectOptical);
  }
  return target;
}

std::string NewID() {
  GUID guid{};
  winrt::check_hresult(::CoCreateGuid(&guid));
  return winrt::to_string(winrt::to_hstring(winrt::guid(guid)));
}

bool Confirmed(HWND owner, const wchar_t* title, const wchar_t* content, const wchar_t* stay,
               const wchar_t* leave) {
  TASKDIALOGCONFIG config{};
  config.cbSize = sizeof(config);
  config.hwndParent = owner;
  config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_SIZE_TO_CONTENT;
  config.pszWindowTitle = L"TranSnap";
  config.pszMainInstruction = title;
  config.pszContent = content;
  const TASKDIALOG_BUTTON buttons[] = {{IDCANCEL, stay}, {IDYES, leave}};
  config.pButtons = buttons;
  config.cButtons = static_cast<UINT>(std::size(buttons));
  config.nDefaultButton = IDCANCEL;
  int choice = IDCANCEL;
  if (FAILED(::TaskDialogIndirect(&config, &choice, nullptr, nullptr))) {
    choice = ::MessageBoxW(owner, content, title, MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING);
  }
  return choice == IDYES;
}

}

CaptureController::CaptureController(PlatformBridge& bridge, ScreenshotController& screenshots)
    : bridge_(bridge), screenshots_(screenshots) {
  std::error_code error;
  const auto temp = std::filesystem::temp_directory_path(error);
  if (!error) video_io::ClearClipboardDirectory(temp / protocol::kRecordingClipboardDirectoryName);
}

CaptureController::~CaptureController() {
  lifetime_.reset();
  on_status_ = {};
  Reset(false);
  for (auto& worker : workers_) worker.wait();
}

bool CaptureController::Pending() const { return run_ != nullptr; }

bool CaptureController::Active() const {
  return run_ && (phase_ == protocol::kPhasePreparing || phase_ == protocol::kPhaseRecording ||
                  phase_ == protocol::kPhaseScrolling || phase_ == protocol::kPhasePaused ||
                  phase_ == protocol::kPhaseFinalizing);
}

bool CaptureController::Live() const { return Active() && run_->target.live; }

void CaptureController::Background(std::function<void()> task) {
  std::erase_if(workers_, [](auto& work) { return work.wait_for(0ms) == std::future_status::ready; });
  auto worker = std::make_shared<std::packaged_task<void()>>(std::move(task));
  workers_.push_back(worker->get_future());
  main_thread::Background([worker]() { (*worker)(); });
}

void CaptureController::WarmUp() {
  ++release_;
  if (window_) return;
  AuxiliaryWindow::Options options{protocol::kCaptureEntrypoint, L"采集", 400, 84, "", protocol::kCaptureChannel};
  options.handle = [this](const auto& call, auto& result) {
    try {
      return Handle(call, result);
    } catch (...) {
      if (result) result->Error(protocol::kCaptureFailedError, channel_work::Error());
      return true;
    }
  };
  options.close = [this]() {
    std::weak_ptr<char> active = lifetime_;
    const auto id = id_;
    main_thread::Post([this, active, id]() {
      if (active.expired() || id != id_) return;
      if (!ready_) window_.reset();
      Discard();
    });
  };
  options.present = [this](HWND) {
    ready_ = true;
    if (!run_ || phase_ != protocol::kPhasePreparing) return;
    try {
      Begin();
    } catch (...) {
      Fail(channel_work::Error());
    }
  };
  window_ = std::make_unique<AuxiliaryWindow>(bridge_, std::move(options));
  if (!window_->Open()) {
    window_.reset();
    throw std::runtime_error("采集窗口启动失败。");
  }
}

void CaptureController::Start(const Display& display, const Map& args) {
  if (Pending()) throw std::runtime_error("请先结束或放弃当前采集。");
  const auto target = Resolve(display, args, bridge_.preferences_);
  WarmUp();
  id_ = NewID();
  run_ = std::make_shared<CaptureRun>(target);
  phase_ = protocol::kPhasePreparing;
  waiting_for_editor_ = true;
  screenshots_.HideEditors();
  if (!ready_) return;
  try {
    Begin();
  } catch (...) {
    Reset(true);
    throw;
  }
}

void CaptureController::ShowControls() {
  const auto& display = run_->target.display;
  const auto& work = display.work;
  const auto handle = window_->GetHandle();
  ::ShowWindow(handle, SW_HIDE);
  ::SetWindowLongPtrW(handle, GWL_STYLE, WS_POPUP | WS_CLIPCHILDREN);
  ::SetWindowLongPtrW(handle, GWL_EXSTYLE, WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST);
  ScreenCapture::Exclude(handle);
  const int width = static_cast<int>(std::lround(400 * display.scale));
  const int height = static_cast<int>(std::lround(84 * display.scale));
  Region empty(winrt::check_pointer(::CreateRectRgn(0, 0, 0, 0)), ::DeleteObject);
  winrt::check_bool(::SetWindowRgn(handle, empty.get(), FALSE));
  empty.release();
  winrt::check_bool(::SetWindowPos(handle, HWND_TOPMOST, work.right - width, work.bottom - height,
                                  width, height, SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW));
  controls_visible_ = false;
}

void CaptureController::UpdateBounds(const Map& args) {
  if (!Active()) return;
  const auto& boxes = Require<List>(args, "bounds");
  const double scale = run_->target.display.scale;
  const int diameter = static_cast<int>(std::lround(2 * Require<double>(args, "radius") * scale));
  Region region(winrt::check_pointer(::CreateRectRgn(0, 0, 0, 0)), ::DeleteObject);
  for (const auto& item : boxes) {
    const auto& box = std::get<List>(item);
    const auto edge = [&box, scale](size_t n) { return static_cast<int>(std::lround(std::get<double>(box.at(n)) * scale)); };
    Region bubble(winrt::check_pointer(::CreateRoundRectRgn(edge(0), edge(1), edge(2) + 1, edge(3) + 1,
                                                           diameter, diameter)), ::DeleteObject);
    if (::CombineRgn(region.get(), region.get(), bubble.get(), RGN_OR) == ERROR) winrt::throw_last_error();
  }
  const auto handle = window_->GetHandle();
  winrt::check_bool(::SetWindowRgn(handle, region.get(), TRUE));
  region.release();
  controls_visible_ = true;
}

void CaptureController::Begin() {
  const auto appearance = bridge_.AppearanceSnapshot(window_->GetHandle());
  const auto accent = Require<int64_t>(appearance, bridge_.PrefersDark() ? protocol::kAccentDarkKey :
                                                                      protocol::kAccentLightKey);
  decorations_ = std::make_unique<CaptureDecorations>(run_->target, static_cast<UINT32>(accent));
  ShowControls();
  if (run_->target.scrolling) scroll_exclusion_.emplace();
  countdown_ = run_->target.delay;
  deadline_ = ::GetTickCount64() + static_cast<ULONGLONG>(countdown_) * 1000;
  Notify();
  Tick();
}

void CaptureController::Launch() {
  launching_ = true;
  auto run = run_;
  std::weak_ptr<char> alive = lifetime_;
  Background([this, alive, run, id = id_]() {
    auto post = [this, alive, run](auto callback) {
      main_thread::Post([this, alive, run, callback = std::move(callback)]() mutable {
        if (alive.expired() || run->cancel || run != run_) return;
        try {
          callback();
        } catch (...) {
          Fail(channel_work::Error());
        }
      });
    };
    try {
      auto completed = run->Execute(id,
          [this, post](std::vector<CaptureSurface> surfaces) {
            post([this, surfaces = std::move(surfaces)]() mutable { Started(std::move(surfaces)); });
          },
          [this, run, post](Map frame) {
            auto pending = std::make_shared<std::promise<Map>>();
            auto future = pending->get_future();
            post([this, pending, frame = std::move(frame)]() mutable {
              auto failed = [pending](const std::string& error) {
                pending->set_value(Map{{V("error"), V(error)}});
              };
              window_->Invoke(protocol::kAnalyzeScrollFrame, V(std::move(frame)),
                  std::make_unique<flutter::MethodResultFunctions<V>>(
                      [pending, failed](const V* response) {
                        if (response && std::holds_alternative<Map>(*response)) {
                          pending->set_value(std::get<Map>(*response));
                        } else {
                          failed("长截图分析未返回结果。");
                        }
                      },
                      [failed](const std::string& code, const std::string& text, const V*) {
                        failed(text.empty() ? code : text);
                      },
                      [failed]() { failed("长截图分析不可用。"); }));
            });
            const auto timeout = ::GetTickCount64() + 16000;
            while (future.wait_for(20ms) != std::future_status::ready) {
              if (run->cancel) throw std::runtime_error("长截图已放弃。");
              if (::GetTickCount64() >= timeout) throw std::runtime_error("长截图分析超时。");
            }
            return future.get();
          },
          [this, post](ScrollUpdate update) {
            post([this, update = std::move(update)]() mutable { Scrolled(std::move(update)); });
          });
      if (run->cancel) return;
      post([this, completed = std::move(completed)]() mutable { Finished(std::move(completed)); });
    } catch (...) {
      post([this, error = channel_work::Error()]() { Fail(error); });
    }
  });
}

void CaptureController::Started(std::vector<CaptureSurface> surfaces) {
  if (run_->live) {
    overlay_ = std::make_unique<LiveOverlay>(surfaces, *run_->live, bridge_.PrefersDark());
    LiveCommand(protocol::kLiveStart);
    RecognizeLive(std::move(surfaces));
  }
  waiting_for_editor_ = false;
  screenshots_.Close();
  phase_ = run_->target.scrolling ? protocol::kPhaseScrolling : protocol::kPhaseRecording;
  height_ = run_->target.region.bottom - run_->target.region.top;
  Notify();
}

void CaptureController::LiveCommand(const std::string& action, const std::string& failure) {
  if (!overlay_) return;
  Map arguments{{V("action"), V(action)}, {V("generation"), V(++generation_)}};
  if (!failure.empty()) arguments.emplace(V("failure"), V(failure));
  if (action == protocol::kLiveStart || action == protocol::kLiveResume) {
    run_->live->Change(generation_);
  } else if (action == protocol::kLivePause) {
    run_->live->Change(0);
    overlay_->Apply({});
  } else {
    run_->live->Close();
    overlay_.reset();
    live_status_.clear();
  }
  bridge_.platform_->InvokeMethod(protocol::kLiveRegionCommand, std::make_unique<V>(std::move(arguments)));
}

void CaptureController::RecognizeLive(std::vector<CaptureSurface> surfaces) {
  std::weak_ptr<char> alive = lifetime_;
  Background([this, alive, run = run_, surfaces = std::move(surfaces)]() {
    while (auto frame = run->live->Next()) {
      const int generation = frame->generation;
      Map sample{{V("generation"), V(generation)}};
      bool success = false;
      try {
        std::vector<ocr::Block> paragraphs;
        if (surfaces.size() == 1) {
          paragraphs = run->recognizer->Recognize(frame->pixels);
        } else {
          for (const auto& surface : surfaces) {
            if (run->cancel || run->stop || generation != run->live->Generation()) break;
            const auto& area = surface.pixels;
            auto slice = frame->pixels.Crop(area.left, area.top, area.right - area.left, area.bottom - area.top);
            for (auto& block : run->recognizer->Recognize(slice, area.left, area.top)) {
              paragraphs.push_back(std::move(block));
            }
          }
        }
        ocr::ReadingOrder(paragraphs, surfaces.front().scale);
        sample.emplace(V("blocks"), V(ocr::Encode(paragraphs)));
        success = true;
      } catch (...) {
        sample.emplace(V("failure"), V(channel_work::Error()));
      }
      if (!run->live->Complete(std::move(*frame), success)) continue;
      main_thread::Post([this, alive, run, generation, sample = std::move(sample)]() mutable {
        if (alive.expired() || run != run_ || !overlay_ || generation != generation_) return;
        bridge_.platform_->InvokeMethod(protocol::kLiveRegionOcr, std::make_unique<V>(std::move(sample)));
      });
    }
  });
}

void CaptureController::PublishLive(const Map& args) {
  if (!overlay_ || Get<int>(args, "generation") != generation_ ||
      Get<std::string>(args, "phase") != protocol::kLiveRunning) return;
  overlay_->Apply(Require<List>(args, "overlays"));
  const auto& status = Require<std::string>(args, "status");
  if (live_status_ == status) return;
  live_status_ = status;
  Notify();
}

void CaptureController::Scrolled(ScrollUpdate update) {
  if (phase_ == protocol::kPhaseFinalizing) return;
  height_ = update.height;
  if (update.bottom) phase_ = protocol::kPhasePaused;
  decorations_->Preview(update);
  if (!update.hint.empty()) Hint(update.hint, update.error);
  Notify();
}

void CaptureController::ShowResult() {
  const auto& display = run_->target.display;
  const auto work = display.work;
  const auto handle = window_->GetHandle();
  ::ShowWindow(handle, SW_HIDE);
  ScreenCapture::Exclude(handle, false);
  const int min_height = result_.movie ? 200 : 240;
  window_->SetMinimumSize(600, min_height);
  winrt::check_bool(::SetWindowRgn(handle, nullptr, FALSE));
  ::SetWindowLongPtrW(handle, GWL_STYLE, WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN);
  ::SetWindowLongPtrW(handle, GWL_EXSTYLE, WS_EX_APPWINDOW);
  ::SetWindowTextW(handle, result_.movie ? L"录制结果" : L"长截图结果");
  const auto width = result_.movie ? result_.movie->width : result_.image->width;
  const auto height = result_.movie ? result_.movie->height : result_.image->height;
  const long w = std::min(work.right - work.left, std::max(std::lround(600 * display.scale),
                                                               width + std::lround(64 * display.scale)));
  const long h = std::min(work.bottom - work.top, std::max(std::lround(min_height * display.scale),
                                                               height + std::lround(140 * display.scale)));
  winrt::check_bool(::SetWindowPos(handle, HWND_NOTOPMOST, (work.left + work.right - w) / 2,
                                  (work.top + work.bottom - h) / 2, w, h, SWP_FRAMECHANGED | SWP_SHOWWINDOW));
  ::SetForegroundWindow(handle);
  window_->ApplyTheme();
}

void CaptureController::Finished(CaptureResult result) {
  scroll_exclusion_.reset();
  decorations_.reset();
  if (overlay_) LiveCommand(result.warning.empty() ? protocol::kLiveEnd : protocol::kLiveFailed, result.warning);
  if (!result.movie && !result.image) {
    if (result.warning.empty()) Reset(false);
    else Fail(result.warning);
    return;
  }
  result_ = std::move(result);
  if (result_.movie) {
    phase_ = protocol::kPhaseVideoReady;
    player_ = std::make_unique<VideoPlayer>(*window_->Engine(), result_.movie);
  } else {
    phase_ = protocol::kPhaseImageReady;
  }
  Notify();
  ShowResult();
}

void CaptureController::Fail(std::string message) {
  LiveCommand(protocol::kLiveFailed, message);
  Reset(true);
  message_window::Show(L"无法完成采集操作", Utf16FromUtf8(message), protocol::kAcknowledgeButton,
                       bridge_.PrefersDark());
}

void CaptureController::Reset(bool restore) {
  const bool resume_editor = restore && waiting_for_editor_;
  if (run_) run_->cancel = true;
  LiveCommand(protocol::kLiveDiscard);
  if (exporting_) exporting_->cancel = true;
  exporting_.reset();
  if (copy_reply_) copy_reply_->Error(protocol::kStaleCaptureError, "采集已结束。");
  copy_reply_.reset();
  run_.reset();
  scroll_exclusion_.reset();
  decorations_.reset();
  player_.reset();
  result_ = {};
  phase_ = protocol::kPhaseIdle;
  countdown_ = 0;
  elapsed_ = -1;
  height_ = 0;
  launching_ = false;
  controls_visible_ = false;
  waiting_for_editor_ = false;
  error_.clear();
  saved_.clear();
  kept_ = false;
  id_.clear();
  if (window_) {
    ::ShowWindow(window_->GetHandle(), SW_HIDE);
    Notify();
  }
  if (resume_editor) screenshots_.RestoreEditors();
  if (lifetime_) ScheduleRelease();
}

void CaptureController::ScheduleRelease() {
  if (Pending() || !window_) return;
  std::weak_ptr<char> alive = lifetime_;
  main_thread::After(10000, [this, alive, serial = ++release_]() {
    if (alive.expired() || serial != release_ || Pending()) return;
    ready_ = false;
    window_.reset();
  });
}

void CaptureController::BeforeScreenshot(bool screen) {
  if (waiting_for_editor_) Reset(false);
  if (!screen || !scroll_exclusion_) return;
  ++run_->scroll_revision;
  scroll_exclusion_.reset();
}

void CaptureController::ScreenshotLoaded() {
  if (!Active() || !(run_->scroll_revision.load() & 1)) return;
  try {
    scroll_exclusion_.emplace();
    ++run_->scroll_revision;
  } catch (...) {
    Fail(channel_work::Error());
  }
}

void CaptureController::CompositeScreenshot(PixelImage& image, RECT display) const {
  if (overlay_) overlay_->Composite(image, display);
}

void CaptureController::EditorShown() {
  if (overlay_) overlay_->Hide(true);
}

void CaptureController::EditorClosed() {
  ScreenshotLoaded();
  if (overlay_) {
    try {
      overlay_->Hide(false);
    } catch (...) {
      Fail(channel_work::Error());
    }
  }
  ScheduleRelease();
}

void CaptureController::Stop() {
  if (!Active() || phase_ == protocol::kPhaseFinalizing) return;
  if (waiting_for_editor_) {
    Reset(true);
    return;
  }
  phase_ = protocol::kPhaseFinalizing;
  run_->stop = true;
  LiveCommand(protocol::kLiveEnd);
  Notify();
}

void CaptureController::Mouse(UINT message, POINT point) {
  if (!run_ || (phase_ != protocol::kPhaseScrolling && phase_ != protocol::kPhaseRecording)) return;
  if (!run_->Mouse(message, point)) return;
  std::weak_ptr<CaptureRun> run = run_;
  main_thread::Post([this, run, alive = std::weak_ptr<char>(lifetime_)]() {
    if (alive.expired() || run.expired() || run.lock() != run_ || !decorations_) return;
    Hint("已切换为手动滚动", false);
  });
}

void CaptureController::Refresh() {
  if (window_) window_->ApplyTheme();
  if (!overlay_) return;
  try {
    overlay_->Refresh(bridge_.PrefersDark());
  } catch (...) {
    Fail(channel_work::Error());
  }
}

void CaptureController::Discard() {
  const std::weak_ptr<CaptureRun> run = run_;
  if (AcceptsDiscard() && run.lock() == run_) Reset(true);
}

bool CaptureController::AcceptsDiscard() {
  const bool result = phase_ == protocol::kPhaseVideoReady || phase_ == protocol::kPhaseConverting ||
                      phase_ == protocol::kPhaseImageReady;
  return !result || kept_ ||
         Confirmed(window_->GetHandle(), L"放弃这次结果？", L"结果还没有保存、导出或复制，放弃后无法找回。",
                   L"返回", L"放弃");
}

bool CaptureController::ConfirmQuit() {
  if (!Pending()) return true;
  if (Confirmed(nullptr, Active() ? L"当前采集仍在进行" : L"还有未处理的采集结果",
                L"退出将放弃本次采集和未保存的结果，已保存的文件不受影响。", L"返回采集", L"退出并丢弃")) {
    Reset(false);
    return true;
  }
  if (window_ && !Active()) ::SetForegroundWindow(window_->GetHandle());
  return false;
}

void CaptureController::Tick() {
  if (!run_) return;
  if (Active() && !controls_visible_ && ::GetTickCount64() > deadline_ + 5000) {
    Fail("采集控制气泡未能显示。");
    return;
  }
  if (phase_ == protocol::kPhasePreparing && !launching_) {
    const auto now = ::GetTickCount64();
    const int left = now < deadline_ ? static_cast<int>((deadline_ - now + 999) / 1000) : 0;
    if (left != countdown_) {
      countdown_ = left;
      Notify();
    }
    if (!left && controls_visible_) Launch();
  }
  if (phase_ == protocol::kPhaseRecording) {
    if (overlay_) overlay_->Tick();
    const auto seconds = run_->Elapsed();
    if (decorations_) decorations_->Flow(seconds);
    if (elapsed_ != static_cast<int>(seconds)) {
      elapsed_ = static_cast<int>(seconds);
      Notify();
    }
  }
  if (player_) {
    const auto playing = player_->Playing();
    auto playback_error = player_->Update();
    const bool failed = !playback_error.empty();
    if (failed) error_ = std::move(playback_error);
    if (playing || exporting_ || failed) Notify();
  }
  if (phase_ == protocol::kPhaseImageReady) return;
  std::weak_ptr<char> alive = lifetime_;
  std::weak_ptr<CaptureRun> run = run_;
  const bool idle = player_ && !player_->Playing() && !exporting_;
  main_thread::After(idle ? 100 : 33, [this, alive, run]() {
    if (alive.expired() || run.expired() || run.lock() != run_) return;
    try {
      Tick();
    } catch (...) {
      Fail(channel_work::Error());
    }
  });
}

void CaptureController::Notify() {
  if (window_) window_->Invoke(protocol::kCaptureStateChanged, V(State()));
  if (on_status_) on_status_();
}

void CaptureController::Hint(const std::string& message, bool error) {
  if (!decorations_) return;
  RECT bounds{};
  ::GetWindowRect(window_->GetHandle(), &bounds);
  bounds.top = bounds.bottom - std::lround(40 * run_->target.display.scale);
  decorations_->Hint(message, bounds, error, bridge_.PrefersDark());
  std::weak_ptr<char> alive = lifetime_;
  main_thread::After(error ? 2000 : 1000, [this, alive, serial = ++hint_]() {
    if (!alive.expired() && serial == hint_ && decorations_) decorations_->HideHint();
  });
}

CaptureController::Map CaptureController::State() const {
  Map state{{V("phase"), V(phase_)}};
  if (!run_) return state;
  state.emplace(V("id"), V(id_));
  state.emplace(V(protocol::kCapabilities), V(List{V(protocol::kRecordingCapability), V(protocol::kLiveCapability)}));
  state.emplace(V("previewScale"), V(run_->target.display.scale));
  if (Active()) {
    state.emplace(V("separateControls"), V(true));
    state.emplace(V("kind"), V(run_->target.live ? protocol::kLiveCapability :
                                  run_->target.scrolling ? protocol::kPhaseScrolling : protocol::kPhaseRecording));
    if (run_->target.live) {
      state.emplace(V("recording"), V(run_->target.recording));
      state.emplace(V("detail"), V(live_status_));
    }
    if (countdown_) state.emplace(V("countdown"), V(countdown_));
    state.emplace(V("height"), V(height_));
    state.emplace(V("frames"), V(run_->frames.load()));
    state.emplace(V("elapsed"), V(run_->Elapsed()));
  } else if (result_.image) {
    state.emplace(V("width"), V(result_.image->width));
    state.emplace(V("height"), V(result_.image->height));
    state.emplace(V("frames"), V(result_.frames));
    state.emplace(V("imageBytes"), V(*result_.png));
  } else if (player_) {
    const auto range = player_->Range();
    state.emplace(V("width"), V(result_.movie->width));
    state.emplace(V("height"), V(result_.movie->height));
    state.emplace(V("videoFrames"), V(result_.movie->frames));
    state.emplace(V("trimStart"), V(range.start));
    state.emplace(V("trimEnd"), V(range.end));
    state.emplace(V("duration"), V(range.Duration()));
    state.emplace(V("textureId"), V(player_->Texture()));
    state.emplace(V("position"), V(std::clamp(player_->Position(), 0.0, range.Duration())));
    state.emplace(V("playing"), V(player_->Playing()));
    if (exporting_) {
      state.emplace(V("exporting"), V(exporting_->format));
      if (exporting_->format != protocol::kExportMP4 || !range.Complete(result_.movie->frames)) {
        state.emplace(V("progress"), V(exporting_->progress.load()));
      }
    }
  }
  if (!result_.warning.empty()) state.emplace(V("warning"), V(result_.warning));
  if (!error_.empty()) state.emplace(V("error"), V(error_));
  if (!saved_.empty()) state.emplace(V(saved_key_), V(saved_));
  return state;
}

void CaptureController::SaveVideo(const std::string& format, bool copy, PlatformBridge::Result result) {
  auto job = std::make_shared<video_io::Export>();
  job->source = result_.movie;
  job->range = player_->Range();
  job->root = Get<std::string>(bridge_.preferences_, protocol::kScreenshotSaveDirectoryKey).value_or("");
  job->format = format;
  if (copy) job->clipboard_directory = std::filesystem::temp_directory_path() / protocol::kRecordingClipboardDirectoryName;
  job->fps = Get<int>(bridge_.preferences_, protocol::kGifFramesPerSecondKey).value_or(10);
  job->max_width = Get<int>(bridge_.preferences_, protocol::kGifMaximumWidthKey).value_or(0);
  if (format != protocol::kExportMP4) {
    try {
      media_frames::Animation(job->range, job->fps, job->source->width, job->source->height, job->max_width);
    } catch (const std::exception& failure) {
      result->Error(protocol::kSaveFailedError, failure.what());
      return;
    }
  }
  player_->Pause();
  error_.clear();
  saved_.clear();
  exporting_ = job;
  phase_ = protocol::kPhaseConverting;
  if (copy) {
    copy_reply_ = std::move(result);
  } else {
    result->Success(V(State()));
  }
  std::weak_ptr<char> alive = lifetime_;
  Background([this, alive, job]() {
    std::filesystem::path path;
    std::string error;
    try {
      path = job->Run();
    } catch (...) {
      error = channel_work::Error();
    }
    if (job->cancel) return;
    main_thread::Post([this, alive, job, path = std::move(path), error = std::move(error)]() {
      if (!alive.expired() && exporting_ == job) EndExport(job, path, error);
    });
  });
}

void CaptureController::EndExport(const std::shared_ptr<video_io::Export>& job,
                                  const std::filesystem::path& path, const std::string& error) {
  exporting_.reset();
  phase_ = protocol::kPhaseVideoReady;
  error_ = error;
  if (!job->clipboard_directory.empty()) {
    if (error_.empty()) {
      if (clipboard::SetFile(path.wstring())) job->Copied();
      else error_ = "无法将视频文件写入剪贴板。";
    }
    kept_ = kept_ || error_.empty();
    auto reply = std::move(copy_reply_);
    if (!error_.empty()) reply->Error(protocol::kCopyFailedError, error_);
    else reply->Success(V(State()));
  } else if (error_.empty()) {
    saved_key_ = job->format == protocol::kExportGIF ? "gifPath" :
                 job->format == protocol::kExportAPNG ? "apngPath" : "savedPath";
    saved_ = Utf8FromUtf16(path.c_str());
    kept_ = true;
  }
  Notify();
}

void CaptureController::CancelExport() {
  if (!exporting_) return;
  exporting_->cancel = true;
  exporting_.reset();
  phase_ = protocol::kPhaseVideoReady;
  if (copy_reply_) {
    copy_reply_->Error(protocol::kCopyFailedError, "已取消复制。");
    copy_reply_.reset();
  }
}

void CaptureController::SaveImage(const Map& args, PlatformBridge::Result result) {
  const auto name = Require<std::string>(args, "name");
  const auto root = Get<std::string>(bridge_.preferences_, protocol::kScreenshotSaveDirectoryKey).value_or("");
  const auto run = run_;
  std::weak_ptr<char> alive = lifetime_;
  channel_work::Run(std::move(result), protocol::kSaveFailedError, [root, name, png = result_.png]() {
    image_io::Save(root, name, *png);
    return V();
  }, [this, alive, run](V, const channel_work::Reply& reply) {
    if (alive.expired() || run != run_) {
      reply->Error(protocol::kStaleCaptureError, "采集已结束。");
      return;
    }
    kept_ = true;
    reply->Success();
  });
}

bool CaptureController::Handle(const PlatformBridge::Call& call, PlatformBridge::Result& result) {
  const auto& method = call.method_name();
  const auto& args = channel_values::Arguments(call.arguments());
  if (method == protocol::kGetCaptureState) {
    result->Success(V(State()));
    return true;
  }
  if (method == protocol::kHideOverlayTooltip) {
    if (decorations_) decorations_->HideHint();
    result->Success();
    return true;
  }
  if (method == protocol::kCaptureControlBounds) {
    if (Get<std::string>(args, "id") == id_) UpdateBounds(args);
    result->Success();
    return true;
  }
  if (method == protocol::kShowOverlayTooltip) {
    if (decorations_ && Get<std::string>(args, "id") == id_) {
      ++hint_;
      const auto scale = run_->target.display.scale;
      RECT rect{};
      ::GetWindowRect(window_->GetHandle(), &rect);
      rect.left += std::lround(Require<double>(args, "x") * scale);
      rect.top += std::lround(Require<double>(args, "y") * scale);
      rect.right = rect.left + std::lround(Require<double>(args, "width") * scale);
      rect.bottom = rect.top + std::lround(Require<double>(args, "height") * scale);
      decorations_->Hint(Require<std::string>(args, "message"), rect, false, bridge_.PrefersDark());
    }
    result->Success();
    return true;
  }
  if (!run_ || Get<std::string>(args, "id") != id_) {
    result->Error(protocol::kStaleCaptureError, "采集已结束。");
    return true;
  }
  if (method == protocol::kCancelCapture) {
    Discard();
  } else if (method == protocol::kStopCapture) {
    Stop();
  } else if (method == protocol::kSetCapturePaused &&
             (phase_ == protocol::kPhaseRecording || phase_ == protocol::kPhaseScrolling ||
              phase_ == protocol::kPhasePaused)) {
    const bool paused = Require<bool>(args, "paused");
    if (paused != run_->paused) {
      run_->Pause(paused);
      LiveCommand(paused ? protocol::kLivePause : protocol::kLiveResume);
    }
    phase_ = paused ? protocol::kPhasePaused :
        run_->target.scrolling ? protocol::kPhaseScrolling : protocol::kPhaseRecording;
    if (on_status_) on_status_();
  } else if (method == protocol::kCancelRecordingExport && exporting_) {
    CancelExport();
  } else if (method == protocol::kCopyScreenshot && result_.image) {
    if (clipboard::SetImage(*result_.png, *result_.image)) {
      kept_ = true;
      result->Success();
    } else {
      result->Error(protocol::kCopyFailedError, "无法复制长截图。");
    }
    return true;
  } else if (method == protocol::kSaveScreenshot && result_.image) {
    SaveImage(args, std::move(result));
    return true;
  } else if (player_ && phase_ == protocol::kPhaseVideoReady) {
    if (method == protocol::kToggleRecordingPlayback) {
      player_->Toggle();
    } else if (method == protocol::kSeekRecording) {
      if (const auto frame = Get<int>(args, "frame")) {
        player_->Seek(*frame);
      } else {
        const auto range = player_->Range();
        player_->Seek(std::clamp(range.start + static_cast<int>(std::lround(
            Require<double>(args, "seconds") * media_frames::kRate)), range.start, range.end - 1));
      }
      result->Success();
      Notify();
      return true;
    } else if (method == protocol::kTrimRecording) {
      player_->Trim(Require<int>(args, "startFrame"), Require<int>(args, "endFrame"));
    } else if (method == protocol::kSaveRecording || method == protocol::kCopyRecording ||
               method == protocol::kExportRecordingGIF || method == protocol::kExportRecordingAPNG) {
      const auto format = method == protocol::kExportRecordingGIF ? protocol::kExportGIF :
                          method == protocol::kExportRecordingAPNG ? protocol::kExportAPNG : protocol::kExportMP4;
      SaveVideo(format, method == protocol::kCopyRecording, std::move(result));
      return true;
    } else {
      return false;
    }
  } else {
    result->Error(protocol::kCaptureFailedError, "当前采集状态不允许此操作。");
    return true;
  }
  result->Success(V(State()));
  return true;
}
