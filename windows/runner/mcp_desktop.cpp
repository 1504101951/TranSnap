#include "mcp_desktop.h"

#include <dwmapi.h>
#include <wincrypt.h>
#include <winrt/base.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <map>
#include <stdexcept>
#include <utility>

#include "channel_values.h"
#include "image_io.h"
#include "ocr.h"
#include "text_encoding.h"
#include "wic_image.h"
#include "windows_system.h"

namespace mcp {
namespace {

using namespace protocol::mcp;
using channel_values::Require;
using Ints = std::vector<int32_t>;

int Width(RECT rect) { return rect.right - rect.left; }
int Height(RECT rect) { return rect.bottom - rect.top; }

std::vector<HWND> Handles() {
  std::vector<HWND> handles;
  winrt::check_bool(::EnumWindows([](HWND hwnd, LPARAM data) -> BOOL {
    if (::IsWindowVisible(hwnd) && hwnd != ::GetShellWindow()) {
      DWORD cloak = 0;
      if (FAILED(::DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloak, sizeof(cloak))) || !cloak) {
        reinterpret_cast<std::vector<HWND>*>(data)->push_back(hwnd);
      }
    }
    return TRUE;
  }, reinterpret_cast<LPARAM>(&handles)));
  return handles;
}

Window Inspect(HWND handle) {
  DWORD pid = 0;
  ::GetWindowThreadProcessId(handle, &pid);
  RECT bounds{};
  if (FAILED(::DwmGetWindowAttribute(handle, DWMWA_EXTENDED_FRAME_BOUNDS, &bounds, sizeof(bounds)))) {
    ::GetWindowRect(handle, &bounds);
  }
  return {handle, pid, windows_system::ProcessImagePath(pid), bounds};
}

bool Hidden(const Window& window, const Policy& policy) {
  if (window.pid == ::GetCurrentProcessId() || policy.Blocked(window.file)) return true;
  struct Children {
    const Policy& policy;
    DWORD owner;
    bool blocked;
  } children{policy, window.pid, false};
  ::EnumChildWindows(window.handle, [](HWND child, LPARAM data) -> BOOL {
    if (!::IsWindowVisible(child)) return TRUE;
    auto& state = *reinterpret_cast<Children*>(data);
    DWORD pid = 0;
    ::GetWindowThreadProcessId(child, &pid);
    if (pid != state.owner && (pid == ::GetCurrentProcessId() ||
        state.policy.Blocked(windows_system::ProcessImagePath(pid)))) {
      state.blocked = true;
      return FALSE;
    }
    return TRUE;
  }, reinterpret_cast<LPARAM>(&children));
  return children.blocked;
}

ProtectedAreas Redactions(const Policy& policy, RECT screen) {
  ProtectedAreas result;
  for (HWND handle : Handles()) {
    if (::IsIconic(handle)) continue;
    const auto window = Inspect(handle);
    RECT overlap{};
    if (!::IntersectRect(&overlap, &screen, &window.bounds) || !Hidden(window, policy)) continue;
    DWORD affinity = 0;
    if (window.pid == ::GetCurrentProcessId() && ::GetWindowDisplayAffinity(handle, &affinity) &&
        affinity == WDA_EXCLUDEFROMCAPTURE) continue;
    ::OffsetRect(&overlap, -screen.left, -screen.top);
    result[{window.Id(), window.pid}] = {overlap.left, overlap.top, overlap.right, overlap.bottom};
  }
  return result;
}

V Dimensions(RECT area) {
  return V(List{V(Width(area)), V(Height(area))});
}

SIZE Output(const V& size, bool low) {
  const auto& values = std::get<Ints>(size);
  return low ? SIZE{values.at(2), values.at(3)} : SIZE{values.at(0), values.at(1)};
}

POINT Position(double x, double y, RECT frame, SIZE reference) {
  if (!(x >= 0 && y >= 0 && x < reference.cx && y < reference.cy)) {
    throw std::invalid_argument("Point (" + std::to_string(x) + ", " + std::to_string(y) +
        ") outside reference image. Valid x: 0..<" + std::to_string(reference.cx) +
        ", y: 0..<" + std::to_string(reference.cy) + ".");
  }
  return {std::min(frame.right - 1, frame.left + static_cast<LONG>((x + 0.5) * Width(frame) / reference.cx)),
          std::min(frame.bottom - 1, frame.top + static_cast<LONG>((y + 0.5) * Height(frame) / reference.cy))};
}

std::string Png(PixelImage& image, SIZE size) {
  if (image.width != size.cx || image.height != size.cy) {
    auto factory = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory);
    auto bitmap = image_io::Scaled(factory.get(), image, size.cx, size.cy);
    image = image_io::Pixels(bitmap.get(), size.cx, size.cy);
  }
  const auto png = image_io::Encode(image);
  DWORD length = 0;
  constexpr DWORD flags = CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF;
  winrt::check_bool(::CryptBinaryToStringA(png.data(), static_cast<DWORD>(png.size()), flags, nullptr, &length));
  std::string result(length, '\0');
  winrt::check_bool(::CryptBinaryToStringA(png.data(), static_cast<DWORD>(png.size()), flags, result.data(), &length));
  result.resize(length);
  return result;
}

