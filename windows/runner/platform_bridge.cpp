#include "platform_bridge.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <winrt/base.h>

#include <algorithm>
#include <atomic>
#include <bit>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <map>
#include <optional>
#include <system_error>
#include <utility>
#include <vector>

#include "app_fonts.h"
#include "capture_controller.h"
#include "channel_values.h"
#include "channel_work.h"
#include "clipboard.h"
#include "mcp_host.h"
#include "credentials.h"
#include "file_dialogs.h"
#include "image_commands.h"
#include "language_detection.h"
#include "screenshot_controller.h"
#include "message_window.h"
#include "preferences_store.h"
#include "protocol.h"
#include "text_encoding.h"
#include "text_file.h"
#include "uia_selection.h"
#include "web_link.h"
#include "voice_controller.h"
#include "windows_system.h"

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

std::atomic<HWND> update_window{nullptr};

int __cdecl CanInstallUpdate() {
  const auto window = update_window.load();
  DWORD_PTR allowed = 0;
  return window && ::SendMessageTimeoutW(window, PlatformBridge::kCanInstallUpdate, 0, 0,
                                         SMTO_ABORTIFHUNG | SMTO_ERRORONEXIT, 5000, &allowed) &&
         allowed != 0;
}

bool PrepareUpdater(HWND window) {
  if (!::FindResourceA(nullptr, "EdDSAPub", "EDDSA")) return false;
  static const auto library = ::LoadLibraryExW(L"WinSparkle.dll", nullptr,
      LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!library) return false;
  const auto automatic = std::bit_cast<void(__cdecl*)(int)>(
      ::GetProcAddress(library, "win_sparkle_set_automatic_check_for_updates"));
  const auto version = std::bit_cast<void(__cdecl*)(const wchar_t*)>(
      ::GetProcAddress(library, "win_sparkle_set_app_build_version"));
  const auto guard = std::bit_cast<void(__cdecl*)(int(__cdecl*)())>(
      ::GetProcAddress(library, "win_sparkle_set_can_shutdown_callback"));
  if (!automatic || !version || !guard) return false;
  automatic(0);
  version(std::to_wstring(FLUTTER_VERSION_BUILD).c_str());
  update_window.store(window);
  guard(CanInstallUpdate);
  return true;
}

const std::map<std::string, std::pair<int64_t, int64_t>>& AccentSwatches() {
  static const std::map<std::string, std::pair<int64_t, int64_t>> swatches{
      {"blue", {0xFF2F6FE4, 0xFF4C8DFF}},
      {"purple", {0xFF6E56CF, 0xFF9B8AFB}},
      {"pink", {0xFFC9356E, 0xFFF06A97}},
      {"orange", {0xFFC2560F, 0xFFFF8F4D}},
      {"green", {0xFF0B7F72, 0xFF2EC4AE}},
      {"graphite", {0xFF57606C, 0xFFA3AAB4}},
  };
  return swatches;
}

std::optional<std::pair<int64_t, int64_t>> AccentPair(const std::string& mode) {
  auto swatch = AccentSwatches().find(mode);
  if (swatch != AccentSwatches().end()) {
    return swatch->second;
  }
  if (mode.size() != 7 || mode[0] != '#') {
    return std::nullopt;
  }
  char* end = nullptr;
  int64_t rgb = std::strtoll(mode.c_str() + 1, &end, 16);
  if (end != mode.c_str() + mode.size()) {
    return std::nullopt;
  }
  auto lift = [](int64_t channel) {
    return channel + static_cast<int64_t>(
                         std::llround(static_cast<double>(255 - channel) * protocol::kAccentCustomDarkLift));
  };
  int64_t dark = lift((rgb >> 16) & 0xFF) << 16 | lift((rgb >> 8) & 0xFF) << 8 |
                 lift(rgb & 0xFF);
  return std::make_pair(0xFF000000 | rgb, 0xFF000000 | dark);
}

using channel_values::Find;
using channel_values::Get;

std::optional<EncodableMap> StringMap(const EncodableValue& value) {
  const auto* map = std::get_if<EncodableMap>(&value);
  if (!map) {
    return std::nullopt;
  }
  for (const auto& [key, item] : *map) {
    if (!std::holds_alternative<std::string>(key) ||
        !std::holds_alternative<std::string>(item)) {
      return std::nullopt;
    }
  }
  return *map;
}

}

