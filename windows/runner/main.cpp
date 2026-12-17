#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <commctrl.h>
#include <roapi.h>
#include <winrt/base.h>

#include <algorithm>
#include <stdexcept>

#include "credentials.h"
#include "flutter_window.h"
#include "protocol.h"
#include "text_encoding.h"
#include "uninstall_data.h"
#include "utils.h"
#include "windows_system.h"

namespace {

struct Apartment {
  ~Apartment() { ::RoUninitialize(); }
};

int UninstallOptions() {
  TASKDIALOGCONFIG dialog{};
  dialog.cbSize = sizeof(dialog);
  dialog.pszWindowTitle = L"卸载 TranSnap";
  dialog.pszMainInstruction = L"卸载后保留设置和历史";
  dialog.pszContent = L"勾选下方选项将删除当前用户的设置、服务凭据、翻译历史、截图历史、录音、已下载模型、下载字体及操控日志。已导出的文件会保留。";
  dialog.pszVerificationText = L"同时删除我的设置与历史";
  const TASKDIALOG_BUTTON proceed{IDOK, L"继续卸载"};
  dialog.cButtons = 1;
  dialog.pButtons = &proceed;
  dialog.nDefaultButton = IDOK;
  dialog.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION;
  int button = 0;
  BOOL remove = FALSE;
  if (FAILED(::TaskDialogIndirect(&dialog, &button, nullptr, &remove))) return EXIT_FAILURE;
  if (button != IDOK || !remove) return EXIT_SUCCESS;
  try {
    uninstall::RemoveData(windows_system::DataDirectory());
    std::string error;
    if (!credentials::RemoveApplicationEntries(error)) throw std::runtime_error(error);
    return EXIT_SUCCESS;
  } catch (const std::exception& error) {
    ::MessageBoxW(nullptr, Utf16FromUtf8(error.what()).c_str(), L"TranSnap 数据未能完全删除", MB_OK | MB_ICONWARNING);
    return EXIT_FAILURE;
  }
}

}

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE, _In_ wchar_t*, _In_ int) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  bool launched_at_login =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                protocol::kLaunchedAtLoginArgument) != command_line_arguments.end();

  const bool uninstall = command_line_arguments.size() == 1 &&
                         command_line_arguments.front() == protocol::kUninstallOptionsArgument;
  winrt::handle instance(::CreateMutexW(nullptr, FALSE, protocol::kInstanceMutex));
  if (!instance) return EXIT_FAILURE;
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (uninstall) return EXIT_FAILURE;
    if (!launched_at_login) {
      ::AllowSetForegroundWindow(ASFW_ANY);
      ::PostMessageW(HWND_BROADCAST, ::RegisterWindowMessageW(protocol::kOpenSettingsMessage), 0, 0);
    }
    return EXIT_SUCCESS;
  }

  if (FAILED(::RoInitialize(RO_INIT_SINGLETHREADED))) return EXIT_FAILURE;
  Apartment apartment;
  if (uninstall) return UninstallOptions();

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, launched_at_login);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"TranSnap", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  return EXIT_SUCCESS;
}
