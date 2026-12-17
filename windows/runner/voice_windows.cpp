#include "voice_controller.h"

#include <dwmapi.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <stdexcept>
#include <utility>

#include "channel_values.h"
#include "channel_work.h"
#include "file_dialogs.h"
#include "preferences_store.h"
#include "protocol.h"
#include "text_encoding.h"
#include "windows_system.h"

namespace {

using V = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using channel_values::Get;
using channel_values::Require;
using winrt::Windows::Media::Playback::MediaPlayer;

HMONITOR PointerDisplay() {
  POINT cursor{};
  ::GetCursorPos(&cursor);
  return ::MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
}

MONITORINFOEXW DisplayInfo(HMONITOR screen) {
  MONITORINFOEXW info{};
  info.cbSize = sizeof(info);
  winrt::check_bool(::GetMonitorInfoW(screen, &info));
  return info;
}

double Scale(HMONITOR screen) {
  return ::FlutterDesktopGetDpiForMonitor(screen) / 96.0;
}

V CaptionMenu(HWND window, const Map& args) {
  std::vector<Map> actions;
  const auto menu = ::CreatePopupMenu();
  auto group = [&](const wchar_t* title, const char* key, const char* choices, std::vector<std::string> order) {
    const auto child = ::CreatePopupMenu();
    const auto& values = Require<Map>(args, choices);
    if (order.empty()) {
      for (const auto& entry : values) order.push_back(std::get<std::string>(entry.first));
      std::sort(order.begin(), order.end(), [&](const auto& left, const auto& right) {
        return std::get<std::string>(values.at(V(left))) < std::get<std::string>(values.at(V(right)));
      });
    }
    for (const auto& value : order) {
      const auto text = Utf16FromUtf8(Require<std::string>(values, value.c_str()));
      actions.push_back({{V(key), V(value)}});
      const UINT flags = MF_STRING | (value == Get<std::string>(args, key) ? MF_CHECKED : MF_UNCHECKED);
      ::AppendMenuW(child, flags, actions.size(), text.c_str());
    }
    ::AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(child), title);
  };
  group(L"声音来源", "source", "sources", {protocol::kSpeechSystem, protocol::kSpeechMicrophone});
  group(L"识别语言", "language", "languages", {});
  group(L"显示模式", "mode", "modes",
        {protocol::kBilingualCaption, protocol::kTranslatedCaption, protocol::kOriginalCaption});
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  actions.push_back({{V("copy"), V("true")}});
  ::AppendMenuW(menu, MF_STRING, actions.size(), L"复制本次全部字幕");
  POINT point{};
  ::GetCursorPos(&point);
  const auto previous = ::GetForegroundWindow();
  ::SetForegroundWindow(window);
  const auto selected = static_cast<size_t>(::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y, window, nullptr));
  ::PostMessageW(window, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  if (::IsWindow(previous) && ::GetForegroundWindow() == window) ::SetForegroundWindow(previous);
  if (!selected || selected > actions.size()) return V();
  return V(std::move(actions[selected - 1]));
}

V ExportAudio(const std::filesystem::path& source, const std::filesystem::path& target) {
  std::error_code error;
  if (!std::filesystem::equivalent(source, target, error)) {
    auto temporary = target;
    GUID id{};
    winrt::check_hresult(::CoCreateGuid(&id));
    wchar_t suffix[40]{};
    ::StringFromGUID2(id, suffix, static_cast<int>(std::size(suffix)));
    temporary += std::wstring(suffix) + L".part";
    if (!std::filesystem::copy_file(source, temporary, error)) {
      const auto reason = error;
      std::filesystem::remove(temporary, error);
      throw std::system_error(reason);
    }
    if (!::MoveFileExW(temporary.c_str(), target.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
      const auto reason = ::GetLastError();
      std::filesystem::remove(temporary, error);
      throw std::system_error(static_cast<int>(reason), std::system_category());
    }
  }
  return V(Utf8FromUtf16(target.c_str()));
}

}

struct VoiceController::Playback {
  struct Status {
    std::atomic_bool playing = false;
    std::atomic_bool failed = false;
    std::atomic_bool loaded = false;
    std::atomic<int64_t> seek = -1;
  };

  MediaPlayer player;
  std::shared_ptr<Status> status = std::make_shared<Status>();