PlatformBridge::PlatformBridge(flutter::BinaryMessenger* messenger, OverlayWindow& overlay,
                               HWND__* overlay_window)
    : overlay_(overlay), overlay_window_(overlay_window),
      data_directory_(windows_system::DataDirectory()) {
  bool first_launch;
  preferences_ = preferences_store::Load(
      data_directory_ / protocol::kPreferencesFile, preferences_error_, first_launch);
  if (first_launch) {
    std::string error;
    windows_system::SetLaunchAtLogin(true, error);
  }
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  platform_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, protocol::kPlatformChannel, &codec);
  platform_->SetMethodCallHandler([this](const Call& call, Result result) {
    HandlePlatform(call, std::move(result));
  });
  appearance_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, protocol::kAppearanceChannel, &codec);
  appearance_->SetMethodCallHandler([this](const Call& call, Result result) {
    HandleAppearance(call, std::move(result), overlay_window_);
  });
  events_ = std::make_unique<flutter::EventChannel<EncodableValue>>(
      messenger, protocol::kPlatformEventsChannel, &codec);
  events_->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
          [this](const EncodableValue*,
                 std::unique_ptr<flutter::EventSink<EncodableValue>>&& sink)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            sink_ = std::move(sink);
            return nullptr;
          },
          [this](const EncodableValue*)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            sink_ = nullptr;
            return nullptr;
          }));
  voice_ = std::make_unique<VoiceController>(*this);
  screenshots_ = std::make_unique<ScreenshotController>(*this);
  capture_ = std::make_unique<SelectionCapture>(SelectionCapture::Delegate{
      [this](const char* method, EncodableValue arguments, SelectionMonitor::Reply reply) {
        RequestApplication(method, std::move(arguments), std::move(reply));
      },
      [this](const EncodableMap& event) { Emit(event); },
      [this]() { return Automatic() && !screenshots_->Active(); },
      [this](const std::wstring& executable) { return Excluded(executable); },
      [this](const std::string& session_id) { overlay_.Hide(session_id); },
      [this](long x, long y) {
        screenshots_->SelectPin({x, y});
        return screenshots_->Active() || overlay_.Contains(x, y);
      },
      [this]() { return PrefersDark(); },
      [this]() { return screenshots_->Escape(); },
      [this]() { return screenshots_->Active(); },
      [this](unsigned message, long x, long y) { screenshots_->Media().Mouse(message, {x, y}); },
  });
  hotkeys_ = std::make_unique<GlobalHotkeys>(
      [this](const std::string& gesture, shortcut_rules::Shortcut shortcut) {
        if (screenshots_->HandleGlobalHotKey(shortcut)) return;
        if (gesture == protocol::kScreenshotGesture) {
          screenshots_->Freeze();
        } else if (gesture == protocol::kSpeechCaptions || gesture == protocol::kSpeechMeeting) {
          voice_->Command(gesture);
        } else {
          capture_->Capture(gesture);
        }
      });
  try {
    mcp_ = std::make_unique<mcp::Host>(*this, data_directory_);
    ConfigureMcp();
  } catch (...) {
    mcp_.reset();
    ::OutputDebugStringW(Utf16FromUtf8("TranSnap MCP unavailable: " + channel_work::Error()).c_str());
  }
}

PlatformBridge::~PlatformBridge() {
  update_window.store(nullptr);
  mcp_.reset();
  voice_.reset();
  screenshots_.reset();
}

ScreenshotController& PlatformBridge::Screenshots() {
  return *screenshots_;
}

bool PlatformBridge::HotkeyRequests(const EncodableMap& settings,
                                    std::vector<GlobalHotkeys::Request>& requests,
                                    std::string& error) {
  for (const auto& purpose : shortcut_rules::kPurposes) {
    const auto* value = Find(settings, purpose.preference_key);
    if (!value || value->IsNull()) {
      continue;
    }
    const auto* map = std::get_if<EncodableMap>(value);
    auto key = map ? Get<std::string>(*map, "key") : std::nullopt;
    auto list = map ? Get<EncodableList>(*map, "modifiers") : std::nullopt;
    std::vector<std::string> modifiers;
    for (const auto& item : list ? *list : EncodableList{}) {
      const auto* name = std::get_if<std::string>(&item);
      modifiers.push_back(name ? *name : "");
    }
    std::string reason;
    auto shortcut = key && list ? shortcut_rules::Parse(*key, modifiers, reason) : std::nullopt;
    if (!shortcut) {
      error = std::string("「") + purpose.title + "」" + (reason.empty() ? "格式无效。" : reason);
      return false;
    }
    requests.push_back({&purpose, *shortcut});
  }
  return true;
}

void PlatformBridge::RequestApplication(const char* method, EncodableValue arguments,
                                        SelectionMonitor::Reply reply) {
  auto shared = std::make_shared<SelectionMonitor::Reply>(std::move(reply));
  platform_->InvokeMethod(
      method, std::make_unique<EncodableValue>(std::move(arguments)),
      std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
          [shared](const EncodableValue* value) { (*shared)(value); },
          [shared](const std::string&, const std::string&, const EncodableValue*) {
            (*shared)(nullptr);
          },
          [shared]() { (*shared)(nullptr); }));
}

