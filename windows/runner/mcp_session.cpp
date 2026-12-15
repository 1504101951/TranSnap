#include "mcp_session.h"

#include <algorithm>
#include <cctype>
#include <charconv>
#include <stdexcept>
#include <utility>

#include "text_encoding.h"

namespace mcp {
namespace {

using namespace protocol::mcp;

std::wstring Executable(const std::wstring& path) {
  const auto pos = path.find_last_of(L"\\/");
  return FoldWindowsName(pos == std::wstring::npos ? path : path.substr(pos + 1));
}

}

void MaskProtectedAreas(PixelImage& image, const ProtectedAreas& before, const ProtectedAreas& after) {
  if (before != after) {
    throw std::runtime_error("Protected windows changed during capture. Retry when the desktop is still.");
  }
  for (const auto& entry : before) {
    const auto& [left, top, right, bottom] = entry.second;
    for (long y = top; y < bottom; ++y) {
      auto* pixel = image.bgra.data() + (y * image.width + left) * 4;
      for (long x = left; x < right; ++x) {
        pixel[0] = 0;
        pixel[1] = 0;
        pixel[2] = 0;
        pixel[3] = 255;
        pixel += 4;
      }
    }
  }
}

bool Policy::Blocked(const std::wstring& file) const {
  static const std::set<std::wstring> sensitive = {
      L"transnap.exe", L"transnap-mcp.exe", L"systemsettings.exe", L"control.exe", L"credentialuibroker.exe",
      L"credwiz.exe", L"consent.exe", L"logonui.exe", L"lsass.exe", L"winlogon.exe", L"securityhealthsystray.exe",
      L"sechealthui.exe", L"1password.exe", L"bitwarden.exe", L"keepass.exe", L"keepassxc.exe", L"passwords.exe"};
  return file.empty() || sensitive.count(Executable(file)) || excluded.count(FoldWindowsName(file));
}

bool Policy::CanQuit(const std::wstring& file) const {
  static const std::set<std::wstring> core = {
      L"explorer.exe", L"dwm.exe", L"wininit.exe", L"csrss.exe", L"taskhostw.exe", L"services.exe",
      L"sihost.exe", L"shellexperiencehost.exe", L"startmenuexperiencehost.exe", L"applicationframehost.exe"};
  return !Blocked(file) && !core.count(Executable(file));
}

Reference ParseReference(const std::string& ref) {
  const auto invalid = std::invalid_argument("Invalid ref. Use @s<snapshot>:e<element> from snapshot.");
  const auto separator = ref.find(":e");
  if (ref.compare(0, 2, "@s") || separator == std::string::npos || separator <= 2) throw invalid;
  Reference parsed{};
  const auto* start = ref.data();
  const auto* end = start + ref.size();
  const auto snapshot = std::from_chars(start + 2, start + separator, parsed.snapshot);
  const auto ordinal = std::from_chars(start + separator + 2, end, parsed.ordinal);
  if (snapshot.ec != std::errc{} || snapshot.ptr != start + separator || ordinal.ec != std::errc{} ||
      ordinal.ptr != end || !parsed.snapshot || !parsed.ordinal) throw invalid;
  return parsed;
}

Route MouseRoute(bool web, bool can_deliver, bool cross_application) {
  return web || !can_deliver || cross_application ? Route::kForeground : Route::kProcess;
}

Route KeyRoute(const Chord& keys, bool menu) {
  if (!keys.control) return Route::kProcess;
  return menu ? Route::kMenu : Route::kForeground;
}

Chord ParseKeys(const std::string& keys) {
  Chord chord;
  const auto invalid = std::invalid_argument("Invalid keys. Use ctrl+s, return, shift+tab or f5.");
  size_t offset = 0;
  while (true) {
    const auto end = keys.find('+', offset);
    auto part = keys.substr(offset, end - offset);
    const auto left = part.find_first_not_of(" \t");
    if (left == std::string::npos) throw invalid;
    part = part.substr(left, part.find_last_not_of(" \t") - left + 1);
    std::transform(part.begin(), part.end(), part.begin(), [](unsigned char c) {
      return static_cast<char>(std::tolower(c));
    });
    if (part == "control" || part == "cmd" || part == "command") part = "ctrl";
    if (part == "option" || part == "opt") part = "alt";
    if (part == "escape") part = "esc";
    if (part == "delete") part = "del";
    if (end == std::string::npos) {
      chord.key = std::move(part);
      break;
    }
    if (part == "ctrl" && !chord.control) chord.control = true;
    else if (part == "alt" && !chord.alt) chord.alt = true;
    else if (part == "shift" && !chord.shift) chord.shift = true;
    else throw invalid;
    offset = end + 1;
  }
  if (chord.key.compare(0, 2, "f0") == 0) throw invalid;
  if ((chord.control && (chord.key == "q" || chord.key == "esc" || (chord.alt && chord.key == "del"))) ||
      (chord.alt && (chord.key == "f4" || chord.key == "esc" || chord.key == "tab"))) {
    throw std::invalid_argument("Quit, system switching, log-out and force-quit shortcuts are blocked.");
  }
  return chord;
}

void Session::Clear() {
  approved_.clear();
  active_ = false;
  ++serial_;
}

void Session::Expire(uint64_t now) {
  if (active_ && (now >= started_ + 1800000 || now >= last_ + 300000)) Clear();
}

void Session::Stop() {
  std::lock_guard lock(mutex_);
  Clear();
}

bool Session::Configure(Policy policy) {
  std::lock_guard lock(mutex_);
  if (policy.mode != kModeFull && policy.mode != kModeAsk) policy.mode = kModeOff;
  if (policy_.mode == policy.mode && policy_.excluded == policy.excluded) return false;
  policy_ = std::move(policy);
  Clear();
  return true;
}

Session::Access Session::Read(uint64_t now) {
  std::lock_guard lock(mutex_);
  Expire(now);
  return {policy_, serial_};
}

bool Session::NeedsApproval(uint64_t serial, const std::wstring& file, uint64_t now) {
  std::lock_guard lock(mutex_);
  Expire(now);
  if (serial != serial_) throw std::runtime_error(kExpired);
  if (policy_.mode == kModeOff) throw std::runtime_error(kDisabled);
  if (policy_.Blocked(file)) throw std::runtime_error(kBlocked);
  if (!active_) {
    started_ = now;
    active_ = true;
  }
  last_ = now;
  return policy_.mode == kModeAsk && !approved_.count(FoldWindowsName(file));
}

void Session::Approve(uint64_t serial, const std::wstring& file, uint64_t now) {
  std::lock_guard lock(mutex_);
  Expire(now);
  if (!active_ || serial != serial_ || policy_.mode != kModeAsk) throw std::runtime_error(kExpired);
  if (policy_.Blocked(file)) throw std::runtime_error(kBlocked);
  approved_.insert(FoldWindowsName(file));
  last_ = now;
}

bool Session::Current(uint64_t serial, uint64_t now) {
  std::lock_guard lock(mutex_);
  Expire(now);
  return serial == serial_;
}

bool Session::Active(uint64_t now) {
  std::lock_guard lock(mutex_);
  Expire(now);
  return active_;
}

}
