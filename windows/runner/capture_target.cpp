#include "capture_target.h"

#include <dwmapi.h>
#include <shellapi.h>
#include <wincodec.h>
#include <winrt/base.h>

#include <algorithm>
#include <cmath>
#include <map>
#include <stdexcept>
#include <utility>

#include "image_io.h"
#include "text_encoding.h"
#include "windows_system.h"

namespace {

using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;

bool Visible(HWND window, RECT& bounds) {
  if (!::IsWindowVisible(window) || ::IsIconic(window) || window == ::GetShellWindow()) return false;
  DWORD cloaked = 0;
  if (SUCCEEDED(::DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) {
    return false;
  }
  if (FAILED(::DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, &bounds, sizeof(bounds))) &&
      !::GetWindowRect(window, &bounds)) return false;
  return bounds.right > bounds.left && bounds.bottom > bounds.top &&
         ::MonitorFromRect(&bounds, MONITOR_DEFAULTTONULL);
}

image_io::Bytes Icon(const std::wstring& executable) {
  SHFILEINFOW info{};
  if (!::SHGetFileInfoW(executable.c_str(), 0, &info, sizeof(info), SHGFI_ICON | SHGFI_LARGEICON)) return {};
  std::unique_ptr<std::remove_pointer_t<HICON>, decltype(&::DestroyIcon)> icon(info.hIcon, ::DestroyIcon);
  auto factory = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory);
  winrt::com_ptr<IWICBitmap> bitmap;
  if (FAILED(factory->CreateBitmapFromHICON(icon.get(), bitmap.put()))) return {};
  UINT width = 0;
  UINT height = 0;
  winrt::check_hresult(bitmap->GetSize(&width, &height));
  winrt::com_ptr<IWICBitmapSource> source;
  winrt::check_hresult(::WICConvertBitmapSource(GUID_WICPixelFormat32bppPBGRA, bitmap.get(), source.put()));
  PixelImage image(static_cast<int>(width), static_cast<int>(height));
  winrt::check_hresult(source->CopyPixels(nullptr, width * 4, static_cast<UINT>(image.bgra.size()), image.bgra.data()));
  return image_io::Encode(image);
}

RECT Scaled(const RECT& rect, const RECT& reference, double scale, POINT anchor) {
  return {anchor.x + std::lround((rect.left - reference.left) * scale),
          anchor.y + std::lround((rect.top - reference.top) * scale),
          anchor.x + std::lround((rect.right - reference.left) * scale),
          anchor.y + std::lround((rect.bottom - reference.top) * scale)};
}

bool SameLayout(const std::vector<Display>& original) {
  const auto current = Displays();
  if (original.size() != current.size()) return false;
  for (const auto& first : original) {
    if (std::none_of(current.begin(), current.end(), [&first](const auto& next) {
          return first.handle == next.handle && first.scale == next.scale &&
                 ::EqualRect(&first.bounds, &next.bounds);
        })) return false;
  }
  return true;
}

void Paint(PixelImage& target, const PixelImage& pixels, const RECT& bounds, RECT dest, RECT clip) {
  const long width = dest.right - dest.left;
  const long height = dest.bottom - dest.top;
  RECT visible{};
  if (!::IntersectRect(&visible, &clip, &dest)) return;
  const long x = dest.left - bounds.left;
  const long y = dest.top - bounds.top;
  if (::EqualRect(&visible, &dest) && width == pixels.width && height == pixels.height) {
    target.Composite(pixels.bgra.data(), pixels.width, pixels.height, x, y);
    return;
  }
  for (long row = visible.top; row < visible.bottom; ++row) {
    const auto sy = static_cast<int64_t>(row - dest.top) * pixels.height / height;
    const auto* src = pixels.bgra.data() + sy * pixels.width * 4;
    auto* output = target.bgra.data() + ((row - bounds.top) * target.width + visible.left - bounds.left) * 4;
    for (long col = visible.left; col < visible.right; ++col) {
      const auto sx = static_cast<int64_t>(col - dest.left) * pixels.width / width;
      image_pixels::Blend(output, src + sx * 4);
      output += 4;
    }
  }
}

}

std::vector<ApplicationWindow> ApplicationWindows(bool include_self) {
  struct Enumeration {
    bool include_self;
    std::vector<ApplicationWindow> windows;
  } state{include_self, {}};
  ::EnumWindows([](HWND window, LPARAM data) -> BOOL {
    DWORD pid = 0;
    ::GetWindowThreadProcessId(window, &pid);
    RECT frame{};
    auto& list = *reinterpret_cast<Enumeration*>(data);
    const bool own = pid == ::GetCurrentProcessId();
    if (!pid || (own && (!list.include_self || ScreenCapture::Excluded(window))) || !Visible(window, frame)) {
      return TRUE;
    }
    const auto style = ::GetWindowLongPtrW(window, GWL_EXSTYLE);
    if (!own && (style & WS_EX_TOOLWINDOW) && !::GetWindow(window, GW_OWNER)) return TRUE;
    const auto path = windows_system::ProcessImagePath(pid);
    if (!path.empty()) list.windows.push_back({window, pid, path, frame});
    return TRUE;
  }, reinterpret_cast<LPARAM>(&state));
  return std::move(state.windows);
}