void PlatformBridge::RecordShortcut(const void* owner, Result result) {
  if (recording_) {
    recording_->Success();
  }
  recording_ = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
  recording_owner_ = owner;
  capture_->Record([this](unsigned scan_code, const key_names::Modifiers& modifiers) {
    return RecordKey(scan_code, modifiers);
  });
}

void PlatformBridge::CancelRecording(const void* owner) {
  if (!recording_ || recording_owner_ != owner) {
    return;
  }
  recording_.reset();
  recording_owner_ = nullptr;
  capture_->Record(nullptr);
}

bool PlatformBridge::RecordKey(unsigned scan_code, const key_names::Modifiers& modifiers) {
  auto name = key_names::Name(scan_code);
  if (!name || !recording_) {
    return false;
  }
  auto recording = std::move(recording_);
  recording_owner_ = nullptr;
  if (*name == protocol::kEscapeKeyName) {
    recording->Success();
    return true;
  }
  std::vector<std::string> names = key_names::ModifierNames(modifiers);
  std::string error;
  if (!shortcut_rules::Parse(*name, names, error)) {
    recording->Error(protocol::kShortcutInvalidError, error);
    return true;
  }
  EncodableList list;
  for (const auto& modifier : names) {
    list.push_back(EncodableValue(modifier));
  }
  recording->Success(EncodableValue(EncodableMap{
      {EncodableValue("key"), EncodableValue(*name)},
      {EncodableValue("modifiers"), EncodableValue(list)},
      {EncodableValue("label"), EncodableValue(windows_system::KeyLabel(scan_code))},
  }));
  return true;
}

bool PlatformBridge::PrefersDark() const {
  auto mode = Get<std::string>(preview_, protocol::kGlassAppearanceKey);
  if (!mode) {
    mode = Get<std::string>(preferences_, protocol::kGlassAppearanceKey);
  }
  if (mode == protocol::kAppearanceDark) {
    return true;
  }
  if (mode == protocol::kAppearanceLight) {
    return false;
  }
  return windows_system::SystemPrefersDark();
}

bool PlatformBridge::Excluded(const std::wstring& executable) const {
  const auto* excluded = Find(preferences_, protocol::kExcludedAppsKey);
  const auto* apps = excluded ? std::get_if<EncodableMap>(excluded) : nullptr;
  if (!apps || executable.empty()) {
    return false;
  }
  const auto target = FoldWindowsName(executable);
  return std::any_of(apps->begin(), apps->end(), [&](const auto& entry) {
    const auto* id = std::get_if<std::string>(&entry.first);
    return id && FoldWindowsName(Utf16FromUtf8(*id)) == target;
  });
}

void PlatformBridge::Emit(const EncodableMap& event) {
  if (sink_) {
    sink_->Success(EncodableValue(event));
  }
}

void PlatformBridge::TranslateClipboard() {
  const auto text = clipboard::ReadText();
  if (!uia_selection::IsUsable(text)) {
    message_window::Show(L"剪贴板中没有文字", L"请先复制文字，再从菜单翻译。", protocol::kAcknowledgeButton,
                         PrefersDark());
    return;
  }
  capture_->Translate(*text, "剪贴板");
}

bool PlatformBridge::Automatic() const {
  return Get<bool>(preferences_, protocol::kAutomaticKey).value_or(true);
}

void PlatformBridge::SetWindowHandlers(std::function<void()> settings_changed,
                                       std::function<void(const flutter::EncodableMap&)> history_changed,
                                       std::function<void(std::optional<std::string>)> open_settings,
                                       std::function<void()> appearance_changed,
                                       std::function<void()> app_ready) {
  settings_changed_ = std::move(settings_changed);
  history_changed_ = std::move(history_changed);
  open_settings_ = std::move(open_settings);
  appearance_changed_ = std::move(appearance_changed);
  app_ready_ = std::move(app_ready);
}

void PlatformBridge::SystemAppearanceChanged() {
  BroadcastAppearance();
}

void PlatformBridge::CheckForUpdates() {
  platform_->InvokeMethod(
      protocol::kCheckForUpdates, nullptr,
      std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
          nullptr,
          [this](const std::string& code, const std::string& message, const EncodableValue*) {
            message_window::Show(L"无法检查更新", Utf16FromUtf8(message.empty() ? code : message),
                                 protocol::kAcknowledgeButton, PrefersDark());
          },
          nullptr));
}

void PlatformBridge::HandlePlatform(const Call& call, Result result) {
  if (!HandleLocal(call, result)) {
    result->NotImplemented();
  }
}

