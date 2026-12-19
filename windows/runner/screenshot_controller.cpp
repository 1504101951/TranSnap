#include "screenshot_controller.h"

#include <commctrl.h>
#include <dwmapi.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <stdexcept>
#include <utility>

#include "capture_controller.h"
#include "channel_values.h"
#include "channel_work.h"
#include "clipboard.h"
#include "file_dialogs.h"
#include "image_io.h"
#include "layer_canvas.h"
#include "message_window.h"
#include "ocr.h"
#include "selection_capture.h"

namespace {

using V = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;
using Bytes = image_io::Bytes;
using channel_values::Find;
using channel_values::Get;
using channel_values::Require;

int64_t Now() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::system_clock::now().time_since_epoch()).count();
}

std::string Identifier() {
  GUID guid{};
  winrt::check_hresult(::CoCreateGuid(&guid));
  return winrt::to_string(winrt::to_hstring(winrt::guid(guid)));
}

HCURSOR BrushCursor(double diameter, const V* color) {
  const auto size = static_cast<int>(std::ceil(diameter + 4));
  LayerCanvas canvas(size, size);
  auto* target = canvas.Begin();
  const auto mid = static_cast<float>(size) / 2;
  const auto radius = static_cast<float>(diameter) / 2;
  const auto circle = D2D1::Ellipse(D2D1::Point2F(mid, mid), radius, radius);
  winrt::com_ptr<ID2D1SolidColorBrush> brush;
  winrt::check_hresult(target->CreateSolidColorBrush(D2D1::ColorF(0, 0.8f), brush.put()));
  target->DrawEllipse(circle, brush.get(), 3);
  brush->SetColor(D2D1::ColorF(0xFFFFFF, 1.0f));
  target->DrawEllipse(circle, brush.get(), 1);
  if (color && !color->IsNull()) {
    const auto argb = static_cast<UINT32>(color->LongValue());
    brush->SetColor(D2D1::ColorF(argb & 0x00FFFFFF, static_cast<float>(argb >> 24) / 255));
    target->FillEllipse(D2D1::Ellipse(circle.point, radius - 1, radius - 1), brush.get());
  }
  canvas.Finish();
  return canvas.Icon(true);
}

Display CurrentDisplay() {
  auto displays = Displays();
  POINT point{};
  ::GetCursorPos(&point);
  const auto monitor = ::MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST);
  for (const auto& display : displays) {
    if (display.handle == monitor) return display;
  }
  if (displays.empty()) throw std::runtime_error("未找到可用显示器。");
  return displays.front();
}

}

struct ScreenshotController::Source {
  Display display;
  PixelImage image;
  bool imported;
  bool full;
  std::optional<RECT> initial;
};

struct ScreenshotController::Editor {
  std::string id = Identifier();
  int64_t captured = Now();
  Source source;
  std::unique_ptr<AuxiliaryWindow> window;
  std::unique_ptr<std::remove_pointer_t<HCURSOR>, decltype(&::DestroyCursor)> brush{
      nullptr, ::DestroyCursor};
  HCURSOR cursor = nullptr;
  bool editing = false;
  bool ready = false;

  explicit Editor(Source input) : source(std::move(input)) {}

