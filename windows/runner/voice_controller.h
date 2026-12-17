#ifndef RUNNER_VOICE_CONTROLLER_H_
#define RUNNER_VOICE_CONTROLLER_H_

#include "auxiliary_window.h"
#include "tray_icon.h"
#include "voice_capture.h"
#include "voice_recognition.h"

class VoiceController {
 public:
  explicit VoiceController(PlatformBridge& bridge);
  ~VoiceController();

  void Connect(AuxiliaryWindow& settings, AuxiliaryWindow& history, TrayIcon& tray);
  void Command(const std::string& action, const std::string& source = {});
  std::string MeetingSource() const;
  bool Handle(const PlatformBridge::Call& call, PlatformBridge::Result& result);
  bool Pending() const;
  bool ConfirmQuit();
  void ApplyTheme();

 private:
  struct Playback;
  void UpdateTray();
  void Tick();
  void Capture(const std::string& method, const flutter::EncodableMap& args,
               PlatformBridge::Result& result);
  void PresentCaption(HWND window);
  double Position(const flutter::EncodableMap& args);
  void DragCaption();
  void CloseDetail();
  bool WindowRequest(const PlatformBridge::Call& call, PlatformBridge::Result& result);
  void Report(const std::string& message) const;

  PlatformBridge& bridge_;
  std::shared_ptr<char> alive_ = std::make_shared<char>();
  AuxiliaryWindow* settings_ = nullptr;
  AuxiliaryWindow* history_ = nullptr;
  TrayIcon* tray_ = nullptr;
  AuxiliaryWindow caption_;
  AuxiliaryWindow detail_;
  HMONITOR screen_ = nullptr;
  flutter::EncodableMap caption_view_;
  std::string detail_id_;
  std::filesystem::path audio_;
  std::unique_ptr<Playback> playback_;
  std::string meeting_id_;
  uint64_t started_ = 0;
  uint64_t elapsed_ = 0;
  bool paused_ = false;
  bool quitting_ = false;
  bool confirmed_ = false;
  int meeting_commands_ = 0;
  uint64_t recognition_generation_ = 0;
  std::unique_ptr<voice::Capture> capture_;
  std::shared_ptr<voice::Recognizer> recognizer_ = std::make_shared<voice::Recognizer>();
};

#endif
