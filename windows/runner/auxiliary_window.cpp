#include "auxiliary_window.h"

#include <flutter/standard_method_codec.h>
#include <flutter/method_result_functions.h>

#include <algorithm>
#include <optional>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "message_window.h"
#include "protocol.h"
#include "text_encoding.h"
#include "windows_system.h"

namespace {

RECT SettingsFrame(HWND window, const AuxiliaryWindow::Options& options) {
  const UINT dpi = ::GetDpiForWindow(window);
  RECT frame{0, 0, ::MulDiv(static_cast<int>(options.width), static_cast<int>(dpi), 96),
             ::MulDiv(static_cast<int>(options.height), static_cast<int>(dpi), 96)};
  ::AdjustWindowRectExForDpi(&frame, WS_OVERLAPPEDWINDOW, FALSE, 0, dpi);
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  ::GetMonitorInfoW(::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor);
  const RECT& work = monitor.rcWork;
  const LONG width = std::min(frame.right - frame.left, work.right - work.left);
  const LONG height = std::min(frame.bottom - frame.top, work.bottom - work.top);
  const LONG left = (work.left + work.right - width) / 2;
  const LONG top = (work.top + work.bottom - height) / 2;
  return {left, top, left + width, top + height};
}

}

AuxiliaryWindow::AuxiliaryWindow(PlatformBridge& bridge, Options options)
    : bridge_(bridge), options_(std::move(options)) {}

AuxiliaryWindow::~AuxiliaryWindow() {
  Destroy();
}

bool AuxiliaryWindow::Open(const char* on_ready, flutter::EncodableValue arguments) {
  if (on_ready) {
    on_ready_ = on_ready;
    on_ready_arguments_ = std::move(arguments);
  }
  if (GetHandle()) {
    if (ready_) {
      Refresh();
      Present();
    }
    return true;
  }
  RECT work = {};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  double scale = ::GetDpiForSystem() / 96.0;
  int left = static_cast<int>((work.left + work.right) / 2 / scale - options_.width / 2.0);
  int top = static_cast<int>((work.top + work.bottom) / 2 / scale - options_.height / 2.0);
  return Create(options_.title,
         Point(static_cast<unsigned int>(left > 0 ? left : 0),
               static_cast<unsigned int>(top > 0 ? top : 0)),
         Size(options_.width, options_.height));
}

bool AuxiliaryWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  if (options_.entrypoint == protocol::kSettingsEntrypoint) {
    const auto bounds = SettingsFrame(GetHandle(), options_);
    ::SetWindowPos(GetHandle(), nullptr, bounds.left, bounds.top, bounds.right - bounds.left,
                   bounds.bottom - bounds.top, SWP_NOACTIVATE | SWP_NOZORDER);
  }
  ready_ = false;
  alive_ = std::make_shared<char>();
  flutter::DartProject project(L"data");
  project.set_dart_entrypoint(options_.entrypoint);
  RECT frame = GetClientArea();
  controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project);
  if (!controller_->engine() || !controller_->view()) {
    return false;
  }
  RegisterPlugins(controller_->engine());
  flutter::BinaryMessenger* messenger = controller_->engine()->messenger();
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  startup_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, protocol::kWindowStartupChannel, &codec);
  startup_->SetMethodCallHandler(
      [this](const PlatformBridge::Call& call, PlatformBridge::Result result) {
        if (call.method_name() != protocol::kWindowReady) {
          result->NotImplemented();
          return;
        }
        result->Success();
        if (ready_) {
          return;
        }
        ready_ = true;
        ::KillTimer(GetHandle(), kStartupTimer);
        Present();
      });
  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, options_.channel, &codec);
  window_channel_->SetMethodCallHandler(
      [this](const PlatformBridge::Call& call, PlatformBridge::Result result) {
        using Value = flutter::EncodableValue;
        std::weak_ptr<char> alive = alive_;
        std::shared_ptr<flutter::MethodResult<Value>> reply(std::move(result));
        HandleWindowRequest(call, std::make_unique<flutter::MethodResultFunctions<Value>>(
            [alive, reply](const Value* value) {
              if (!alive.expired()) reply->Success(value ? *value : Value());
            },
            [alive, reply](const std::string& code, const std::string& message, const Value* details) {
              if (!alive.expired()) reply->Error(code, message, details ? *details : Value());
            },
            [alive, reply]() {
              if (!alive.expired()) reply->NotImplemented();
            }));
      });
  SetChildContent(controller_->view()->GetNativeWindow());
  ApplyTheme();
  appearance_token_ = bridge_.AddAppearanceEngine(messenger, GetHandle());
  ::SetTimer(GetHandle(), kStartupTimer, kStartupTimeoutMilliseconds, nullptr);
  return true;
}

void AuxiliaryWindow::OnDestroy() {
  on_ready_ = nullptr;
  alive_.reset();
  bridge_.CancelRecording(this);
  if (appearance_token_ != 0) {
    bridge_.RemoveAppearanceEngine(appearance_token_);
    appearance_token_ = 0;
  }
  if (startup_) {
    startup_->SetMethodCallHandler(nullptr);
  }
  if (window_channel_) {
    window_channel_->SetMethodCallHandler(nullptr);
  }
  startup_ = nullptr;
  window_channel_ = nullptr;
  controller_ = nullptr;
  ready_ = false;
  Win32Window::OnDestroy();
}