List CaptureSources(HWND foreground, const Display& origin) {
  std::map<std::wstring, List> groups;
  std::wstring preferred;
  for (const auto& window : ApplicationWindows()) {
    auto& group = groups[window.executable];
    if (window.handle == foreground) preferred = window.executable;
    const auto& frame = window.bounds;
    group.emplace_back(Map{{Value("x"), Value(frame.left / origin.scale)},
                           {Value("y"), Value(frame.top / origin.scale)},
                           {Value("width"), Value((frame.right - frame.left) / origin.scale)},
                           {Value("height"), Value((frame.bottom - frame.top) / origin.scale)}});
  }
  List result;
  for (auto& [path, windows] : groups) {
    Map app{{Value("applicationID"), Value(Utf8FromUtf16(path.c_str()))},
            {Value("name"), Value(windows_system::ApplicationDisplayName(path))}};
    app.emplace(Value("windows"), Value(std::move(windows)));
    try {
      auto png = Icon(path);
      if (!png.empty()) app.emplace(Value("icon"), Value(std::move(png)));
    } catch (const winrt::hresult_error&) {
      app.erase(Value("icon"));
    }
    if (path == preferred) result.insert(result.begin(), Value(std::move(app)));
    else result.emplace_back(std::move(app));
  }
  return result;
}

struct CaptureSource::Source {
  struct Input {
    DWORD process;
    std::unique_ptr<ScreenCapture> stream;
    std::optional<PixelImage> pixels;
  };

  CaptureTarget target;
  std::wstring application;
  std::vector<Display> layout;
  std::map<HMONITOR, RECT> canvas;
  RECT bounds{};
  double maximum_scale = 1;
  std::map<HWND, Input> inputs;
  std::unique_ptr<ScreenCapture> monitor;
  std::optional<PixelImage> frame;
  std::optional<PixelImage> recognition;
  ApplicationScene scene;
  uint64_t recognition_revision = 0;
  bool has_own_windows = false;
  std::vector<ApplicationWindow> windows;
  ULONGLONG refresh = 0;

  explicit Source(const CaptureTarget& spec) : target(spec), application(Utf16FromUtf8(spec.application)) {
    layout = Displays();
    if (application.empty()) {
      const auto& display = target.display;
      if (std::none_of(layout.begin(), layout.end(), [&display](const auto& current) {
            return current.handle == display.handle && current.scale == display.scale &&
                   ::EqualRect(&current.bounds, &display.bounds);
          })) throw std::runtime_error("显示器布局或缩放已变化，请重新截图。");
      bounds = target.region;
      ::OffsetRect(&bounds, target.display.bounds.left, target.display.bounds.top);
      canvas.emplace(target.display.handle, bounds);
      monitor = std::make_unique<ScreenCapture>(target.display.handle, !target.live && target.recording);
      return;
    }
    if (layout.empty()) throw std::runtime_error("未找到可用显示器。");
    for (const auto& display : layout) maximum_scale = std::max(maximum_scale, display.scale);
    std::sort(layout.begin(), layout.end(), [](const auto& a, const auto& b) {
      return std::abs(a.bounds.left) + std::abs(a.bounds.top) < std::abs(b.bounds.left) + std::abs(b.bounds.top);
    });
    for (const auto& display : layout) {
      const auto& rect = display.bounds;
      const double scale = maximum_scale / display.scale;
      auto output = Scaled(rect, RECT{}, scale, POINT{});
      for (const auto& other : layout) {
        const auto found = canvas.find(other.handle);
        if (found == canvas.end()) continue;
        const auto& adjacent = other.bounds;
        const auto& placed = found->second;
        const auto aligned = Scaled(rect, adjacent, maximum_scale / other.scale, {placed.left, placed.top});
        if ((rect.left == adjacent.right || rect.right == adjacent.left) &&
            rect.top < adjacent.bottom && rect.bottom > adjacent.top) {
          const long shift = rect.left == adjacent.right ? placed.right - output.left : placed.left - output.right;
          ::OffsetRect(&output, shift, aligned.top - output.top);
          break;
        }
        if ((rect.top == adjacent.bottom || rect.bottom == adjacent.top) &&
            rect.left < adjacent.right && rect.right > adjacent.left) {
          const long shift = rect.top == adjacent.bottom ? placed.bottom - output.top : placed.top - output.bottom;
          ::OffsetRect(&output, aligned.left - output.left, shift);
          break;
        }
      }
      canvas.emplace(display.handle, output);
      ::UnionRect(&bounds, &bounds, &output);
    }
    frame.emplace(bounds.right - bounds.left, bounds.bottom - bounds.top);
  }