std::string Markdown(PixelImage& image, SIZE size, bool positions) {
  const auto blocks = ocr::Recognizer().Recognize(image);
  if (blocks.empty()) return kNoText;
  if (!positions) return Utf8FromUtf16(ocr::Markdown(blocks).c_str());
  std::string text = "[image " + std::to_string(size.cx) + "×" + std::to_string(size.cy) + "]";
  const auto sx = static_cast<double>(size.cx) / image.width;
  const auto sy = static_cast<double>(size.cy) / image.height;
  for (const auto& block : blocks) {
    const auto& rect = block.box;
    text += "\n\n[" + std::to_string(std::lround(rect.x * sx)) + "," + std::to_string(std::lround(rect.y * sy)) +
            "," + std::to_string(std::lround(rect.width * sx)) + "," +
            std::to_string(std::lround(rect.height * sy)) + "]\n" + Utf8FromUtf16(ocr::Markdown({block}).c_str());
  }
  return text;
}

}

std::string Window::Name() const { return windows_system::ApplicationDisplayName(file); }

std::string Window::Title() const {
  wchar_t text[1024]{};
  ::GetWindowTextW(handle, text, static_cast<int>(std::size(text)));
  return Utf8FromUtf16(text);
}

uint32_t Window::Id() const { return HandleToULong(handle); }

bool Window::Protected(const Policy& policy) const { return Hidden(*this, policy); }

bool Window::Current() const {
  DWORD process = 0;
  ::GetWindowThreadProcessId(handle, &process);
  return pid && process == pid && ::IsWindowVisible(handle) &&
         FoldWindowsName(windows_system::ProcessImagePath(process)) == FoldWindowsName(file);
}

std::string Location::Fields() const {
  return std::to_string(display) + "\t" + std::to_string(area.left) + "\t" + std::to_string(area.top) +
         "\t" + std::to_string(Width(area)) + "\t" + std::to_string(Height(area));
}

Desktop::Desktop(Policy rules, Plan prepare) : policy(std::move(rules)), prepare_(std::move(prepare)) {
  auto displays = Displays();
  const auto primary = ::MonitorFromPoint(POINT{}, MONITOR_DEFAULTTOPRIMARY);
  const auto first = std::find_if(displays.begin(), displays.end(), [primary](const auto& display) {
    return display.handle == primary;
  });
  if (first != displays.end()) std::iter_swap(displays.begin(), first);
  List sizes;
  for (const auto& display : displays) sizes.emplace_back(Dimensions(display.bounds));
  const auto result = prepare_({{V("sizes"), V(std::move(sizes))}});
  const auto& geometry = Require<List>(result, "sizes");
  for (size_t i = 0; i < displays.size(); ++i) {
    screens_.push_back({displays[i], Output(geometry.at(i), false), Output(geometry.at(i), true)});
  }
}

const Screen& Desktop::GetScreen(int index) const {
  if (index < 0 || static_cast<size_t>(index) >= screens_.size()) {
    throw std::invalid_argument("display_index out of range. " + std::to_string(screens_.size()) + " displays available.");
  }
  return screens_[index];
}

RECT Desktop::Monitor(int index) const { return GetScreen(index).display.bounds; }

std::vector<Window> Desktop::Windows() const {
  std::vector<Window> windows;
  for (HWND hwnd : Handles()) {
    if ((::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) && !::GetWindow(hwnd, GW_OWNER)) continue;
    auto window = Inspect(hwnd);
    if (Hidden(window, policy) || !window.Current()) continue;
    windows.push_back(std::move(window));
  }
  return windows;
}