  explicit Playback(const std::filesystem::path& audio) {
    std::wstring url(audio.native().size() * 3 + 16, L'\0');
    auto length = static_cast<DWORD>(url.size());
    winrt::check_hresult(::UrlCreateFromPathW(audio.c_str(), url.data(), &length, 0));
    url.resize(length);
    player.AutoPlay(false);
    player.MediaOpened([state = status](const MediaPlayer& sender, const auto&) {
      state->loaded = true;
      const auto seek = state->seek.exchange(-1);
      if (seek >= 0) sender.PlaybackSession().Position(std::chrono::milliseconds(seek));
    });
    player.MediaEnded([state = status](const auto&, const auto&) { state->playing = false; });
    player.MediaFailed([state = status](const auto&, const auto&) {
      state->failed = true;
      state->playing = false;
    });
    player.Source(winrt::Windows::Media::Core::MediaSource::CreateFromUri(
        winrt::Windows::Foundation::Uri(url)));
  }

  ~Playback() {
    player.Close();
  }

  V Update(const Map& args) {
    if (status->failed) throw std::runtime_error("无法播放录音，请确认文件完整。");
    const auto session = player.PlaybackSession();
    const auto seek = Get<int>(args, "position");
    if (seek) {
      status->seek = *seek;
      if (status->loaded) {
        const auto value = status->seek.exchange(-1);
        if (value >= 0) session.Position(std::chrono::milliseconds(value));
      }
    }
    if (const auto play = Get<bool>(args, "play")) {
      if (*play) {
        if (!seek && status->loaded && session.Position() >= session.NaturalDuration()) {
          session.Position(std::chrono::milliseconds(0));
        }
        player.Play();
      } else {
        player.Pause();
      }
      status->playing = *play;
    }
    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(session.Position()).count();
    return V(Map{{V("position"), V(seek ? static_cast<int64_t>(*seek) : ms)},
                 {V("playing"), V(status->playing.load())}});
  }
};

VoiceController::VoiceController(PlatformBridge& bridge)
    : bridge_(bridge),
      caption_(bridge, {protocol::kCaptionEntrypoint, L"实时字幕", 760, 64, {},
          protocol::kSettingsChannel,
          [this](const auto& call, auto& result) {
            if (call.method_name() != protocol::kStartWindowDrag) return false;
            try {
              DragCaption();
              result->Success();
            } catch (...) {
              result->Error(protocol::kSpeechFailedError, channel_work::Error());
            }
            return true;
          },
          [this](HWND window) { PresentCaption(window); },
          [this]() { Command(protocol::kSpeechCaptions); }}),
      detail_(bridge, {protocol::kMeetingEntrypoint, L"录音", 760, 640, protocol::kRecordingsChanged,
          protocol::kSettingsChannel, {}, {}, [this]() { CloseDetail(); }, 600, 400}) {}

VoiceController::~VoiceController() {
  alive_.reset();
  capture_.reset();
  CloseDetail();
}

void VoiceController::ApplyTheme() {
  detail_.ApplyTheme();
}

void VoiceController::PresentCaption(HWND window) {
  ::SetWindowLongPtrW(window, GWL_STYLE, WS_POPUP | WS_CLIPCHILDREN);
  ::SetWindowLongPtrW(window, GWL_EXSTYLE, WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST);
  windows_system::SetAcrylic(window, false);
  const MARGINS margins{-1, -1, -1, -1};
  ::DwmExtendFrameIntoClientArea(window, &margins);
  const auto width = Position({});
  Position({{V("width"), V(width)}, {V("height"), V(64.0)}});
  if (!caption_view_.empty()) caption_.Invoke(protocol::kPublishCaption, V(caption_view_));
  caption_.Invoke(protocol::kPositionCaption, V());
}

double VoiceController::Position(const Map& args) {
  MONITORINFO probe{};
  probe.cbSize = sizeof(probe);
  if (!screen_ || !::GetMonitorInfoW(screen_, &probe)) screen_ = PointerDisplay();
  const auto info = DisplayInfo(screen_);
  const auto& area = info.rcWork;
  const auto scale = Scale(screen_);
  const auto limit = (area.right - area.left) * 0.6;
  const auto width = Get<double>(args, "width");
  const auto height = Get<double>(args, "height");
  if (width && height && *width > 0 && *height > 0 && caption_.GetHandle()) {
    const auto w = std::min(std::lround(std::ceil(*width * scale)), static_cast<long>(limit));
    const auto h = std::min(std::lround(std::ceil(*height * scale)), area.bottom - area.top);
    auto center = (area.left + area.right) / 2;
    const auto inset = Get<double>(args, "bottomInset").value_or(0);
    auto bottom = area.bottom - std::lround((80 - inset) * scale);
    const auto positions = Get<Map>(bridge_.preferences_, protocol::kCaptionPositionsKey);
    const auto key = Utf8FromUtf16(info.szDevice);
    if (positions) {
      if (const auto saved = Get<Map>(*positions, key.c_str())) {
        const auto x = Get<int>(*saved, "x");
        const auto y = Get<int>(*saved, "y");
        if (x && y) {
          center = area.left + std::lround(*x * scale);
          bottom = area.top + std::lround(*y * scale);
        }
      }
    }
    const auto left = std::clamp(center - w / 2, area.left, area.right - w);
    const auto top = std::clamp(bottom - h, area.top, area.bottom - h);
    winrt::check_bool(::SetWindowPos(caption_.GetHandle(), HWND_TOPMOST, left, top, w, h,
                                   SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW));
  }
  return limit / scale;
}

