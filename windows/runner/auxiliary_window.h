#ifndef RUNNER_AUXILIARY_WINDOW_H_
#define RUNNER_AUXILIARY_WINDOW_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "platform_bridge.h"
#include "protocol.h"
#include "win32_window.h"

class AuxiliaryWindow : public Win32Window {
 public:
  struct Options {
    std::string entrypoint;
    std::wstring title;
    unsigned int width;
    unsigned int height;
    std::string refresh_method;
    std::string channel = protocol::kSettingsChannel;
    std::function<bool(const PlatformBridge::Call&, PlatformBridge::Result&)> handle = {};
    std::function<void(HWND)> present = {};
    std::function<void()> close = {};
    int minimum_width = 0;
    int minimum_height = 0;
  };

  AuxiliaryWindow(PlatformBridge& bridge, Options options);
  ~AuxiliaryWindow() override;

  bool Open(const char* on_ready = nullptr, flutter::EncodableValue arguments = {});

  void Invoke(const char* method, flutter::EncodableValue arguments,
              PlatformBridge::Result result = nullptr);

  HWND View() const;

  flutter::FlutterEngine* Engine() const;

  void Refresh();

  void ApplyTheme();

  void SetMinimumSize(int width, int height);

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  static constexpr UINT_PTR kStartupTimer = 1;
  static constexpr UINT kStartupTimeoutMilliseconds = 5000;

  void Present();
  void HandleWindowRequest(const PlatformBridge::Call& call,
                           PlatformBridge::Result result);

  PlatformBridge& bridge_;
  Options options_;
  std::shared_ptr<char> alive_;
  bool ready_ = false;
  const char* on_ready_ = nullptr;
  flutter::EncodableValue on_ready_arguments_;
  int appearance_token_ = 0;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> startup_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
};

#endif