Window Desktop::ById(uint32_t id) const {
  for (const auto& window : Windows()) {
    if (window.Id() == id) return window;
  }
  throw std::invalid_argument("window_id " + std::to_string(id) + " unavailable. Call app(action: \"windows\") again.");
}

Window Desktop::Validate(const Window& old, bool fixed) const {
  if (!old.Current()) throw std::runtime_error(kChanged);
  const auto window = Inspect(old.handle);
  if (old.pid != window.pid || FoldWindowsName(old.file) != FoldWindowsName(window.file) || Hidden(window, policy)) {
    throw std::runtime_error(kBlocked);
  }
  if (::IsIconic(window.handle)) throw std::runtime_error(kMinimized);
  if (::IsRectEmpty(&window.bounds) || (fixed && !::EqualRect(&window.bounds, &old.bounds))) {
    throw std::runtime_error(kChanged);
  }
  return window;
}

Window Desktop::Frontmost() const {
  return ById(HandleToULong(::GetForegroundWindow()));
}

Window Desktop::At(POINT point) const {
  const HWND handle = ::GetAncestor(::WindowFromPoint(point), GA_ROOT);
  if (!handle) throw std::runtime_error("No application at this point.");
  return Validate(Inspect(handle));
}

std::vector<Window> Desktop::Find(const std::string& app) const {
  const auto match = FoldWindowsName(Utf16FromUtf8(app));
  std::vector<Window> result;
  std::wstring identity;
  for (auto& candidate : Windows()) {
    const auto path = std::filesystem::path(candidate.file);
    const auto folded = FoldWindowsName(candidate.file);
    if (match != folded && match != FoldWindowsName(path.stem().wstring()) && match != FoldWindowsName(path.filename().wstring()) &&
        match != FoldWindowsName(Utf16FromUtf8(candidate.Name()))) continue;
    if (!identity.empty() && identity != folded) throw std::runtime_error("Ambiguous application. Pass a bundle_id from app list.");
    identity = folded;
    result.push_back(std::move(candidate));
  }
  return result;
}

std::optional<Location> Desktop::Locate(RECT bounds) const {
  int64_t largest = 0;
  std::optional<Location> best;
  for (size_t i = 0; i < screens_.size(); ++i) {
    const auto& screen = screens_[i];
    const auto& desktop = screen.display.bounds;
    RECT visible{};
    if (!::IntersectRect(&visible, &bounds, &desktop)) continue;
    const int64_t area = static_cast<int64_t>(Width(visible)) * Height(visible);
    if (area <= largest) continue;
    largest = area;
    ::OffsetRect(&visible, -desktop.left, -desktop.top);
    const double sx = static_cast<double>(screen.standard.cx) / Width(desktop);
    const double sy = static_cast<double>(screen.standard.cy) / Height(desktop);
    best = Location{static_cast<int>(i), {static_cast<long>(std::floor(visible.left * sx)),
                                         static_cast<long>(std::floor(visible.top * sy)),
                                         std::min(screen.standard.cx, static_cast<long>(std::ceil(visible.right * sx))),
                                         std::min(screen.standard.cy, static_cast<long>(std::ceil(visible.bottom * sy)))}};
  }
  return best;
}

std::string Desktop::ListApps() const {
  std::string table = "name\tbundle_id\tpid\tfrontmost";
  std::set<DWORD> seen;
  DWORD focused = 0;
  ::GetWindowThreadProcessId(::GetForegroundWindow(), &focused);
  for (const auto& window : Windows()) {
    if (!seen.insert(window.pid).second) continue;
    table += "\n" + Cell(window.Name()) + "\t" + Cell(Utf8FromUtf16(window.file.c_str())) + "\t" +
             std::to_string(window.pid) + "\t" + (window.pid == focused ? "true" : "false");
  }
  return Result(table);
}

std::string Desktop::ListDisplays() const {
  std::string table = "display_index\tstandard_image_width\tstandard_image_height\tlow_image_width\tlow_image_height";
  for (size_t i = 0; i < screens_.size(); ++i) {
    const auto& screen = screens_[i];
    table += "\n" + std::to_string(i) + "\t" + std::to_string(screen.standard.cx) + "\t" +
             std::to_string(screen.standard.cy) + "\t" + std::to_string(screen.low.cx) + "\t" +
             std::to_string(screen.low.cy);
  }
  return Result(table);
}