  static LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wparam, LPARAM lparam,
                                   UINT_PTR, DWORD_PTR data) {
    auto& editor = *reinterpret_cast<Editor*>(data);
    if (message == WM_SETCURSOR && !editor.editing && editor.cursor && LOWORD(lparam) == HTCLIENT) {
      ::SetCursor(editor.cursor);
      return TRUE;
    }
    if (message == WM_NCDESTROY) ::RemoveWindowSubclass(view, ViewProc, 1);
    return ::DefSubclassProc(view, message, wparam, lparam);
  }

  void Present(HWND handle) {
    const auto& screen = source.display;
    if (!source.imported) {
      ::SetWindowLongPtrW(handle, GWL_STYLE, WS_POPUP | WS_CLIPCHILDREN);
      ::SetWindowLongPtrW(handle, GWL_EXSTYLE, WS_EX_TOOLWINDOW | WS_EX_TOPMOST);
      const auto& bounds = screen.bounds;
      ScreenCapture::Exclude(handle);
      winrt::check_bool(::SetWindowPos(handle, HWND_TOPMOST, bounds.left, bounds.top,
                                       bounds.right - bounds.left, bounds.bottom - bounds.top,
                                       SWP_NOACTIVATE | SWP_FRAMECHANGED));
    }
    winrt::check_bool(::SetWindowSubclass(window->View(), ViewProc, 1, reinterpret_cast<DWORD_PTR>(this)));
    ready = true;
  }

  V Snapshot(Map value, bool available) {
    auto& image = source.image;
    const auto& display = source.display;
    const auto& bounds = display.bounds;
    const auto& work = display.work;
    const double scale = display.scale;
    value.insert({{V("id"), V(id)}, {V("capturedAt"), V(captured)},
                  {V("width"), V(image.width)}, {V("height"), V(image.height)},
                  {V("rowBytes"), V(image.width * 4)}, {V("screenAccess"), V(true)},
                  {V("canCaptureMedia"), V(!source.imported && available)}, {V("displayX"), V(bounds.left / scale)},
                  {V("limitToDisplay"), V(!source.imported && ::GetSystemMetrics(SM_CMONITORS) > 1)},
                  {V(protocol::kCapabilities), V(List{V(protocol::kScreenshotCapability), V(protocol::kRecordingCapability),
                                                     V(protocol::kLiveCapability)})},
                  {V("displayY"), V(-bounds.bottom / scale)},
                  {V("displayWidth"), V((bounds.right - bounds.left) / scale)},
                  {V("displayHeight"), V((bounds.bottom - bounds.top) / scale)},
                  {V("captureDisplayX"), V(bounds.left / scale)},
                  {V("captureDisplayY"), V(bounds.top / scale)},
                  {V("toolbarSafeX"), V((work.left - bounds.left) / scale)},
                  {V("toolbarSafeY"), V((work.top - bounds.top) / scale)},
                  {V("toolbarSafeWidth"), V((work.right - work.left) / scale)},
                  {V("toolbarSafeHeight"), V((work.bottom - work.top) / scale)}});
    if (source.imported) value.emplace(V("imageScale"), V(scale));
    if (source.full || source.initial) {
      const auto rect = source.initial.value_or(RECT{0, 0, image.width, image.height});
      value.emplace(V("cropX"), V(static_cast<int>(rect.left)));
      value.emplace(V("cropY"), V(static_cast<int>(rect.top)));
      value.emplace(V("cropWidth"), V(static_cast<int>(rect.right - rect.left)));
      value.emplace(V("cropHeight"), V(static_cast<int>(rect.bottom - rect.top)));
      value.emplace(V("cropSelected"), V(source.full));
    }
    value.emplace(V("pixels"), V(std::move(image.bgra)));
    return V(std::move(value));
  }
};

ScreenshotController::ScreenshotController(PlatformBridge& bridge)
    : bridge_(bridge), media_(std::make_unique<CaptureController>(bridge, *this)) {}

CaptureController& ScreenshotController::Media() { return *media_; }

ScreenshotController::~ScreenshotController() {
  Close();
}

bool ScreenshotController::Active() const {
  return session_ != nullptr;
}

bool ScreenshotController::HandleGlobalHotKey(const shortcut_rules::Shortcut& shortcut) {
  const auto slot = shortcut_rules::SlotOf(shortcut);
  if (!slot || editors_.empty()) return false;
  const auto foreground = ::GetForegroundWindow();
  POINT cursor{};
  ::GetCursorPos(&cursor);
  Editor* focused = nullptr;
  Editor* frozen = nullptr;
  for (const auto& editor : editors_) {
    if (!editor->ready) continue;
    const auto handle = editor->window->GetHandle();
    if (!::IsWindowVisible(handle) || ::IsIconic(handle)) continue;
    if (editor->editing || !::IsWindowEnabled(handle)) return false;
    if (handle == foreground) focused = editor.get();
    if (!editor->source.imported && (!frozen || ::PtInRect(&editor->source.display.bounds, cursor))) {
      frozen = editor.get();
    }
  }
  auto* target = focused ? focused : frozen;
  if (!target) return false;
  target->window->Invoke(protocol::kScreenshotToolbarSlot,
                         V(Map{{V("id"), V(target->id)}, {V("modifiers"), V(slot->modifiers)},
                               {V("digit"), V(slot->digit)}}));
  return true;
}

