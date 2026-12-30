#include "flutter_window.h"

#include <optional>

#include "capture_controller.h"
#include "flutter/generated_plugin_registrant.h"
#include "main_thread.h"
#include "mcp_host.h"
#include "protocol.h"
#include "screenshot_controller.h"
#include "windows_system.h"
#include "voice_controller.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool launched_at_login)
    : project_(project),
      launched_at_login_(launched_at_login),
      open_settings_message_(::RegisterWindowMessageW(protocol::kOpenSettingsMessage)) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  main_thread::Start();

  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  overlay_ = std::make_unique<OverlayWindow>(GetHandle());
  bridge_ = std::make_unique<PlatformBridge>(
      flutter_controller_->engine()->messenger(), *overlay_, GetHandle());
  document_ = std::make_unique<DocumentWindow>(*bridge_);
  settings_window_ = std::make_unique<AuxiliaryWindow>(
      *bridge_, AuxiliaryWindow::Options{protocol::kSettingsEntrypoint, L"设置",
                                         760, 640, protocol::kRefreshSettings});
  history_window_ = std::make_unique<AuxiliaryWindow>(
      *bridge_, AuxiliaryWindow::Options{protocol::kHistoryEntrypoint, L"历史记录",
                                         520, 640, {}});
  bridge_->SetWindowHandlers([this]() { settings_window_->Refresh(); },
                             [this](const flutter::EncodableMap& change) {
                               history_window_->Invoke(protocol::kHistoryChanged, flutter::EncodableValue(change));
                             },
                             [this](std::optional<std::string> page) {
                               if (page) {
                                 settings_window_->Open(protocol::kShowSettingsPage,
                                                        flutter::EncodableValue(*page));
                               } else {
                                 settings_window_->Open();
                               }
                             },
                             [this]() { ApplyTheme(); },
                             [this]() {
                               if (!launched_at_login_) {
                                 settings_window_->Open();
                               }
                             });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  system_settings_ = winrt::Windows::UI::ViewManagement::UISettings();
  transparency_changed_ = system_settings_.AdvancedEffectsEnabledChanged(
      winrt::auto_revoke, [window = GetHandle()](auto const&, auto const&) {
        ::PostMessageW(window, kTransparencyEffectsChangedMessage, 0, 0);
      });
  ApplyTheme();
  tray_ = std::make_unique<TrayIcon>(
      GetHandle(),
      TrayIcon::Actions{[this]() { settings_window_->Open(); },
                        [this]() { bridge_->TranslateClipboard(); },
                        [this]() { history_window_->Open(); },
                        [this]() { bridge_->Screenshots().Freeze(); },
                        [this](bool clipboard) { bridge_->Screenshots().OpenImage(clipboard); },
                        [this]() { bridge_->Screenshots().Media().Stop(); },
                        [this]() { if (auto* host = bridge_->Mcp()) host->Stop(); },
                        [this]() { bridge_->CheckForUpdates(); },
                        [this]() { ::PostMessageW(GetHandle(), WM_CLOSE, 0, 0); },
                        [this]() { document_->Choose(); },
                        [this](const std::string& action, const std::string& source) {
                          bridge_->Voice().Command(action, source);
                        },
                        [this]() { return bridge_->Voice().MeetingSource(); }});
  bridge_->Voice().Connect(*settings_window_, *history_window_, *tray_);
  if (auto* host = bridge_->Mcp()) {
    host->OnStatus([this](bool controlling, bool capturing) { tray_->McpStatus(controlling, capturing); });
  }
  bridge_->Screenshots().Media().OnStatus([this]() {
    const auto& media = bridge_->Screenshots().Media();
    tray_->CaptureStatus(media.Active(), media.Live(), media.Countdown());
  });
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::ApplyTheme() {
  windows_system::SetDarkFrame(GetHandle(), bridge_->PrefersDark());
  windows_system::SetAcrylic(GetHandle(), !windows_system::SystemPrefersOpaqueGlass());
  settings_window_->ApplyTheme();
  history_window_->ApplyTheme();
  document_->ApplyTheme();
  bridge_->Voice().ApplyTheme();
  bridge_->Screenshots().Refresh();
}

void FlutterWindow::OnDestroy() {
  transparency_changed_.revoke();
  system_settings_ = nullptr;
  if (bridge_ && bridge_->Mcp()) bridge_->Mcp()->OnStatus(nullptr);
  document_ = nullptr;
  tray_ = nullptr;
  settings_window_ = nullptr;
  history_window_ = nullptr;
  bridge_ = nullptr;
  overlay_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  main_thread::Stop();

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  switch (message) {
    case PlatformBridge::kCanInstallUpdate:
      return bridge_ && !bridge_->Screenshots().Media().Pending() && !bridge_->Voice().Pending();
    case WM_CLOSE:
      if (bridge_ && !bridge_->Screenshots().Media().ConfirmQuit()) return 0;
      if (bridge_ && !bridge_->Voice().ConfirmQuit()) return 0;
      break;
    case kTransparencyEffectsChangedMessage:
    case WM_DWMCOLORIZATIONCOLORCHANGED:
      if (bridge_) {
        bridge_->SystemAppearanceChanged();
      }
      return 0;
    case WM_SETTINGCHANGE:
    case WM_THEMECHANGED:
    case WM_DWMCOMPOSITIONCHANGED:
      if (bridge_) {
        ::PostMessageW(hwnd, kTransparencyEffectsChangedMessage, 0, 0);
      }
      break;
  }
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (tray_ && tray_->HandleMessage(message, wparam, lparam)) {
    return 0;
  }
  if (message == open_settings_message_ && settings_window_) {
    settings_window_->Open();
    return 0;
  }

  switch (message) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