std::string Desktop::ListWindows() const {
  std::string table = "window_id\tdisplay_index\tx\ty\twidth\theight\tapp\ttitle";
  auto windows = Windows();
  List dimensions;
  std::erase_if(windows, [&](const auto& window) {
    return ::IsIconic(window.handle) || !Locate(window.bounds);
  });
  for (const auto& window : windows) dimensions.emplace_back(Dimensions(window.bounds));
  const auto result = prepare_({{V("sizes"), V(std::move(dimensions))}});
  const auto& sizes = Require<List>(result, "sizes");
  for (size_t i = 0; i < windows.size(); ++i) {
    const auto& window = windows[i];
    if (!window.Current() || Hidden(window, policy)) continue;
    auto location = Locate(window.bounds).value();
    auto fitted = Output(sizes.at(i), false);
    location.area.right = location.area.left + fitted.cx;
    location.area.bottom = location.area.top + fitted.cy;
    table += "\n" + std::to_string(window.Id()) + "\t" + location.Fields() + "\t" +
             Cell(window.Name()) + "\t" + Cell(window.Title());
  }
  return Result(table);
}

SIZE Desktop::Reference(RECT frame, bool low) const {
  const auto result = prepare_({{V("sizes"), V(List{Dimensions(frame)})}});
  return Output(Require<List>(result, "sizes").at(0), low);
}

POINT Desktop::Point(const Request& request, RECT frame) const {
  const auto size = Reference(frame, request.Text("reference_detail") == kLow);
  return Position(request.Number("x"), request.Number("y"), frame, size);
}

std::vector<std::vector<POINT>> Desktop::Drag(const Request& request, RECT frame) const {
  const auto plan = prepare_({{V("sizes"), V(List{Dimensions(frame)})}, {V("drag"), V(request.args)}});
  const auto size = Output(Require<List>(plan, "sizes").at(0), request.Text("reference_detail") == kLow);
  std::vector<std::vector<POINT>> strokes;
  for (const auto& data : Require<List>(plan, "strokes")) {
    const auto& points = std::get<std::vector<double>>(data);
    auto& stroke = strokes.emplace_back();
    for (size_t i = 0; i < points.size(); i += 2) {
      stroke.push_back(Position(points.at(i), points.at(i + 1), frame, size));
    }
  }
  return strokes;
}

PixelImage Desktop::Image(const Window* window, int index) const {
  if (window) {
    Validate(*window);
    ScreenCapture capture(window->handle, false);
    auto frame = capture.Read(3000);
    Validate(*window);
    if (!frame) throw std::runtime_error("Timed out capturing the target window.");
    return std::move(*frame);
  }
  const auto& display = GetScreen(index).display;
  const auto area = display.bounds;
  const auto before = Redactions(policy, area);
  ScreenCapture capture(display.handle, false);
  auto frame = capture.Read(3000);
  if (!frame || frame->width != Width(area) || frame->height != Height(area)) {
    throw std::runtime_error("Display changed or timed out. List displays again.");
  }
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(display.handle, &info) || !::EqualRect(&area, &info.rcMonitor)) {
    throw std::runtime_error("Display layout changed. List displays again.");
  }
  MaskProtectedAreas(*frame, before, Redactions(policy, area));
  return std::move(*frame);
}

std::string Desktop::Capture(const Request& request) const {
  std::optional<Window> window;
  if (request.Window()) window = ById(request.Window());
  auto image = Image(window ? &*window : nullptr, request.Number("display_index"));
  if (request.Has("width")) {
    auto crop = request.args;
    crop.emplace(V("sourceWidth"), V(image.width));
    crop.emplace(V("sourceHeight"), V(image.height));
    const auto result = prepare_({{V("sizes"), V(List{})}, {V("crop"), V(std::move(crop))}});
    const auto& box = Require<Ints>(result, "crop");
    image = image.Crop(box.at(0), box.at(1), box.at(2) - box.at(0), box.at(3) - box.at(1));
  }
  const auto size = Reference({0, 0, image.width, image.height}, request.Text("detail") == kLow);
  const auto output = request.Text("output", kOutputImage);
  const auto text = output == kOutputImage ? "" : Markdown(image, size, request.Flag("include_positions"));
  const auto png = output == kOutputText ? "" : Png(image, size);
  return Result(text, png, true);
}

std::string Desktop::Screenshot(const Window* window, int display) const {
  auto image = Image(window, display);
  return Png(image, Reference({0, 0, image.width, image.height}, false));
}

}