void ScreenshotController::SelectPin(POINT point) {
  pins_.SelectAt(point);
}

bool ScreenshotController::Escape() {
  if (Active()) {
    if (editors_.empty()) {
      Dismiss();
      return true;
    }
    return false;
  }
  return pins_.CloseSelected();
}

void ScreenshotController::Freeze(HMONITOR selected) {
  const bool cursor = !selected && Get<bool>(bridge_.preferences_, protocol::kScreenshotIncludesCursorKey)
                                       .value_or(false);
  const auto displays = Displays();
  const HWND foreground = ::GetForegroundWindow();
  RECT focused{};
  if (foreground && foreground != bridge_.overlay_window_) {
    ::DwmGetWindowAttribute(foreground, DWMWA_EXTENDED_FRAME_BOUNDS, &focused, sizeof(focused));
  }
  Load([displays, selected, cursor, focused]() {
    std::vector<Source> frames;
    std::vector<std::pair<Display, std::unique_ptr<ScreenCapture>>> captures;
    for (const auto& display : displays) {
      if (selected && selected != display.handle) continue;
      captures.emplace_back(display, std::make_unique<ScreenCapture>(display.handle, cursor));
    }
    for (const auto& [display, capture] : captures) {
      auto frame = capture->Read(3000);
      if (!frame) throw std::runtime_error("截取显示器超时，请重试。");
      const auto& bounds = display.bounds;
      if (frame->width != bounds.right - bounds.left || frame->height != bounds.bottom - bounds.top) {
        throw std::runtime_error("显示器布局已变化，请重新截图。");
      }
      std::optional<RECT> initial;
      RECT clipped{};
      if (!selected && ::IntersectRect(&clipped, &focused, &bounds)) {
        ::OffsetRect(&clipped, -bounds.left, -bounds.top);
        initial = clipped;
      }
      frames.push_back({display, std::move(*frame), false, selected != nullptr, initial});
    }
    if (frames.empty()) throw std::runtime_error("显示器已断开，请重新选择。");
    return frames;
  }, true);
}

void ScreenshotController::OpenImage(bool from_clipboard) {
  if (from_clipboard) {
    Load([]() {
      std::vector<Source> sources;
      sources.push_back({CurrentDisplay(), clipboard::ReadImage(), true, true, std::nullopt});
      return sources;
    });
    return;
  }
  std::string error;
  auto path = file_dialogs::ChooseImage(error);
  if (path) OpenFile(*path);
  if (!error.empty()) {
    message_window::Show(L"打开图片", Utf16FromUtf8(error), protocol::kAcknowledgeButton, bridge_.PrefersDark());
  }
}

void ScreenshotController::OpenFile(const std::filesystem::path& path) {
  Load([path]() {
    std::vector<Source> sources;
    sources.push_back({CurrentDisplay(), image_io::Decode(image_io::Load(path)), true, true, std::nullopt});
    return sources;
  });
}

void ScreenshotController::Load(std::function<std::vector<Source>()> read, bool screen) {
  Close();
  media_->BeforeScreenshot(screen);
  previous_ = ::GetForegroundWindow();
  session_ = std::make_shared<char>();
  std::weak_ptr<char> current = session_;
  main_thread::Background([this, current, read = std::move(read)]() {
    try {
      auto sources = std::make_shared<std::vector<Source>>(read());
      main_thread::Post([this, current, sources]() {
        if (current.expired()) return;
        try {
          media_->ScreenshotLoaded();
          for (auto& source : *sources) {
            if (!source.imported) media_->CompositeScreenshot(source.image, source.display.bounds);
            Open(std::move(source));
          }
        } catch (...) {
          const auto error = channel_work::Error();
          Close();
          message_window::Show(L"截图", Utf16FromUtf8(error), protocol::kAcknowledgeButton, bridge_.PrefersDark());
        }
      });
    } catch (...) {
      main_thread::Post([this, current, error = channel_work::Error()]() {
        if (current.expired()) return;
        Close();
        message_window::Show(L"截图", Utf16FromUtf8(error), protocol::kAcknowledgeButton, bridge_.PrefersDark());
      });
    }
  });
}

