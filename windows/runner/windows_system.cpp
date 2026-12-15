#include "windows_system.h"

#include <flutter_windows.h>
#include <windows.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <shlobj.h>
#include <uxtheme.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.System.UserProfile.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include <cctype>
#include <cmath>
#include <cwchar>
#include <optional>
#include <iterator>
#include <vector>

#include "key_names.h"
#include "protocol.h"
#include "text_encoding.h"

namespace windows_system {

bool SupportsAcrylic() {
  static const bool supported = [] {
    using RtlGetVersion = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
    auto get_version = reinterpret_cast<RtlGetVersion>(
        ::GetProcAddress(::GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion"));
    RTL_OSVERSIONINFOW version = {};
    version.dwOSVersionInfoSize = sizeof(version);
    return get_version && get_version(&version) == 0 &&
           version.dwBuildNumber >= protocol::kAcrylicMinimumBuild;
  }();
  return supported;
}

std::filesystem::path DataDirectory() {
  PWSTR roaming = nullptr;
  std::filesystem::path directory;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_RoamingAppData, KF_FLAG_CREATE,
                                       nullptr, &roaming))) {
    directory = std::filesystem::path(roaming) / protocol::kDataDirectoryName;
  }
  ::CoTaskMemFree(roaming);
  return directory;
}

std::string SystemLanguage() {
  return winrt::to_string(
      winrt::Windows::System::UserProfile::GlobalizationPreferences::Languages().GetAt(0));
}

bool LaunchAtLogin() {
  return ::RegGetValueW(HKEY_CURRENT_USER, protocol::kRunKey, protocol::kRunValue,
                        RRF_RT_REG_SZ, nullptr, nullptr, nullptr) == ERROR_SUCCESS;
}

bool SetLaunchAtLogin(bool enabled, std::string& error) {
  LSTATUS status;
  if (enabled) {
    wchar_t path[MAX_PATH] = {};
    DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
    if (length == 0 || length == MAX_PATH) {
      error = "无法取得程序路径，未能设置登录时启动。";
      return false;
    }
    std::wstring command = L"\"" + std::wstring(path, length) + L"\" " +
                           Utf16FromUtf8(protocol::kLaunchedAtLoginArgument);
    status = ::RegSetKeyValueW(
        HKEY_CURRENT_USER, protocol::kRunKey, protocol::kRunValue, REG_SZ,
        command.c_str(),
        static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  } else {
    status = ::RegDeleteKeyValueW(HKEY_CURRENT_USER, protocol::kRunKey,
                                  protocol::kRunValue);
    if (status == ERROR_FILE_NOT_FOUND) {
      status = ERROR_SUCCESS;
    }
  }
  if (status != ERROR_SUCCESS) {
    error = "无法修改登录时启动设置（错误 " + std::to_string(status) + "）。";
    return false;
  }
  return true;
}

int64_t SystemAccent() {
  DWORD abgr = 0;
  DWORD size = sizeof(abgr);
  if (::RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\DWM",
                     L"AccentColor", RRF_RT_REG_DWORD, nullptr, &abgr,
                     &size) != ERROR_SUCCESS) {
    return 0xFF0078D4;
  }
  int64_t red = abgr & 0xFF;
  int64_t green = (abgr >> 8) & 0xFF;
  int64_t blue = (abgr >> 16) & 0xFF;
  return 0xFF000000 | (red << 16) | (green << 8) | blue;
}

bool SystemPrefersDark() {
  DWORD light = 1;
  DWORD size = sizeof(light);
  ::RegGetValueW(HKEY_CURRENT_USER,
                 L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  return light == 0;
}

bool SystemPrefersOpaqueGlass() {
  HIGHCONTRASTW contrast{};
  contrast.cbSize = sizeof(contrast);
  return (::SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) &&
          (contrast.dwFlags & HCF_HIGHCONTRASTON) != 0) ||
         !winrt::Windows::UI::ViewManagement::UISettings().AdvancedEffectsEnabled();
}

void SetDarkFrame(HWND__* window, bool dark) {
  BOOL enabled = dark;
  ::DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &enabled,
                          sizeof(enabled));
}

void SetAcrylic(HWND__* window, bool enabled) {
  if (!SupportsAcrylic()) {
    return;
  }
  DWM_SYSTEMBACKDROP_TYPE backdrop = enabled ? DWMSBT_TRANSIENTWINDOW : DWMSBT_NONE;
  if (FAILED(::DwmSetWindowAttribute(window, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop,
                                     sizeof(backdrop)))) {
    return;
  }
  const int inset = enabled ? -1 : 0;
  MARGINS margins{inset, inset, inset, inset};
  if (FAILED(::DwmExtendFrameIntoClientArea(window, &margins)) && enabled) {
    backdrop = DWMSBT_NONE;
    ::DwmSetWindowAttribute(window, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(backdrop));
  }
}

bool HasAcrylic(HWND__* window) {
  DWM_SYSTEMBACKDROP_TYPE backdrop = DWMSBT_NONE;
  return SupportsAcrylic() &&
         SUCCEEDED(::DwmGetWindowAttribute(window, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop,
                                          sizeof(backdrop))) &&
         backdrop == DWMSBT_TRANSIENTWINDOW;
}