  void Refresh() {
    if (!SameLayout(layout)) throw std::runtime_error("显示器连接、排列或缩放已改变，采集已停止。");
    refresh = ::GetTickCount64() + 150;
    if (monitor) return;
    windows.clear();
    has_own_windows = false;
    bool found = false;
    for (auto& window : ApplicationWindows(target.recording)) {
      const bool own = window.process == ::GetCurrentProcessId();
      if (!own && ::CompareStringOrdinal(application.c_str(), -1, window.executable.c_str(), -1, TRUE) != CSTR_EQUAL) {
        continue;
      }
      auto entry = inputs.find(window.handle);
      if (entry == inputs.end() || entry->second.process != window.process || entry->second.stream->Closed()) {
        try {
          inputs.insert_or_assign(window.handle, Input{window.process, std::make_unique<ScreenCapture>(
              window.handle, false), std::nullopt});
        } catch (const winrt::hresult_error&) {
          if (own || !Visible(window.handle, window.bounds)) continue;
          throw;
        }
      }
      if (own) has_own_windows = true;
      else found = true;
      windows.push_back(std::move(window));
    }
    std::erase_if(inputs, [this](const auto& pair) {
      return std::none_of(windows.begin(), windows.end(),
                          [&](const auto& window) { return window.handle == pair.first; });
    });
    if (!found) throw std::runtime_error("录制应用已退出或没有可见窗口。");
  }

  const PixelImage& Read() {
    if (::GetTickCount64() >= refresh) Refresh();
    if (monitor) {
      if (monitor->Closed()) throw std::runtime_error("显示器已断开或采集已结束。");
      auto next = monitor->Read(frame ? 0 : 3000, target.region);
      if (next) frame = std::move(*next);
      if (!frame) throw std::runtime_error("读取屏幕画面超时。");
      return *frame;
    }
    if (!ReadWindows()) {
      Refresh();
      if (!ReadWindows()) throw std::runtime_error("应用已没有可见的采集目标。");
    }
    return *frame;
  }

  bool ReadWindows() {
    std::vector<ApplicationScene::Layer> layers;
    layers.reserve(windows.size());
    bool new_pixels = false;
    bool any = false;
    for (auto it = windows.rbegin(); it != windows.rend(); ++it) {
      auto& input = inputs.at(it->handle);
      const bool own = input.process == ::GetCurrentProcessId();
      RECT area{};
      DWORD current = 0;
      ::GetWindowThreadProcessId(it->handle, &current);
      if (current != input.process || input.stream->Closed() || !Visible(it->handle, area) ||
          (own && ScreenCapture::Excluded(it->handle))) {
        refresh = 0;
        continue;
      }
      auto next = input.stream->Read(input.pixels || own ? 0 : 2000);
      if (next) {
        input.pixels = std::move(*next);
        new_pixels = true;
      }
      if (!input.pixels) {
        if (own) continue;
        if (!input.stream->Closed() && Visible(it->handle, area)) {
          throw std::runtime_error("无法读取应用窗口，请确认窗口可见。");
        }
        refresh = 0;
        continue;
      }
      layers.push_back({it->handle, area});
      if (!own) any = true;
    }
    if (!any) return false;
    if (scene.Update(std::move(layers), new_pixels)) {
      Compose(*frame, true);
      if (!has_own_windows) recognition.reset();
    }
    return true;
  }

  void Compose(PixelImage& output, bool include_self) const {
    std::fill(output.bgra.begin(), output.bgra.end(), uint8_t{0});
    for (const auto& layer : scene.layers) {
      const auto& input = inputs.at(layer.window);
      if (!include_self && input.process == ::GetCurrentProcessId()) continue;
      for (const auto& display : layout) {
        RECT intersection{};
        if (!::IntersectRect(&intersection, &layer.bounds, &display.bounds)) continue;
        const auto& screen = canvas.at(display.handle);
        const auto dest = Scaled(layer.bounds, display.bounds, maximum_scale / display.scale, {screen.left, screen.top});
        Paint(output, *input.pixels, bounds, dest, screen);
      }
    }
    for (size_t i = 3; i < output.bgra.size(); i += 4) output.bgra[i] = 255;
  }
};

CaptureSource::CaptureSource(const CaptureTarget& target) : source_(std::make_unique<Source>(target)) {}

CaptureSource::~CaptureSource() = default;

const PixelImage& CaptureSource::Read() { return source_->Read(); }

uint64_t CaptureSource::Revision() const { return source_->scene.revision; }

const PixelImage& CaptureSource::ForOcr() {
  if (!source_->has_own_windows) return *source_->frame;
  if (!source_->recognition) source_->recognition.emplace(source_->frame->width, source_->frame->height);
  if (source_->recognition_revision != Revision()) {
    source_->Compose(*source_->recognition, false);
    source_->recognition_revision = Revision();
  }
  return *source_->recognition;
}

RECT CaptureSource::Bounds() const { return source_->bounds; }

std::vector<CaptureSurface> CaptureSource::Surfaces() const {
  const auto& area = source_->bounds;
  if (source_->monitor) {
    return {{{0, 0, area.right - area.left, area.bottom - area.top}, area, source_->target.display.scale}};
  }
  std::vector<CaptureSurface> result;
  for (const auto& display : source_->layout) {
    auto pixels = source_->canvas.at(display.handle);
    ::OffsetRect(&pixels, -area.left, -area.top);
    result.push_back({pixels, display.bounds, source_->maximum_scale});
  }
  return result;
}