void ScreenshotController::Open(Source source) {
  const bool imported = source.imported;
  auto& editor = *editors_.emplace_back(std::make_unique<Editor>(std::move(source)));
  AuxiliaryWindow::Options options{protocol::kScreenshotEntrypoint, imported ? L"图片编辑" : L"区域截图",
                                   900, 640, "", protocol::kScreenshotChannel};
  if (imported) {
    options.minimum_width = 600;
    options.minimum_height = 240;
  }
  options.handle = [this, &editor](const auto& call, auto& reply) {
    try {
      return Handle(editor, call, reply);
    } catch (...) {
      reply->Error(protocol::kBadArgsError, channel_work::Error());
      return true;
    }
  };
  options.close = [this]() { Dismiss(); };
  options.present = [this, &editor](HWND window) {
    try {
      editor.Present(window);
      if (std::any_of(editors_.begin(), editors_.end(),
                      [](const auto& item) { return !item->ready; })) return;
      if (!editor.source.imported) media_->EditorShown();
      POINT cursor{};
      ::GetCursorPos(&cursor);
      HWND target = window;
      for (auto& item : editors_) {
        const auto handle = item->window->GetHandle();
        ::ShowWindow(handle, SW_SHOWNOACTIVATE);
        if (::PtInRect(&item->source.display.bounds, cursor)) target = handle;
      }
      ::SetForegroundWindow(target);
    } catch (...) {
      Dismiss();
      message_window::Show(L"截图", Utf16FromUtf8(channel_work::Error()), protocol::kAcknowledgeButton,
                           bridge_.PrefersDark());
    }
  };
  editor.window = std::make_unique<AuxiliaryWindow>(bridge_, std::move(options));
  if (!editor.window->Open()) throw std::runtime_error("截图窗口启动失败。");
}

void ScreenshotController::Dismiss() {
  std::weak_ptr<char> current = session_;
  main_thread::Post([this, current]() {
    if (!current.expired()) Close();
  });
}

void ScreenshotController::HideEditors() {
  suspended_ = ::GetForegroundWindow();
  for (const auto& editor : editors_) ::ShowWindow(editor->window->GetHandle(), SW_HIDE);
  if (::IsWindow(previous_)) ::SetForegroundWindow(previous_);
}

void ScreenshotController::RestoreEditors() {
  for (const auto& editor : editors_) ::ShowWindow(editor->window->GetHandle(), SW_SHOWNOACTIVATE);
  if (::IsWindow(suspended_)) ::SetForegroundWindow(suspended_);
  suspended_ = nullptr;
}

void ScreenshotController::Close() {
  session_.reset();
  suspended_ = nullptr;
  preview_owner_.clear();
  media_->EditorClosed();
  const HWND current = ::GetForegroundWindow();
  bool restore = false;
  for (const auto& item : editors_) {
    if (item->window && item->window->GetHandle() == current) restore = true;
    bridge_.platform_->InvokeMethod(protocol::kCancelScreenshotTranslation,
        std::make_unique<V>(Map{{V("id"), V(item->id)}}));
  }
  editors_.clear();
  if (restore && ::IsWindow(previous_)) ::SetForegroundWindow(previous_);
  previous_ = nullptr;
}

Map ScreenshotController::Preferences() const {
  Map result;
  for (const auto* key : {protocol::kScreenshotToolbarKey, protocol::kScreenshotDrawingKey,
                          protocol::kScreenshotToolbarHiddenKey, protocol::kScreenshotToolbarChildrenKey,
                          protocol::kScreenshotShapeModesKey,
                          protocol::kScreenshotToolbarFavoritesKey, protocol::kScreenshotConfirmActionKey,
                          protocol::kStickersKey, protocol::kRecordingDelayKey,
                          protocol::kRecordingClickEffectEnabledKey}) {
    if (const auto* value = Find(bridge_.preferences_, key)) result.emplace(V(key), *value);
  }
  result.emplace(V(protocol::kStickerDirectory), V(Utf8FromUtf16((bridge_.data_directory_ / L"Stickers").c_str())));
  return result;
}