std::pair<double, double> LogicalPoint(long x, long y) {
  HMONITOR monitor = ::MonitorFromPoint(POINT{x, y}, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  ::GetMonitorInfoW(monitor, &info);
  double scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
  return {info.rcMonitor.left + (x - info.rcMonitor.left) / scale,
          info.rcMonitor.top + (y - info.rcMonitor.top) / scale};
}

ScreenPoint PhysicalPoint(double x, double y) {
  struct Search {
    double x;
    double y;
    std::optional<ScreenPoint> found;
  } search{x, y, std::nullopt};
  ::EnumDisplayMonitors(
      nullptr, nullptr,
      [](HMONITOR monitor, HDC, LPRECT bounds, LPARAM data) -> BOOL {
        auto* search = reinterpret_cast<Search*>(data);
        double scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
        double right = bounds->left + (bounds->right - bounds->left) / scale;
        double bottom = bounds->top + (bounds->bottom - bounds->top) / scale;
        if (search->x < bounds->left || search->x >= right || search->y < bounds->top ||
            search->y >= bottom) {
          return TRUE;
        }
        search->found = ScreenPoint{
            std::lround(bounds->left + (search->x - bounds->left) * scale),
            std::lround(bounds->top + (search->y - bounds->top) * scale), scale};
        return FALSE;
      },
      reinterpret_cast<LPARAM>(&search));
  if (search.found) {
    return *search.found;
  }
  POINT point{std::lround(x), std::lround(y)};
  HMONITOR monitor = ::MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST);
  return {point.x, point.y,
          FlutterDesktopGetDpiForMonitor(monitor) / 96.0};
}

std::wstring ProcessImagePath(unsigned long process) {
  HANDLE handle = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
  if (!handle) {
    return L"";
  }
  wchar_t path[MAX_PATH * 4] = {};
  DWORD size = static_cast<DWORD>(std::size(path));
  BOOL queried = ::QueryFullProcessImageNameW(handle, 0, path, &size);
  ::CloseHandle(handle);
  return queried ? std::wstring(path, size) : L"";
}

std::string ApplicationDisplayName(const std::wstring& executable) {
  DWORD size = executable.empty() ? 0 : ::GetFileVersionInfoSizeW(executable.c_str(), nullptr);
  std::vector<BYTE> data(size);
  struct Translation {
    WORD language;
    WORD code_page;
  };
  Translation* translations = nullptr;
  UINT translations_size = 0;
  if (size && ::GetFileVersionInfoW(executable.c_str(), 0, size, data.data()) &&
      ::VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation",
                       reinterpret_cast<void**>(&translations), &translations_size) &&
      translations_size >= sizeof(Translation)) {
    wchar_t key[64] = {};
    swprintf_s(key, L"\\StringFileInfo\\%04x%04x\\FileDescription", translations->language,
               translations->code_page);
    wchar_t* description = nullptr;
    UINT length = 0;
    if (::VerQueryValueW(data.data(), key, reinterpret_cast<void**>(&description), &length) &&
        length > 1) {
      return Utf8FromUtf16(description);
    }
  }
  return Utf8FromUtf16(std::filesystem::path(executable).stem().wstring().c_str());
}

bool OpenLink(const std::string& url) {
  auto opened = ::ShellExecuteW(nullptr, L"open", Utf16FromUtf8(url).c_str(), nullptr, nullptr,
                                SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(opened) > 32;
}

std::string KeyLabel(unsigned scan_code) {
  static const std::pair<const char*, const char*> kSpecial[] = {
      {"Enter", "Enter"},         {"NumpadEnter", "Enter"},   {"Tab", "Tab"},
      {"Space", "Space"},         {"Backspace", "Backspace"}, {"Delete", "Delete"},
      {"Insert", "Insert"},       {"Home", "Home"},           {"End", "End"},
      {"PageUp", "Page Up"},      {"PageDown", "Page Down"},  {"ArrowLeft", "←"},
      {"ArrowRight", "→"},        {"ArrowUp", "↑"},           {"ArrowDown", "↓"},
      {"ContextMenu", "Menu"},
  };
  std::string name = key_names::Name(scan_code).value_or("");
  for (const auto& [key, label] : kSpecial) {
    if (name == key) {
      return label;
    }
  }
  if (name.size() > 1 && name[0] == 'F' && std::isdigit(static_cast<unsigned char>(name[1]))) {
    return name;
  }
  unsigned extended = (scan_code & key_names::kExtended) != 0 ? 0xE000 : 0;
  UINT virtual_key = ::MapVirtualKeyW((scan_code & 0xFF) | extended, MAPVK_VSC_TO_VK_EX);
  wchar_t character = static_cast<wchar_t>(::MapVirtualKeyW(virtual_key, MAPVK_VK_TO_CHAR) & 0x7FFF);
  if (!character) {
    return name;
  }
  wchar_t text[2] = {character, L'\0'};
  ::CharUpperW(text);
  return Utf8FromUtf16(text);
}

}
