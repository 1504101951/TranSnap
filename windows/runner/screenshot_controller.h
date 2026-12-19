#ifndef RUNNER_SCREENSHOT_CONTROLLER_H_
#define RUNNER_SCREENSHOT_CONTROLLER_H_

#include <windows.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "auxiliary_window.h"
#include "pin_windows.h"
#include "screen_capture.h"
#include "shortcut_rules.h"

class CaptureController;

class ScreenshotController {
 public:
  explicit ScreenshotController(PlatformBridge& bridge);
  ~ScreenshotController();

  CaptureController& Media();
  void Freeze(HMONITOR selected = nullptr);
  void OpenImage(bool from_clipboard);
  void OpenFile(const std::filesystem::path& path);
  bool Active() const;
  bool HandleGlobalHotKey(const shortcut_rules::Shortcut& shortcut);
  void SelectPin(POINT point);
  bool Escape();
  void Refresh();
  void Publish(const flutter::EncodableMap& state);

 private:
  friend class CaptureController;
  void HideEditors();
  void RestoreEditors();

  struct Editor;
  struct Source;
  void Load(std::function<std::vector<Source>()> read, bool screen = false);
  void Open(Source source);
  void Close();
  void Dismiss();
  flutter::EncodableMap Preferences() const;
  bool Handle(Editor& editor, const PlatformBridge::Call& call, PlatformBridge::Result& result);
  void Export(Editor& editor, const std::string& method, const flutter::EncodableMap& args,
              PlatformBridge::Result result);
  void Record(const std::string& id, int64_t time, std::vector<uint8_t> png);

  PlatformBridge& bridge_;
  PinWindows pins_;
  std::vector<std::unique_ptr<Editor>> editors_;
  std::shared_ptr<char> session_;
  const std::shared_ptr<char> lifetime_ = std::make_shared<char>();
  std::string preview_owner_;
  HWND previous_ = nullptr;
  HWND suspended_ = nullptr;
  std::unique_ptr<CaptureController> media_;
};

#endif
