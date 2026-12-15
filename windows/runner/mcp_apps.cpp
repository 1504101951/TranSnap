#include "mcp_control.h"

#include <shlobj.h>
#include <winrt/base.h>

#include <algorithm>
#include <filesystem>
#include <map>
#include <memory>
#include <stdexcept>
#include <utility>

#include "text_encoding.h"
#include "windows_system.h"

namespace mcp {
namespace {

using namespace protocol::mcp;
using Path = std::filesystem::path;

Path Registered(HKEY hive, const Path& executable, DWORD view) {
  const auto key = LR"(Software\Microsoft\Windows\CurrentVersion\App Paths\)" + executable.wstring();
  std::wstring value(32768, L'\0');
  DWORD size = static_cast<DWORD>(value.size() * sizeof(wchar_t));
  if (::RegGetValueW(hive, key.c_str(), nullptr, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | view,
                     nullptr, value.data(), &size) != ERROR_SUCCESS) return {};
  value.resize(std::wcslen(value.c_str()));
  if (value.size() >= 2 && value.front() == L'"' && value.back() == L'"') value = value.substr(1, value.size() - 2);
  return Path(value);
}

Path LinkTarget(const Path& link) {
  uia::ComPtr<IShellLinkW> shortcut;
  uia::ComPtr<IPersistFile> file;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&shortcut))) ||
      FAILED(shortcut.As(&file)) || FAILED(file->Load(link.c_str(), STGM_READ))) return {};
  wchar_t arguments[2048]{};
  wchar_t target[MAX_PATH]{};
  if (FAILED(shortcut->GetArguments(arguments, static_cast<int>(std::size(arguments)))) || *arguments ||
      shortcut->GetPath(target, static_cast<int>(std::size(target)), nullptr, 0) != S_OK) return {};
  return Path(target);
}

Path Installed(const std::string& app, const Control& control) {
  const auto requested = FoldWindowsName(Utf16FromUtf8(app));
  Path name = Path(requested).filename();
  if (name.empty()) throw std::invalid_argument("Pass an application name or bundle_id from app list.");
  if (name.extension() != L".exe") name += L".exe";
  std::map<std::wstring, Path> matches;
  auto add = [&](const Path& path, bool label_match) {
    if (!path.is_absolute() || path.root_name().wstring().size() != 2 || FoldWindowsName(path.extension()) != L".exe") return;
    if (!label_match && requested != FoldWindowsName(path) && requested != FoldWindowsName(path.stem()) &&
        requested != FoldWindowsName(path.filename())) return;
    if (::GetDriveTypeW(path.root_path().c_str()) != DRIVE_FIXED) return;
    std::error_code error;
    const auto target = std::filesystem::canonical(path, error);
    if (error || control.desktop.policy.Blocked(target)) return;
    const auto type = ::SHGetFileInfoW(target.c_str(), 0, nullptr, 0, SHGFI_EXETYPE);
    if (LOWORD(type) != IMAGE_NT_SIGNATURE || !HIWORD(type)) return;
    matches.emplace(FoldWindowsName(target), target);
  };
  for (const auto hive : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
    for (DWORD view : {RRF_SUBKEY_WOW6464KEY, RRF_SUBKEY_WOW6432KEY}) add(Registered(hive, name, view), false);
  }
  for (auto folder : {&FOLDERID_Programs, &FOLDERID_CommonPrograms}) {
    PWSTR raw = nullptr;
    if (FAILED(::SHGetKnownFolderPath(*folder, KF_FLAG_DEFAULT, nullptr, &raw))) continue;
    std::unique_ptr<wchar_t, decltype(&::CoTaskMemFree)> storage(raw, ::CoTaskMemFree);
    std::error_code error;
    std::filesystem::recursive_directory_iterator item(raw, std::filesystem::directory_options::skip_permission_denied, error);
    for (; !error && item != std::filesystem::recursive_directory_iterator{}; item.increment(error)) {
      control.Check();
      const auto& path = item->path();
      if (FoldWindowsName(path.extension()) != L".lnk") continue;
      add(LinkTarget(path), FoldWindowsName(path.stem()) == requested);
    }
  }
  if (matches.empty()) {
    throw std::runtime_error("No matching desktop application in App Paths or the Start menu. Open it and use app list.");
  }
  if (matches.size() > 1) throw std::runtime_error("Ambiguous application. Specify the bundle_id from app list.");
  return matches.begin()->second;
}

