#ifndef RUNNER_PLATFORM_BRIDGE_H_
#define RUNNER_PLATFORM_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/method_channel.h>

#include <filesystem>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "global_hotkeys.h"
#include "overlay_window.h"
#include "selection_capture.h"
#include "speech_service.h"

class ScreenshotController;
class VoiceController;
namespace mcp {
class Host;
}

class PlatformBridge {
 public:
  PlatformBridge(flutter::BinaryMessenger* messenger, OverlayWindow& overlay,
                 HWND__* overlay_window);

  ~PlatformBridge();

  ScreenshotController& Screenshots();
  VoiceController& Voice() const { return *voice_; }
  mcp::Host* Mcp() const { return mcp_.get(); }

  void Emit(const flutter::EncodableMap& event);

  bool Automatic() const;

  static constexpr unsigned kCanInstallUpdate = 0x8003;

  void CheckForUpdates();

  void TranslateClipboard();

  void SetWindowHandlers(std::function<void()> settings_changed,
                         std::function<void(const flutter::EncodableMap&)> history_changed,
                         std::function<void(std::optional<std::string>)> open_settings,
                         std::function<void()> appearance_changed,
                         std::function<void()> app_ready);

  void SystemAppearanceChanged();

  bool PrefersDark() const;

  using Call = flutter::MethodCall<flutter::EncodableValue>;
  using Result = std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  void RouteWindowRequest(const Call& call, Result result);

  int AddAppearanceEngine(flutter::BinaryMessenger* messenger, HWND__* window);

  void RemoveAppearanceEngine(int token);

  void RecordShortcut(const void* owner, Result result);

  void CancelRecording(const void* owner);

 private:
  friend class ScreenshotController;
  friend class CaptureController;
  friend class DocumentWindow;
  friend class VoiceController;
  friend class mcp::Host;
  void ConfigureMcp();

  void HandlePlatform(const Call& call, Result result);
  bool HandleLocal(const Call& call, Result& result);
  bool HandleOverlay(const Call& call, Result& result);
  void HandleAppearance(const Call& call, Result result, HWND__* window);
  void ApplySettings(const flutter::EncodableMap& arguments, Result& result);
  void ReadCredentials(const flutter::EncodableMap& arguments, Result& result);
  void CredentialIds(const flutter::EncodableMap& arguments, Result& result);
  flutter::EncodableMap LoadSettings() const;
  flutter::EncodableMap AppearanceSnapshot(HWND__* window) const;
  void RequestApplication(const char* method, flutter::EncodableValue arguments,
                          SelectionMonitor::Reply reply);
  bool Excluded(const std::wstring& executable) const;
  bool RecordKey(unsigned scan_code, const key_names::Modifiers& modifiers);
  static bool HotkeyRequests(const flutter::EncodableMap& settings,
                             std::vector<GlobalHotkeys::Request>& requests, std::string& error);
  void BroadcastAppearance();

  OverlayWindow& overlay_;
  HWND__* overlay_window_;
  std::filesystem::path data_directory_;
  flutter::EncodableMap preferences_;
  std::string preferences_error_;
  flutter::EncodableMap font_state_;
  flutter::EncodableMap preview_;
  struct AppearanceEngine {
    HWND__* window;
    std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
  };
  std::map<int, AppearanceEngine> window_appearance_;
  int next_appearance_token_ = 1;
  std::function<void()> settings_changed_;
  std::function<void(const flutter::EncodableMap&)> history_changed_;
  std::function<void(std::optional<std::string>)> open_settings_;
  std::function<void()> appearance_changed_;
  std::function<void()> app_ready_;
  std::unique_ptr<SpeechService> speech_;
  std::unique_ptr<VoiceController> voice_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> platform_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> appearance_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> events_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> sink_;
  std::unique_ptr<SelectionCapture> capture_;
  std::unique_ptr<ScreenshotController> screenshots_;
  std::unique_ptr<GlobalHotkeys> hotkeys_;
  std::unique_ptr<mcp::Host> mcp_;
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> recording_;
  const void* recording_owner_ = nullptr;
};

#endif