void VoiceController::DragCaption() {
  const auto window = caption_.GetHandle();
  ::ReleaseCapture();
  ::SendMessageW(window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
  if (!::IsWindow(window)) return;
  screen_ = ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  const auto info = DisplayInfo(screen_);
  RECT rect{};
  winrt::check_bool(::GetWindowRect(window, &rect));
  const auto scale = Scale(screen_);
  auto positions = Get<Map>(bridge_.preferences_, protocol::kCaptionPositionsKey).value_or(Map{});
  positions[V(Utf8FromUtf16(info.szDevice))] = V(Map{
    {V("x"), V(static_cast<int>(std::lround(((rect.left + rect.right) / 2 - info.rcWork.left) / scale)))},
    {V("y"), V(static_cast<int>(std::lround((rect.bottom - info.rcWork.top) / scale)))}});
  auto preferences = bridge_.preferences_;
  preferences[V(protocol::kCaptionPositionsKey)] = V(std::move(positions));
  std::string error;
  if (!preferences_store::Save(bridge_.data_directory_ / protocol::kPreferencesFile, preferences, error)) {
    throw std::runtime_error(error);
  }
  bridge_.preferences_ = std::move(preferences);
  caption_.Invoke(protocol::kPositionCaption, V());
}

void VoiceController::CloseDetail() {
  playback_.reset();
  detail_id_.clear();
  audio_.clear();
  if (detail_.GetHandle()) detail_.Destroy();
}

bool VoiceController::WindowRequest(const PlatformBridge::Call& call, PlatformBridge::Result& result) {
  const auto& method = call.method_name();
  const auto& args = channel_values::Arguments(call.arguments());
  if (method == protocol::kShowCaption) {
    if (Require<bool>(args, "open")) {
      screen_ = PointerDisplay();
      if (!caption_.Open()) throw std::runtime_error("无法打开字幕条。");
    } else {
      if (caption_.GetHandle()) caption_.Destroy();
      caption_view_.clear();
    }
    UpdateTray();
  } else if (method == protocol::kPositionCaption) {
    result->Success(V(Position(args)));
    return true;
  } else if (method == protocol::kCaptionMenu) {
    result->Success(CaptionMenu(bridge_.overlay_window_, args));
    return true;
  } else if (method == protocol::kPublishCaption) {
    caption_view_ = args;
    caption_.Invoke(protocol::kPublishCaption, V(args));
  } else if (method == protocol::kShowMeeting) {
    const auto& id = Require<std::string>(args, "id");
    if (id != detail_id_) {
      CloseDetail();
      detail_id_ = id;
      audio_ = Utf16FromUtf8(Require<std::string>(args, "path"));
    }
    if (!detail_.Open()) throw std::runtime_error("无法打开录音详情窗口。");
  } else if (method == protocol::kCloseMeeting) {
    const auto id = Get<std::string>(args, "id");
    if (!id || *id == detail_id_) CloseDetail();
  } else if (method == protocol::kMeetingInfo) {
    result->Success(V(detail_id_));
    return true;
  } else if (method == protocol::kMeetingPlayback || method == protocol::kExportMeetingAudio) {
    if (Require<std::string>(args, "id") != detail_id_ || audio_.empty()) {
      throw std::invalid_argument("录音已关闭。");
    }
    if (method == protocol::kMeetingPlayback) {
      if (!playback_) playback_ = std::make_unique<Playback>(audio_);
      result->Success(playback_->Update(args));
      return true;
    }
    std::string error;
    const auto path = file_dialogs::ChooseSaveLocation(Require<std::string>(args, "suggestedName"), error);
    if (!error.empty()) throw std::runtime_error(error);
    if (path) {
      channel_work::Run(std::move(result), protocol::kSaveFailedError,
          [source = audio_, target = *path]() { return ExportAudio(source, target); }, channel_work::Success);
      return true;
    }
  } else if (method == protocol::kOpenRecordings) {
    const auto path = bridge_.data_directory_ / protocol::kRecordingsDirectory;
    std::filesystem::create_directories(path);
    if (reinterpret_cast<INT_PTR>(::ShellExecuteW(nullptr, L"open", path.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) <= 32) {
      throw std::runtime_error("无法打开录音文件夹。");
    }
  } else {
    return false;
  }
  result->Success();
  return true;
}