void PlatformBridge::RouteWindowRequest(const Call& call, Result result) {
  if (HandleLocal(call, result)) {
    return;
  }
  std::shared_ptr<flutter::MethodResult<EncodableValue>> shared(std::move(result));
  platform_->InvokeMethod(
      call.method_name(),
      call.arguments() ? std::make_unique<EncodableValue>(*call.arguments())
                       : nullptr,
      std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
          [shared](const EncodableValue* value) {
            shared->Success(value ? *value : EncodableValue());
          },
          [shared](const std::string& code, const std::string& message,
                   const EncodableValue* details) {
            shared->Error(code, message, details ? *details : EncodableValue());
          },
          [shared]() { shared->NotImplemented(); }));
}

int PlatformBridge::AddAppearanceEngine(flutter::BinaryMessenger* messenger, HWND__* window) {
  int token = next_appearance_token_++;
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, protocol::kAppearanceChannel,
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([this, window](const Call& call, Result result) {
    HandleAppearance(call, std::move(result), window);
  });
  window_appearance_.emplace(token, AppearanceEngine{window, std::move(channel)});
  return token;
}

void PlatformBridge::RemoveAppearanceEngine(int token) {
  auto entry = window_appearance_.find(token);
  if (entry == window_appearance_.end()) {
    return;
  }
  entry->second.channel->SetMethodCallHandler(nullptr);
  window_appearance_.erase(entry);
}

bool PlatformBridge::HandleOverlay(const Call& call, Result& result) {
  const std::string& method = call.method_name();
  bool overlay_method = method == protocol::kShowOverlay || method == protocol::kHideOverlay ||
                        method == protocol::kSetOverlaySize || method == protocol::kDragOverlay;
  const auto* arguments = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  if (!overlay_method) {
    return false;
  }
  auto session = arguments ? Get<std::string>(*arguments, "sessionId") : std::nullopt;
  if (!session) {
    result->Error(protocol::kBadArgsError, method + " 需要 sessionId");
    return true;
  }
  if (method == protocol::kDragOverlay) {
    overlay_.Drag(*session);
    result->Success();
    return true;
  }
  if (method == protocol::kHideOverlay) {
    capture_->Hide(*session);
    result->Success();
    return true;
  }
  if (!capture_->IsCurrent(*session)) {
    result->Success();
    return true;
  }
  auto width = Get<double>(*arguments, "width");
  auto height = Get<double>(*arguments, "height");
  auto x = Get<double>(*arguments, "x");
  auto y = Get<double>(*arguments, "y");
  bool show = method == protocol::kShowOverlay;
  bool valid = width && height && std::isfinite(*width) && std::isfinite(*height) &&
               *width > 0 && *height > 0 &&
               (!show || (x && y && std::isfinite(*x) && std::isfinite(*y)));
  if (!valid) {
    result->Error(protocol::kBadArgsError, "Overlay 坐标和尺寸必须有效");
    return true;
  }
  if (show) {
    overlay_.Show(*session, *x, *y, *width, *height);
  } else {
    overlay_.Resize(*session, *width, *height);
  }
  result->Success();
  return true;
}