void AuxiliaryWindow::Invoke(const char* method, flutter::EncodableValue arguments,
                             PlatformBridge::Result result) {
  if (window_channel_ && ready_) {
    window_channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(std::move(arguments)),
                                  std::move(result));
  } else if (result) {
    result->Error(protocol::kStaleCaptureError, "采集窗口已关闭。");
  }
}

HWND AuxiliaryWindow::View() const {
  return controller_ ? controller_->view()->GetNativeWindow() : nullptr;
}

flutter::FlutterEngine* AuxiliaryWindow::Engine() const {
  return controller_ ? controller_->engine() : nullptr;
}

void AuxiliaryWindow::Refresh() {
  if (window_channel_ && ready_ && !options_.refresh_method.empty()) {
    window_channel_->InvokeMethod(options_.refresh_method, nullptr);
  }
}

void AuxiliaryWindow::ApplyTheme() {
  if (GetHandle()) {
    windows_system::SetDarkFrame(GetHandle(), bridge_.PrefersDark());
    windows_system::SetAcrylic(GetHandle(), !windows_system::SystemPrefersOpaqueGlass());
  }
}

void AuxiliaryWindow::SetMinimumSize(int width, int height) {
  options_.minimum_width = width;
  options_.minimum_height = height;
}

void AuxiliaryWindow::Present() {
  if (const auto* method = std::exchange(on_ready_, nullptr)) {
    Invoke(method, std::exchange(on_ready_arguments_, {}));
  }
  HWND window = GetHandle();
  if (options_.present) {
    options_.present(window);
    return;
  }
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOWNORMAL);
  ::SetForegroundWindow(window);
}

void AuxiliaryWindow::HandleWindowRequest(const PlatformBridge::Call& call,
                                          PlatformBridge::Result result) {
  if (options_.handle && options_.handle(call, result)) return;
  const auto* arguments = call.arguments()
                              ? std::get_if<flutter::EncodableMap>(call.arguments())
                              : nullptr;
  if (call.method_name() == protocol::kSetWindowTitle) {
    const std::string* text = nullptr;
    if (arguments) {
      auto title = arguments->find(flutter::EncodableValue("title"));
      if (title != arguments->end()) {
        text = std::get_if<std::string>(&title->second);
      }
    }
    if (!text) {
      result->Error(protocol::kBadArgsError, "缺少窗口标题");
      return;
    }
    ::SetWindowTextW(GetHandle(), Utf16FromUtf8(*text).c_str());
    result->Success();
    return;
  }
  if (call.method_name() == protocol::kStartWindowDrag) {
    ::ReleaseCapture();
    ::SendMessageW(GetHandle(), WM_NCLBUTTONDOWN, HTCAPTION, 0);
    result->Success();
    return;
  }
  if (call.method_name() == protocol::kRecordShortcut) {
    bridge_.RecordShortcut(this, std::move(result));
    return;
  }
  bridge_.RouteWindowRequest(call, std::move(result));
}

LRESULT AuxiliaryWindow::MessageHandler(HWND hwnd, UINT const message,
                                        WPARAM const wparam,
                                        LPARAM const lparam) noexcept {
  if (controller_) {
    std::optional<LRESULT> result =
        controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) {
      return *result;
    }
  }
  if (message == WM_MOUSEACTIVATE && (::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_NOACTIVATE)) {
    return MA_NOACTIVATE;
  }
  if (message == WM_CLOSE && options_.close) {
    options_.close();
    return 0;
  }
  if (message == WM_GETMINMAXINFO && options_.entrypoint == protocol::kSettingsEntrypoint) {
    const auto bounds = SettingsFrame(hwnd, options_);
    auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
    limits->ptMinTrackSize = {bounds.right - bounds.left, bounds.bottom - bounds.top};
    return 0;
  }
  if (message == WM_GETMINMAXINFO && options_.minimum_width > 0 &&
      (::GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_THICKFRAME)) {
    auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
    const int dpi = static_cast<int>(::GetDpiForWindow(hwnd));
    limits->ptMinTrackSize = {::MulDiv(options_.minimum_width, dpi, 96),
                              ::MulDiv(options_.minimum_height, dpi, 96)};
    return 0;
  }
  if (message == WM_TIMER && wparam == kStartupTimer) {
    ::KillTimer(hwnd, kStartupTimer);
    if (!ready_) {
      ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
      message_window::Show(L"TranSnap", options_.title + L"窗口启动超时，请重试。",
                           protocol::kAcknowledgeButton, bridge_.PrefersDark());
    }
    return 0;
  }
  if (message == WM_DWMCOLORIZATIONCOLORCHANGED) {
    return 0;
  }
  if (message == WM_FONTCHANGE && controller_) {
    controller_->engine()->ReloadSystemFonts();
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