void ScreenshotController::Refresh() {
  media_->Refresh();
  for (const auto& editor : editors_) {
    editor->window->Invoke(protocol::kScreenshotToolbarChanged, V(Preferences()));
    editor->window->ApplyTheme();
  }
}

void ScreenshotController::Publish(const Map& state) {
  auto id = Get<std::string>(state, "id");
  for (const auto& editor : editors_) {
    if (editor->id == id) editor->window->Invoke(protocol::kPublishScreenshotTranslation, V(state));
  }
}

void ScreenshotController::Record(const std::string& id, int64_t time, Bytes png) {
  std::weak_ptr<char> alive = lifetime_;
  bridge_.RequestApplication(protocol::kScreenshotHistoryRecording, V(),
      [this, alive, id, time, png = std::move(png)](const V* enabled) mutable {
        if (alive.expired() || !enabled || *enabled != V(true)) return;
        Map data{{V("id"), V(id)}, {V("capturedAt"), V(time)}};
        data.emplace(V("bytes"), V(std::move(png)));
        bridge_.platform_->InvokeMethod(protocol::kRecordScreenshotHistory, std::make_unique<V>(std::move(data)));
      });
}

void ScreenshotController::Export(Editor& editor, const std::string& method, const Map& args,
                                  PlatformBridge::Result result) {
  struct Output {
    Bytes png;
    std::optional<PixelImage> decoded;
    std::string path;
  };
  const bool save = method == protocol::kSaveScreenshot;
  const bool pin = method == protocol::kPinScreenshot;
  const bool copy = method == protocol::kCopyScreenshot || Get<bool>(args, "copy").value_or(false);
  const auto name = Get<std::string>(args, "name").value_or("");
  const auto root = Get<std::string>(bridge_.preferences_, protocol::kScreenshotSaveDirectoryKey).value_or("");
  const double scale = editor.source.display.scale;
  const double x = Get<double>(args, "x").value_or(0);
  const double y = Get<double>(args, "y").value_or(0);
  std::weak_ptr<char> current = session_;
  const auto& png = Require<Bytes>(args, "bytes");
  channel_work::Run(std::move(result), save ? protocol::kSaveFailedError : protocol::kCopyFailedError,
      [save, copy, pin, root, name, png]() mutable {
        Output output{std::move(png), std::nullopt, {}};
        if (copy || pin) output.decoded.emplace(image_io::Decode(output.png));
        if (save) output.path = Utf8FromUtf16(image_io::Save(root, name, output.png).c_str());
        return output;
      },
      [this, current, copy, pin, x, y, scale, id = editor.id, time = editor.captured](
          Output output, const channel_work::Reply& reply) {
        if (current.expired()) return;
        if (copy && !clipboard::SetImage(output.png, *output.decoded)) {
          reply->Error(protocol::kCopyFailedError, "无法复制截图，请重试。");
          return;
        }
        if (pin) {
          const POINT origin{std::lround(x * scale), std::lround(-y * scale) - output.decoded->height};
          pins_.Show(std::move(*output.decoded), output.png, origin);
        }
        reply->Success(pin ? V(id) : output.path.empty() ? V() : V(output.path));
        Record(id, time, std::move(output.png));
      });
}

