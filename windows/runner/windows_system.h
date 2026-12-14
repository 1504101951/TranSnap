#ifndef RUNNER_WINDOWS_SYSTEM_H_
#define RUNNER_WINDOWS_SYSTEM_H_

#include <cstdint>
#include <filesystem>
#include <string>
#include <utility>

struct HWND__;

namespace windows_system {

std::filesystem::path DataDirectory();

std::string SystemLanguage();

bool LaunchAtLogin();

bool SetLaunchAtLogin(bool enabled, std::string& error);

int64_t SystemAccent();

bool SystemPrefersDark();

bool SupportsAcrylic();

bool SystemPrefersOpaqueGlass();

void SetDarkFrame(HWND__* window, bool dark);

void SetAcrylic(HWND__* window, bool enabled);

bool HasAcrylic(HWND__* window);

std::pair<double, double> LogicalPoint(long x, long y);

struct ScreenPoint {
  long x;
  long y;
  double scale;
};

ScreenPoint PhysicalPoint(double x, double y);

std::wstring ProcessImagePath(unsigned long process);

std::string ApplicationDisplayName(const std::wstring& executable);

bool OpenLink(const std::string& url);

std::string KeyLabel(unsigned scan_code);

}

#endif