bool PlatformBridge::HandleLocal(const Call& call, Result& result) {
  const std::string& method = call.method_name();
  const auto* arguments = call.arguments()
                              ? std::get_if<EncodableMap>(call.arguments())
                              : nullptr;
  EncodableMap empty;
  const EncodableMap& args = arguments ? *arguments : empty;
  if (voice_->Handle(call, result) || HandleOverlay(call, result)) {
    return true;
  }
  if (method == protocol::kCapabilities) {
    EncodableList capabilities{EncodableValue(protocol::kScreenshotCapability),
                               EncodableValue(protocol::kRecordingCapability),
                               EncodableValue(protocol::kLiveCapability),
                               EncodableValue(protocol::kSpeechCapability),
                               EncodableValue(protocol::kSherpaOnnxCapability)};
    if (mcp_) capabilities.emplace_back(protocol::kMcpCapability);
    result->Success(EncodableValue(std::move(capabilities)));
  } else if (method == protocol::kMcpHelperPath) {
    if (mcp_) result->Success(EncodableValue(mcp_->Helper()));
    else result->Error(protocol::kMcpUnavailableError, protocol::mcp::kUntrusted);
  } else if (method == protocol::kPublishLiveRegion) {
    screenshots_->Media().PublishLive(args);
    result->Success();
  } else if (method == protocol::kSystemShortcuts) {
    EncodableList slots;
    for (const auto& shortcut : hotkeys_->UnavailableSlots()) {
      const auto key = key_names::Name(shortcut.scan_code);
      if (!key) continue;
      EncodableList modifiers;
      for (const auto& name : key_names::ModifierNames(shortcut.modifiers)) modifiers.emplace_back(name);
      slots.emplace_back(EncodableMap{{EncodableValue("key"), EncodableValue(*key)},
                                      {EncodableValue("modifiers"), EncodableValue(std::move(modifiers))}});
    }
    result->Success(EncodableValue(std::move(slots)));
  } else if (method == protocol::kOpenFile) {
    auto path = Get<std::string>(args, "path");
    if (!path || path->empty()) {
      result->Error(protocol::kBadArgsError, "缺少图片文件路径。");
    } else {
      screenshots_->OpenFile(Utf16FromUtf8(*path));
      result->Success(EncodableValue(true));
    }
  } else if (method == protocol::kPublishScreenshotTranslation) {
    screenshots_->Publish(args);
    result->Success();
  } else if (HandleImageCommand(call, result, data_directory_ / L"Stickers")) {
    return true;
  } else if (method == protocol::kLoadSettings) {
    if (!preferences_error_.empty()) {
      result->Error(protocol::kBadSettingsError, preferences_error_);
      return true;
    }
    result->Success(EncodableValue(LoadSettings()));
  } else if (method == protocol::kApplicationSupportPath) {
    std::error_code code;
    std::filesystem::create_directories(data_directory_, code);
    if (data_directory_.empty() || code) {
      result->Error(protocol::kSettingsFailedError, "无法创建应用数据目录。");
      return true;
    }
    result->Success(EncodableValue(Utf8FromUtf16(data_directory_.wstring().c_str())));
  } else if (method == protocol::kOpenSettings) {
    open_settings_(Get<std::string>(args, "page"));
    result->Success();
  } else if (method == protocol::kTranslateText) {
    auto text = Get<std::string>(args, "text");
    auto source = Get<std::string>(args, "sourceAppName");
    if (!text || !source) {
      result->Error(protocol::kBadArgsError, "translateText 需要 text/sourceAppName");
      return true;
    }
    capture_->Translate(*text, *source);
    result->Success();
  } else if (method == protocol::kApplySettings) {
    ApplySettings(args, result);
  } else if (method == protocol::kReadCredentials) {
    ReadCredentials(args, result);
  } else if (method == protocol::kCredentialIds) {
    CredentialIds(args, result);
  } else if (method == protocol::kPublishFontState) {
    font_state_ = args;
    app_fonts::Update(args);
    BroadcastAppearance();
    result->Success();
  } else if (method == protocol::kPrepareUpdater) {
    if (PrepareUpdater(overlay_window_)) {
      result->Success(EncodableValue(true));
    } else {
      result->Error(protocol::kUpdaterUnavailableError, "更新组件或签名公钥不可用。");
    }
  } else if (method == protocol::kAppReady) {
    app_ready_();
    result->Success();
  } else if (method == protocol::kPerfMark) {
    result->Success();
  } else if (method == protocol::kAppStartFailed) {
    result->Success();
    message_window::Show(
        L"TranSnap 无法启动",
        L"主程序初始化失败：" +
            Utf16FromUtf8(Get<std::string>(args, "message").value_or(std::string())),
        protocol::kQuitButton, PrefersDark());
    std::_Exit(EXIT_FAILURE);
  } else if (method == protocol::kPreviewAppearance) {
    preview_ = args;
    BroadcastAppearance();
    result->Success();
  } else if (method == protocol::kLanguageCandidates) {
    auto text = Get<std::string>(args, "text");
    if (!text || !Get<EncodableMap>(args, "hints")) {
      result->Error(protocol::kBadArgsError, "缺少待识别文本或语言权重");
      return true;
    }
    std::string error;
    auto candidates = language_detection::Candidates(*text, error);
    if (!candidates) {
      result->Error(protocol::kDetectFailedError, error);
      return true;
    }
    result->Success(EncodableValue(*candidates));
  } else if (method == protocol::kSpeak) {
    auto text = Get<std::string>(args, "text");
    auto language = Get<std::string>(args, "language");
    if (!text || !language) {
      result->Error(protocol::kBadArgsError, "speak 需要 text/language");
      return true;
    }
    std::shared_ptr<flutter::MethodResult<EncodableValue>> shared(std::move(result));
    try {
      if (!speech_) {
        speech_ = std::make_unique<SpeechService>();
      }
      speech_->Speak(*text, *language, [shared]() { shared->Success(); });
    } catch (const winrt::hresult_error& error) {
      shared->Error(protocol::kSpeechFailedError, Utf8FromUtf16(error.message().c_str()));
    }
  } else if (method == protocol::kStopSpeech) {
    if (speech_) {
      speech_->Stop();
    }
    result->Success();
  } else if (method == protocol::kRetainOverlay) {
    auto session = Get<std::string>(args, "sessionId");
    if (!session) {
      result->Error(protocol::kBadArgsError, "retainOverlay 需要 sessionId");
      return true;
    }
    capture_->Retain(*session);
    result->Success();
  } else if (method == protocol::kShowOverlayTooltip) {
    auto session = Get<std::string>(args, "sessionId");
    auto message = Get<std::string>(args, "message");
    auto x = Get<double>(args, "x");
    auto y = Get<double>(args, "y");
    auto width = Get<double>(args, "width");
    auto height = Get<double>(args, "height");
    if (!session || !message || !x || !y || !width || !height) {
      result->Error(protocol::kBadArgsError,
                    "showOverlayTooltip 需要 sessionId/message/x/y/width/height");
      return true;
    }
    overlay_.ShowTooltip(*session, *message, *x, *y, *width, *height, PrefersDark());
    result->Success();
  } else if (method == protocol::kHideOverlayTooltip) {
    overlay_.HideTooltip();
    result->Success();
  } else if (method == protocol::kReadSelectionForTranslation) {
    auto session = Get<std::string>(args, "sessionId");
    if (!session) {
      result->Error(protocol::kBadArgsError, "读取选区需要 sessionId");
      return true;
    }
    std::shared_ptr<flutter::MethodResult<EncodableValue>> shared(std::move(result));
    capture_->ReadForTranslation(*session, [shared](const SelectionCapture::Outcome& outcome) {
      if (outcome.secure && !uia_selection::IsUsable(outcome.text)) {
        shared->Error(protocol::kSecureFieldFailure, "密码框中的文字不会被读取。");
        return;
      }
      shared->Success(outcome.text ? EncodableValue(*outcome.text) : EncodableValue());
    });
  } else if (method == protocol::kReplaceSelection) {
    auto session = Get<std::string>(args, "sessionId");
    auto text = Get<std::string>(args, "text");
    auto focused_only = Get<bool>(args, "focusedOnly");
    if (!session || !text || !focused_only) {
      result->Error(protocol::kBadArgsError, "替换选区需要 sessionId/text/focusedOnly");
      return true;
    }
    std::shared_ptr<flutter::MethodResult<EncodableValue>> shared(std::move(result));
    capture_->Replace(*session, *text, *focused_only, [shared](std::optional<std::string> failure) {
      shared->Success(failure ? EncodableValue(*failure) : EncodableValue());
    });
  } else if (method == protocol::kShowInputFailure) {
    auto session = Get<std::string>(args, "sessionId");
    auto message = Get<std::string>(args, "message");
    if (!session || !message) {
      result->Error(protocol::kBadArgsError, "showInputFailure 需要 sessionId/message");
      return true;
    }
    capture_->ShowInputFailure(*session, *message);
    result->Success();
  } else if (method == protocol::kChooseExcludedApp) {
    std::string error;
    auto application = file_dialogs::ChooseApplication(error);
    if (!error.empty()) {
      result->Error(protocol::kSettingsFailedError, error);
      return true;
    }
    if (!application) {
      result->Success();
      return true;
    }
    std::wstring path = application->wstring();
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue("id"), EncodableValue(Utf8FromUtf16(path.c_str()))},
        {EncodableValue("name"), EncodableValue(windows_system::ApplicationDisplayName(path))},
    }));
  } else if (method == protocol::kOpenLink) {
    auto url = Get<std::string>(args, "url");
    if (!url || !web_link::IsOpenable(*url)) {
      result->Error(protocol::kBadArgsError, "只能打开 http 或 https 链接。");
      return true;
    }
    result->Success(EncodableValue(windows_system::OpenLink(*url)));
  } else if (method == protocol::kOpenGlossaryFile) {
    std::string error;
    auto file = file_dialogs::ChooseGlossaryFile(error);
    auto text = file ? text_file::ReadUtf8(*file, error) : std::nullopt;
    if (!error.empty()) {
      result->Error(protocol::kSettingsFailedError, error);
      return true;
    }
    if (!text) {
      result->Success();
      return true;
    }
    std::string format = Utf8FromUtf16(file->extension().wstring().c_str());
    format.erase(0, format.empty() ? 0 : 1);
    std::transform(format.begin(), format.end(), format.begin(),
                   [](unsigned char character) { return static_cast<char>(std::tolower(character)); });
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue("name"), EncodableValue(Utf8FromUtf16(file->filename().wstring().c_str()))},
        {EncodableValue("format"), EncodableValue(format)},
        {EncodableValue("text"), EncodableValue(*text)},
    }));
  } else if (method == protocol::kSaveTextFile) {
    auto text = Get<std::string>(args, "text");
    auto name = Get<std::string>(args, "suggestedName");
    if (!text || !name) {
      result->Error(protocol::kBadArgsError, "saveTextFile 需要 text/suggestedName");
      return true;
    }
    std::string error;
    auto file = file_dialogs::ChooseSaveLocation(*name, error);
    if (!error.empty()) {
      result->Error(protocol::kSaveFailedError, error);
      return true;
    }
    if (!file) {
      result->Success();
      return true;
    }
    if (!text_file::WriteAtomically(*file, *text)) {
      result->Error(protocol::kSaveFailedError, "无法写入文件：" + Utf8FromUtf16(file->wstring().c_str()));
      return true;
    }
    result->Success(EncodableValue(Utf8FromUtf16(file->wstring().c_str())));
  } else if (method == protocol::kHistoryChanged) {
    if (history_changed_) {
      history_changed_(args);
    }
    result->Success();
  } else if (method == protocol::kSystemStatus) {
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue(protocol::kAppVersionKey), EncodableValue(FLUTTER_VERSION)},
        {EncodableValue(protocol::kLoginNeedsApprovalKey), EncodableValue(false)},
    }));
  } else {
    return false;
  }
  return true;
}