bool ScreenshotController::Handle(Editor& editor, const PlatformBridge::Call& call,
                                  PlatformBridge::Result& result) {
  const auto& method = call.method_name();
  const auto& args = channel_values::Arguments(call.arguments());
  const auto id = Get<std::string>(args, "id");
  if (id && id != editor.id) {
    result->Error(protocol::kStaleCaptureError, "截图已关闭或被替换，请重新截图。");
  } else if (method == protocol::kGetScreenshot) {
    result->Success(editor.Snapshot(Preferences(), !media_->Pending()));
  } else if (method == protocol::kPreviewLiveRegion || method == protocol::kCancelLivePreview) {
    if (method == protocol::kPreviewLiveRegion && !editor.source.imported && !media_->Pending()) media_->WarmUp();
    result->Success();
  } else if (method == protocol::kPreviewCaptureTarget) {
    const bool expanded = Get<bool>(args, "expanded").value_or(false) &&
                          !editor.source.imported && !media_->Pending();
    if (expanded) media_->WarmUp();
    else if (preview_owner_.empty() || editor.id == preview_owner_) media_->EditorClosed();
    const bool application = expanded && Get<std::string>(args, "kind") == protocol::kTargetApplication;
    if (application || editor.id == preview_owner_) {
      const auto* windows = channel_values::Find(args, "windows");
      for (const auto& other : editors_) {
        if (other.get() == &editor) continue;
        Map preview{{V("id"), V(other->id)}, {V("expanded"), V(application)},
                    {V("sourceScale"), V(editor.source.display.scale)}};
        if (application && windows && !windows->IsNull()) preview.emplace(V("windows"), *windows);
        other->window->Invoke(protocol::kPreviewCaptureTarget, V(std::move(preview)));
      }
      preview_owner_ = application ? editor.id : "";
    }
    result->Success();
  } else if (method == protocol::kCaptureSources) {
    channel_work::Run(std::move(result), protocol::kCaptureFailedError,
        [foreground = previous_, display = editor.source.display]() {
          return V(CaptureSources(foreground, display));
        }, channel_work::Success);
  } else if (method == protocol::kPrepareCapture) {
    if (editor.source.imported || editor.id != id || !editor.ready) {
      throw std::invalid_argument("需要有效的屏幕截图才能开始采集。");
    }
    media_->Start(editor.source.display, args);
    result->Success();
  } else if (method == protocol::kCloseScreenshot || method == protocol::kOpenStickerSettings) {
    result->Success();
    Dismiss();
    if (method == protocol::kOpenStickerSettings) bridge_.open_settings_();
  } else if (method == protocol::kScreenshotTextInput) {
    editor.editing = Require<bool>(args, "active");
    result->Success();
  } else if (method == protocol::kSetResizeCursor || method == protocol::kSetBrushCursor) {
    if (method == protocol::kSetResizeCursor) {
      const auto& axis = Require<std::string>(args, "direction");
      if (axis != protocol::kDiagonalDown && axis != protocol::kDiagonalUp) {
        throw std::invalid_argument("无效的拉伸光标方向。");
      }
      editor.cursor = ::LoadCursorW(nullptr, axis == protocol::kDiagonalDown ? IDC_SIZENWSE : IDC_SIZENESW);
    } else {
      const double diameter = Require<double>(args, "diameter");
      editor.brush.reset(diameter > 0 ? BrushCursor(diameter * editor.source.display.scale,
                                                  Find(args, "color")) : nullptr);
      editor.cursor = editor.brush.get();
    }
    if (!editor.editing && editor.cursor) ::SetCursor(editor.cursor);
    result->Success();
  } else if (method == protocol::kShowRecognizedText) {
    bridge_.capture_->Recognized(editor.id, Require<std::string>(args, "text"));
    result->Success();
  } else if (method == protocol::kRecognizeText || method == protocol::kRecognizeBlocks) {
    const auto& bytes = Require<Bytes>(args, "bytes");
    channel_work::Run(std::move(result), protocol::kOcrFailedError, [method, bytes]() {
      auto image = image_io::Decode(bytes);
      auto blocks = ocr::Recognizer().Recognize(image);
      if (method == protocol::kRecognizeBlocks) return V(ocr::Encode(blocks));
      return V(Map{{V("text"), V(Utf8FromUtf16(ocr::Markdown(blocks).c_str()))},
                   {V("codes"), V(List{})}});
    }, channel_work::Success);
  } else if (method == protocol::kCopyScreenshot || method == protocol::kSaveScreenshot ||
             method == protocol::kPinScreenshot) {
    if (editor.id != id || !Find(args, "bytes") || !std::holds_alternative<Bytes>(*Find(args, "bytes"))) {
      throw std::invalid_argument("截图已失效或缺少图片数据。");
    }
    Export(editor, method, args, std::move(result));
  } else {
    return false;
  }
  return true;
}