void Launch(const Window& installed, bool background) {
  const auto& path = installed.file;
  const auto directory = Path(path).parent_path();
  const auto type = ::SHGetFileInfoW(path.c_str(), 0, nullptr, 0, SHGFI_EXETYPE);
  if (LOWORD(type) != IMAGE_NT_SIGNATURE || !HIWORD(type) || FoldWindowsName(std::filesystem::canonical(path)) != FoldWindowsName(path)) {
    throw std::runtime_error("The registered application has changed.");
  }
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESHOWWINDOW;
  startup.wShowWindow = background ? SW_SHOWNOACTIVATE : SW_SHOWNORMAL;
  PROCESS_INFORMATION process{};
  auto command = L"\"" + path + L"\"";
  winrt::check_bool(::CreateProcessW(path.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr,
                                    directory.c_str(), &startup, &process));
  winrt::handle app(process.hProcess);
  winrt::handle thread(process.hThread);
}

}

ActionResult Control::App(const Request& request) const {
  const auto requested = request.Text("app");
  auto windows = desktop.Find(requested);
  if (std::any_of(windows.begin(), windows.end(), [&](const Window& item) { return item.pid != windows.front().pid; })) {
    throw std::runtime_error("Several processes match this application.");
  }
  if (request.action == kQuit) {
    if (windows.empty()) throw std::runtime_error("The application is not running.");
    const auto& target = windows.front();
    if (!desktop.policy.CanQuit(target.file)) throw std::runtime_error("This application cannot be quit.");
    admit(target);
    winrt::handle process(::OpenProcess(SYNCHRONIZE, FALSE, target.pid));
    if (!process || !target.Current()) throw std::runtime_error(kChanged);
    preview(target, L"退出应用 · 后台请求", {});
    for (const auto& window : windows) {
      Check();
      if (::GetWindow(window.handle, GW_OWNER) || !window.Current()) continue;
      if (desktop.ById(window.Id()).pid != target.pid || !::PostMessageW(window.handle, WM_CLOSE, 0, 0)) {
        throw std::runtime_error("The application refused the quit request.");
      }
    }
    const auto deadline = ::GetTickCount64() + 5000;
    while (::WaitForSingleObject(process.get(), 50) != WAIT_OBJECT_0) {
      Check();
      if (::GetTickCount64() >= deadline) {
        throw std::runtime_error("The application did not quit within 5 seconds. Check for an unsaved-changes dialog.");
      }
    }
    return {"Quit " + target.Name() + " via process delivery.", 0, {}};
  }
  const auto background = request.Flag("background", true);
  const auto target = windows.empty() ? Window{nullptr, 0, Installed(requested, *this).wstring(), {}} : windows.front();
  admit(target);
  Check();
  const auto previous = ::GetForegroundWindow();
  if (windows.empty()) {
    Launch(target, background);
    const auto deadline = ::GetTickCount64() + 5000;
    do {
      Wait(100);
      windows = desktop.Find(Utf8FromUtf16(target.file.c_str()));
    } while (windows.empty() && ::GetTickCount64() < deadline);
    if (windows.empty()) throw std::runtime_error("Started the application but no matching window appeared. List windows.");
  }
  const auto& opened = windows.front();
  if (!opened.Current()) throw std::runtime_error(kChanged);
  if (background) {
    if (previous && ::GetForegroundWindow() == opened.handle && previous != opened.handle) ::SetForegroundWindow(previous);
  } else {
    if (::IsIconic(opened.handle)) ::ShowWindowAsync(opened.handle, SW_RESTORE);
    if (::GetForegroundWindow() != opened.handle && !::SetForegroundWindow(opened.handle)) {
      throw std::runtime_error("The application is running but Windows denied activation.");
    }
  }
  Check();
  preview(opened, background ? L"打开应用 · 后台启动" : L"打开应用 · 激活", {});
  return {"Opened " + opened.Name() + (background ? " in background." : " with activation."), 0, {}};
}

}