void PlatformBridge::HandleAppearance(const Call& call, Result result, HWND__* window) {
  if (call.method_name() == protocol::kGetAppearance) {
    result->Success(EncodableValue(AppearanceSnapshot(window)));
    return;
  }
  result->NotImplemented();
}

EncodableMap PlatformBridge::LoadSettings() const {
  EncodableMap settings = preferences_;
  settings[EncodableValue(protocol::kSystemLanguageKey)] =
      EncodableValue(windows_system::SystemLanguage());
  settings[EncodableValue(protocol::kLaunchAtLoginKey)] =
      EncodableValue(windows_system::LaunchAtLogin());
  return settings;
}

void PlatformBridge::ApplySettings(const EncodableMap& arguments, Result& result) {
  auto settings = Get<EncodableMap>(arguments, "settings");
  auto credentials = Get<EncodableMap>(arguments, "credentials");
  auto login = settings ? Get<bool>(*settings, protocol::kLaunchAtLoginKey)
                        : std::nullopt;
  if (!settings || !credentials || !login ||
      !Get<double>(*settings, protocol::kGlassOpacityKey)) {
    result->Error(protocol::kBadSettingsError, "系统设置参数不完整。");
    return;
  }
  if (const auto* positions = Find(preferences_, protocol::kCaptionPositionsKey)) {
    (*settings)[EncodableValue(protocol::kCaptionPositionsKey)] = *positions;
  }
  std::vector<std::pair<std::string, std::optional<EncodableMap>>> requested;
  for (const auto& [key, value] : *credentials) {
    const auto* id = std::get_if<std::string>(&key);
    auto map = value.IsNull() ? std::nullopt : StringMap(value);
    if (!id || (!value.IsNull() && !map)) {
      result->Error(protocol::kBadSettingsError, "系统设置参数不完整。");
      return;
    }
    requested.emplace_back(*id, map);
  }
  std::string error;
  std::vector<GlobalHotkeys::Request> hotkey_requests;
  if (!HotkeyRequests(*settings, hotkey_requests, error)) {
    result->Error(protocol::kSettingsFailedError, error);
    return;
  }
  std::vector<std::pair<std::string, std::optional<EncodableMap>>> previous;
  for (const auto& [id, value] : requested) {
    EncodableMap existing;
    auto lookup = credentials::Read(id, existing, error);
    if (lookup == credentials::Lookup::kFailed) {
      result->Error(protocol::kSettingsFailedError, error);
      return;
    }
    previous.emplace_back(id, lookup == credentials::Lookup::kFound
                                  ? std::optional<EncodableMap>(existing)
                                  : std::nullopt);
  }
  bool previous_login = windows_system::LaunchAtLogin();
  size_t written = 0;
  bool login_changed = false;
  bool succeeded = true;
  for (const auto& [id, value] : requested) {
    if (!credentials::Store(id, value, error)) {
      succeeded = false;
      break;
    }
    ++written;
  }
  if (succeeded && *login != previous_login) {
    succeeded = windows_system::SetLaunchAtLogin(*login, error);
    login_changed = succeeded;
  }
  bool hotkeys_changed = false;
  if (succeeded) {
    succeeded = hotkeys_->Apply(hotkey_requests, error);
    hotkeys_changed = succeeded;
  }
  if (succeeded) {
    succeeded = preferences_store::Save(
        data_directory_ / protocol::kPreferencesFile, *settings, error);
  }
  if (!succeeded) {
    std::string rollback_error;
    bool restored = true;
    for (size_t index = written; index > 0; --index) {
      const auto& [id, value] = previous[index - 1];
      restored = credentials::Store(id, value, rollback_error) && restored;
    }
    if (login_changed) {
      restored = windows_system::SetLaunchAtLogin(previous_login, rollback_error) &&
                 restored;
    }
    std::vector<GlobalHotkeys::Request> previous_hotkeys;
    if (hotkeys_changed && HotkeyRequests(preferences_, previous_hotkeys, rollback_error)) {
      restored = hotkeys_->Apply(previous_hotkeys, rollback_error) && restored;
    }
    if (!restored) {
      result->Error(protocol::kRollbackFailedError,
                    "设置未保存，无法恢复部分系统设置或凭据，请检查凭据管理器与登录时启动设置。");
      return;
    }
    result->Error(protocol::kSettingsFailedError, error);
    return;
  }
  preferences_ = *settings;
  preferences_error_.clear();
  preview_.clear();
  BroadcastAppearance();
  capture_->Cancel(protocol::kSelectionInvalidatedEvent);
  result->Success();
}

