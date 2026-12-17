#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <windows.h>

#include <functional>
#include <string>

class TrayIcon {
 public:
  struct Actions {
    std::function<void()> open_settings;
    std::function<void()> open_history;
    std::function<bool()> automatic;
    std::function<void()> toggle_automatic;
    std::function<void(HMONITOR)> screenshot;
    std::function<void(bool)> open_image;
    std::function<void()> stop_capture;
    std::function<void()> stop_control;
    std::function<void()> check_for_updates;
    std::function<void()> quit;
    std::function<void()> document;
    std::function<void(const std::string&, const std::string&)> speech;
    std::function<std::string()> meeting_source;
  };

  static constexpr UINT kCallbackMessage = WM_APP + 1;

  TrayIcon(HWND window, Actions actions);
  ~TrayIcon();

  void SpeechStatus(bool caption, bool recording, bool paused, int seconds);
  void McpStatus(bool controlling, bool capturing);
  void CaptureStatus(bool active, bool live, int countdown);
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  enum Command : UINT {
    kOpenSettings = 1, kOpenHistory, kToggleAutomatic, kQuit, kRegion, kOpenImage,
    kOpenClipboard, kStopCapture, kStopControl, kCheckForUpdates, kDocument, kCaption,
    kMeeting, kPause, kDiscard, kSource, kBoth, kMic, kSystem, kMonitor = 100
  };

  void Add(bool modify = false);
  struct Item;

  void ShowMenu();
  void MeasureItem(MEASUREITEMSTRUCT& measured) const;
  void DrawItem(const DRAWITEMSTRUCT& drawn) const;

  HWND window_;
  Actions actions_;
  UINT taskbar_created_;
  bool controlling_ = false;
  bool mcp_capture_ = false;
  bool active_ = false;
  bool live_ = false;
  int countdown_ = 0;
  bool caption_ = false;
  bool recording_ = false;
  bool paused_ = false;
  int elapsed_ = 0;
};

#endif