void PlatformBridge::ReadCredentials(const EncodableMap& arguments, Result& result) {
  auto id = Get<std::string>(arguments, "id");
  if (!id) {
    result->Error(protocol::kBadArgsError, "缺少服务标识。");
    return;
  }
  EncodableMap value;
  std::string error;
  if (credentials::Read(*id, value, error) == credentials::Lookup::kFailed) {
    result->Error(protocol::kCredentialsFailedError, error);
    return;
  }
  result->Success(EncodableValue(value));
}

void PlatformBridge::CredentialIds(const EncodableMap& arguments, Result& result) {
  EncodableList saved;
  for (const auto& item : Get<EncodableList>(arguments, "ids").value_or(EncodableList{})) {
    const auto* id = std::get_if<std::string>(&item);
    if (!id) {
      continue;
    }
    EncodableMap value;
    std::string error;
    auto lookup = credentials::Read(*id, value, error);
    if (lookup == credentials::Lookup::kFailed) {
      result->Error(protocol::kCredentialsFailedError, error);
      return;
    }
    if (lookup == credentials::Lookup::kFound) {
      saved.push_back(EncodableValue(*id));
    }
  }
  result->Success(EncodableValue(saved));
}

EncodableMap PlatformBridge::AppearanceSnapshot(HWND__* window) const {
  EncodableMap visual = preferences_;
  for (const auto& [key, value] : preview_) {
    visual[key] = value;
  }
  auto accent = AccentPair(Get<std::string>(visual, protocol::kAccentColorKey)
                               .value_or(protocol::kAppearanceSystem));
  int64_t system = windows_system::SystemAccent();
  auto snapshot = preferences_store::WindowGlass(
      visual, windows_system::SupportsAcrylic(),
      windows_system::SystemPrefersOpaqueGlass() || !windows_system::HasAcrylic(window));
  snapshot.insert({
      {EncodableValue(protocol::kGlassAppearanceKey),
       EncodableValue(Get<std::string>(visual, protocol::kGlassAppearanceKey)
                          .value_or(protocol::kAppearanceSystem))},
      {EncodableValue(protocol::kAccentForegroundKey),
       EncodableValue(Get<std::string>(visual, protocol::kAccentForegroundKey)
                          .value_or(protocol::kAccentForegroundAuto))},
      {EncodableValue(protocol::kAccentLightKey),
       EncodableValue(accent ? accent->first : system)},
      {EncodableValue(protocol::kAccentDarkKey),
       EncodableValue(accent ? accent->second : system)},
      {EncodableValue(protocol::kFontSetKey),
       EncodableValue(Get<std::string>(visual, protocol::kFontSetKey)
                          .value_or(protocol::kFontSetFallback))},
      {EncodableValue(protocol::kFontsDirectoryKey),
       EncodableValue(Utf8FromUtf16((data_directory_ / protocol::kFontsDirectoryName).wstring().c_str()))},
      {EncodableValue(protocol::kFontStateKey), EncodableValue(font_state_)},
  });
  return snapshot;
}

void PlatformBridge::ConfigureMcp() {
  if (!mcp_ || !preferences_error_.empty() || data_directory_.empty()) return;
  const bool dark = PrefersDark();
  const auto colors = AppearanceSnapshot(overlay_window_);
  const auto accent = channel_values::Require<int64_t>(colors, dark ? protocol::kAccentDarkKey : protocol::kAccentLightKey);
  mcp_->Configure(preferences_, dark, static_cast<uint32_t>(accent) & 0xffffff);
}

void PlatformBridge::BroadcastAppearance() {
  ConfigureMcp();
  if (appearance_changed_) {
    appearance_changed_();
  }
  appearance_->InvokeMethod(protocol::kAppearanceChanged,
                            std::make_unique<EncodableValue>(AppearanceSnapshot(overlay_window_)));
  for (const auto& entry : window_appearance_) {
    entry.second.channel->InvokeMethod(
        protocol::kAppearanceChanged,
        std::make_unique<EncodableValue>(AppearanceSnapshot(entry.second.window)));
  }
}
