#include "mcp_preview.h"

#include <dwmapi.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <mutex>
#include <thread>
#include <utility>

#include "channel_work.h"
#include "mcp_preview_paint.h"
#include "text_encoding.h"
#include "windows_system.h"

namespace mcp {
namespace {

struct Feed {
  Window window;
  Policy policy;
  std::atomic<int> rate;
  std::atomic<bool> closed = false;
  std::atomic<bool> failed = false;
  std::mutex mutex;
  std::unique_ptr<PixelImage> latest;
  winrt::handle stop{winrt::check_pointer(::CreateEventW(nullptr, TRUE, FALSE, nullptr))};
  std::thread worker;

  Feed(const Window& target, const Policy& rules, int fps)
      : window(target), policy(rules), rate(fps), worker([this]() {
          winrt::init_apartment(winrt::apartment_type::multi_threaded);
          try {
            Read();
          } catch (...) {
            ::OutputDebugStringW(Utf16FromUtf8(channel_work::Error()).c_str());
            failed = true;
          }
          winrt::uninit_apartment();
        }) {}

  ~Feed() {
    ::SetEvent(stop.get());
    worker.join();
  }

  void Read() {
    std::unique_ptr<ScreenCapture> capture;
    while (::WaitForSingleObject(stop.get(), 0) == WAIT_TIMEOUT) {
      const auto begin = ::GetTickCount64();
      if (!window.Current() || window.Protected(policy) || (capture && capture->Closed())) {
        closed = true;
        return;
      }
      if (::IsIconic(window.handle)) {
        capture.reset();
      } else {
        if (!capture) capture = std::make_unique<ScreenCapture>(window.handle, false);
        if (auto image = capture->Read(40)) {
          if (!window.Current() || window.Protected(policy)) {
            closed = true;
            return;
          }
          std::lock_guard lock(mutex);
          latest = std::make_unique<PixelImage>(std::move(*image));
        }
      }
      const auto next = begin + 1000 / rate.load();
      const auto now = ::GetTickCount64();
      if (next > now) ::WaitForSingleObject(stop.get(), static_cast<DWORD>(next - now));
    }
  }
};

using Handle = std::unique_ptr<std::remove_pointer_t<HWND>, decltype(&::DestroyWindow)>;

Frame Area(RECT rect) {
  return {static_cast<double>(rect.left), static_cast<double>(rect.top),
          static_cast<double>(rect.right - rect.left), static_cast<double>(rect.bottom - rect.top)};
}

void Edges(std::vector<std::unique_ptr<PopupLayer>>& result) {
  std::vector<std::unique_ptr<PopupLayer>> edges;
  for (const auto& display : Displays()) {
    const auto area = display.bounds;
    const auto width = static_cast<LONG>(std::lround(3 * display.scale));
    for (const auto edge : {RECT{area.left, area.top, area.right, area.top + width},
                            RECT{area.left, area.bottom - width, area.right, area.bottom},
                            RECT{area.left, area.top, area.left + width, area.bottom},
                            RECT{area.right - width, area.top, area.right, area.bottom}}) {
      LayerCanvas canvas(edge.right - edge.left, edge.bottom - edge.top);
      canvas.Begin()->Clear(D2D1::ColorF(kControlOrange));
      canvas.Finish();
      auto& border = edges.emplace_back(std::make_unique<PopupLayer>());
      border->Show(canvas, {edge.left, edge.top});
    }
  }
  if (edges.empty()) throw std::runtime_error("No display available for the control indicator.");
  result = std::move(edges);
}

}

struct Preview::Panel {
  std::function<void()> stop;
  Handle window{nullptr, ::DestroyWindow};
  Handle shade{nullptr, ::DestroyWindow};
  PreviewContent content;
  std::unique_ptr<Feed> feed;
  std::vector<std::unique_ptr<PopupLayer>> borders;
  int frame_rate = 10;
  std::optional<Frame> compact;
  Frame visible{};
  HMONITOR monitor = nullptr;
  MONITORINFO screen{};
  double aspect = 16.0 / 9;
  uint64_t appeared = 0;
  uint64_t hidden = 0;
  uint64_t zoom = 0;
  Frame start_zoom{};
  HitPart pressed = HitPart::kOutside;
  POINT origin{};
  Frame start_drag{};
  HWND previous = nullptr;
  std::unique_ptr<LayerCanvas> canvas;
  SIZE extent{};
  bool capturing = false;
  bool tracking = false;
  uint64_t refreshed = 0;
  uint64_t title_time = 0;

  explicit Panel(std::function<void()> on_stop) : stop(std::move(on_stop)) {}

  ~Panel() {
    Reset();
    if (window) ::SetWindowLongPtrW(window.get(), GWLP_USERDATA, 0);
    if (shade) ::SetWindowLongPtrW(shade.get(), GWLP_USERDATA, 0);
  }

  void Create() {
    WNDCLASSW wc{};
    wc.lpfnWndProc = Process;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.lpszClassName = L"TranSnapMcpPreview";
    wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = static_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH));
    ::RegisterClassW(&wc);
    auto create = [&](Handle& handle, const wchar_t* title) {
      handle.reset(winrt::check_pointer(::CreateWindowExW(
          WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
          wc.lpszClassName, title, WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, wc.hInstance, nullptr)));
      ::SetWindowLongPtrW(handle.get(), GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    };
    create(shade, L"退出全屏");
    winrt::check_bool(::SetLayeredWindowAttributes(shade.get(), 0, 128, LWA_ALPHA));
    create(window, L"操控预览");
    if (capturing) Affinity(true);
  }

  void Affinity(bool active) {
    capturing = active;
    if (!window) return;
    for (HWND handle : {window.get(), shade.get()}) {
      try {
        ScreenCapture::Exclude(handle, active);
      } catch (const winrt::hresult_error&) {
        if (active) throw;
        ::OutputDebugStringW(L"Could not restore capture of TranSnap control preview.");
      }
    }
    if (active) ::DwmFlush();
  }

  void Reset() {
    if (window) {
      ::KillTimer(window.get(), 1);
      if (::GetCapture() == window.get()) ::ReleaseCapture();
      RestoreFocus();
      ::ShowWindow(window.get(), SW_HIDE);
      ::ShowWindow(shade.get(), SW_HIDE);
      ::SetWindowLongPtrW(window.get(), GWL_EXSTYLE,
                          ::GetWindowLongPtrW(window.get(), GWL_EXSTYLE) & ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT));
    }
    feed.reset();
    canvas.reset();
    content.pixels.reset();
    content.marks.clear();
    content.full = false;
    content.hover = false;
    content.hit = HitPart::kOutside;
    compact.reset();
    borders.clear();
    tracking = false;
    pressed = HitPart::kOutside;
    monitor = nullptr;
    aspect = 16.0 / 9;
    hidden = zoom = refreshed = title_time = 0;
  }

  void RestoreFocus() {
    if (previous && ::GetForegroundWindow() == window.get() && ::IsWindow(previous)) ::SetForegroundWindow(previous);
    previous = nullptr;
  }

  void UpdateScreen() {
    const auto next = ::MonitorFromWindow(feed->window.handle, MONITOR_DEFAULTTONEAREST);
    screen.cbSize = sizeof(screen);
    winrt::check_bool(::GetMonitorInfoW(next, &screen));
    content.scale = FlutterDesktopGetDpiForMonitor(next) / 96.0;
    if (monitor != next) {
      compact.reset();
      monitor = next;
      if (content.full) Shade();
    }
  }

  void Shade() {
    const auto rect = screen.rcMonitor;
    winrt::check_bool(::SetWindowPos(shade.get(), HWND_TOPMOST, rect.left, rect.top,
                                     rect.right - rect.left, rect.bottom - rect.top, SWP_NOACTIVATE | SWP_SHOWWINDOW));
    winrt::check_bool(::SetWindowPos(window.get(), HWND_TOPMOST, 0, 0, 0, 0,
                                     SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE));
  }

  void Toggle() {
    if (!feed || hidden) return;
    content.full = !content.full;
    zoom = ::GetTickCount64();
    start_zoom = visible;
    if (content.full) {
      Shade();
      previous = ::GetForegroundWindow();
      ::SetForegroundWindow(window.get());
      if (::GetForegroundWindow() == window.get()) ::SetFocus(window.get());
    } else {
      RestoreFocus();
      ::ShowWindow(shade.get(), SW_HIDE);
    }
    Draw(true);
  }

  void Draw(bool force) {
    if (!feed) return;
    const auto now = ::GetTickCount64();
    if (feed->closed || !::IsWindow(feed->window.handle)) {
      CloseTarget();
      return;
    }
    if (hidden && (content.reduced_motion || now - hidden >= 300)) {
      if (::IsWindowVisible(window.get())) ::ShowWindow(window.get(), SW_HIDE);
      return;
    }
    const auto interval = (zoom || now - appeared < 300 || hidden || now - content.marked < 620) ? 15u :
                          static_cast<unsigned>(1000 / std::max(10, frame_rate));
    if (!force && now - refreshed < interval) return;
    refreshed = now;
    UpdateScreen();
    if (now - title_time >= 500 || !title_time) {
      title_time = now;
      content.title = Utf16FromUtf8(Cell(feed->window.Name()) + " · " + Cell(feed->window.Title()));
    }
    if (::IsIconic(feed->window.handle)) {
      content.placeholder = L"窗口已最小化";
      content.pixels.reset();
    } else if (feed->failed) {
      content.placeholder = L"无法采集目标窗口";
      content.pixels.reset();
    } else {
      content.placeholder.clear();
      std::lock_guard lock(feed->mutex);
      if (feed->latest) {
        content.pixels = std::move(feed->latest);
        aspect = static_cast<double>(content.pixels->width) / content.pixels->height;
      }
      if (!content.pixels) content.placeholder = L"正在获取画面";
    }
    const auto scale = content.scale;
    compact = PreviewFrame(Area(screen.rcWork), scale, aspect, false, compact);
    visible = content.full ? PreviewFrame(Area(screen.rcMonitor), scale, aspect, true, compact) : *compact;
    if (zoom) {
      if (content.reduced_motion || now - zoom >= 250) zoom = 0;
      else visible = Transition(start_zoom, visible, static_cast<double>(now - zoom));
    }
    const double progress = content.reduced_motion ? 1 : std::min(1.0, static_cast<double>(now - appeared) / 300);
    const double opacity = hidden ? 1 - static_cast<double>(now - hidden) / 300 : progress;
    const auto padding = kPreviewPadding * scale;
    const int width = static_cast<int>(std::ceil(visible.width + 2 * padding));
    const int height = static_cast<int>(std::ceil(visible.height + 2 * padding));
    if (!canvas || width != extent.cx || height != extent.cy) {
      canvas = std::make_unique<LayerCanvas>(width, height);
      extent = {width, height};
    }
    const POINT position{std::lround(visible.left - padding),
                         std::lround(visible.top - padding + (1 - progress) * 10 * scale)};
    content.Paint(*canvas, static_cast<float>(visible.width), static_cast<float>(visible.height - 44 * scale), now);
    canvas->Present(window.get(), position, static_cast<BYTE>(std::lround(255 * opacity)));
    if (!::IsWindowVisible(window.get())) ::ShowWindow(window.get(), SW_SHOWNOACTIVATE);
  }

  void CloseTarget() {
    if (!window) return;
    ::KillTimer(window.get(), 1);
    RestoreFocus();
    ::ShowWindow(window.get(), SW_HIDE);
    ::ShowWindow(shade.get(), SW_HIDE);
    feed.reset();
    content.pixels.reset();
    content.full = false;
    content.marks.clear();
    canvas.reset();
    zoom = 0;
  }

  void Show(const Window& target, const std::wstring& status, const Strokes& marks, const Policy& policy) {
    if (!target.Current()) {
      CloseTarget();
      return;
    }
    if (target.Protected(policy)) throw std::runtime_error(protocol::mcp::kBlocked);
    if (!window) Create();
    if (!feed || feed->window.handle != target.handle || feed->window.pid != target.pid || feed->closed || feed->failed) {
      if (!feed) appeared = ::GetTickCount64();
      feed.reset();
      feed = std::make_unique<Feed>(target, policy, frame_rate);
      title_time = 0;
      content.pixels.reset();
      content.marks.clear();
      if (!::IsRectEmpty(&target.bounds)) {
        aspect = static_cast<double>(target.bounds.right - target.bounds.left) / (target.bounds.bottom - target.bounds.top);
      }
      winrt::check_bool(::SetTimer(window.get(), 1, 16, nullptr) != 0);
    }
    content.source = target.bounds;
    content.status = status;
    if (!marks.empty()) {
      content.marks = marks;
      content.marked = ::GetTickCount64();
    }
    Draw(true);
  }

  void Borrow(bool active) {
    if (active) {
      Edges(borders);
      hidden = ::GetTickCount64();
      if (window) {
        ::SetWindowLongPtrW(window.get(), GWL_EXSTYLE,
                            ::GetWindowLongPtrW(window.get(), GWL_EXSTYLE) | WS_EX_TRANSPARENT);
        RestoreFocus();
        ::ShowWindow(shade.get(), SW_HIDE);
        content.hit = HitPart::kOutside;
        content.full = content.hover = false;
        zoom = 0;
        Draw(true);
      }
      return;
    }
    borders.clear();
    hidden = 0;
    appeared = ::GetTickCount64();
    if (window) {
      ::SetWindowLongPtrW(window.get(), GWL_EXSTYLE,
                          ::GetWindowLongPtrW(window.get(), GWL_EXSTYLE) & ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT));
    }
  }

  HitPart Part(LPARAM location) const {
    const auto scale = content.scale;
    const auto x = GET_X_LPARAM(location) / scale - kPreviewPadding;
    const auto y = GET_Y_LPARAM(location) / scale - kPreviewPadding;
    return PreviewHit(x, y, visible.width / scale, visible.height / scale - 44, content.full);
  }

  void Move(LPARAM location) {
    if (!tracking) {
      TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window.get(), 0};
      tracking = ::TrackMouseEvent(&track) != FALSE;
    }
    if ((pressed == HitPart::kMove || pressed == HitPart::kResize) && !content.full) {
      POINT current{};
      ::GetCursorPos(&current);
      compact = start_drag;
      if (pressed == HitPart::kResize) compact->width += current.x - origin.x;
      else {
        compact->left += current.x - origin.x;
        compact->top += current.y - origin.y;
      }
      Draw(true);
      return;
    }
    const auto part = Part(location);
    const auto y = GET_Y_LPARAM(location) / content.scale - kPreviewPadding;
    const bool hover = y >= 0 && y < visible.height / content.scale - 44 && part != HitPart::kOutside;
    if (content.hit == part && content.hover == hover) return;
    content.hit = part;
    content.hover = hover;
    Draw(true);
  }

  static LRESULT CALLBACK Process(HWND handle, UINT msg, WPARAM key, LPARAM param) {
    auto* panel = reinterpret_cast<Panel*>(::GetWindowLongPtrW(handle, GWLP_USERDATA));
    if (!panel || !panel->feed) return ::DefWindowProcW(handle, msg, key, param);
    try {
      if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
      if (msg == WM_CLOSE) {
        if (panel->content.full) panel->Toggle();
        return 0;
      }
      if (handle == panel->shade.get()) {
        if (msg == WM_LBUTTONUP && panel->content.full) panel->Toggle();
        return ::DefWindowProcW(handle, msg, key, param);
      }
      switch (msg) {
        case WM_TIMER:
          panel->Draw(false);
          return 0;
        case WM_DISPLAYCHANGE:
          if (!panel->borders.empty()) panel->stop();
          else panel->Draw(true);
          return 0;
        case WM_KEYDOWN:
          if (key == VK_ESCAPE && panel->content.full && ::GetFocus() == handle) {
            panel->Toggle();
            return 0;
          }
          break;
        case WM_LBUTTONDOWN:
          panel->pressed = panel->Part(param);
          if (panel->pressed != HitPart::kOutside) {
            ::SetCapture(handle);
            ::GetCursorPos(&panel->origin);
            panel->start_drag = panel->visible;
          }
          return 0;
        case WM_LBUTTONUP: {
          const auto part = std::exchange(panel->pressed, HitPart::kOutside);
          if (::GetCapture() == handle) ::ReleaseCapture();
          if (part != panel->Part(param)) return 0;
          if (part == HitPart::kStop) panel->stop();
          else if (part == HitPart::kFull) panel->Toggle();
          return 0;
        }
        case WM_CAPTURECHANGED:
          panel->pressed = HitPart::kOutside;
          return 0;
        case WM_MOUSEMOVE:
          panel->Move(param);
          return 0;
        case WM_MOUSELEAVE:
          panel->tracking = false;
          panel->content.hover = false;
          panel->content.hit = HitPart::kOutside;
          panel->Draw(true);
          return 0;
        case WM_SETCURSOR: {
          const auto part = panel->content.hit;
          const auto cursor = part == HitPart::kResize ? IDC_SIZENWSE :
                              part == HitPart::kFull || part == HitPart::kStop ? IDC_HAND : IDC_ARROW;
          ::SetCursor(::LoadCursorW(nullptr, cursor));
          return TRUE;
        }
      }
    } catch (...) {
      ::OutputDebugStringW(Utf16FromUtf8(channel_work::Error()).c_str());
      panel->stop();
      return 0;
    }
    return ::DefWindowProcW(handle, msg, key, param);
  }
};

Preview::Preview(std::function<void()> stop) : panel_(std::make_unique<Panel>(std::move(stop))) {}
Preview::~Preview() = default;

void Preview::Configure(int frame_rate, bool dark, uint32_t accent) {
  panel_->frame_rate = frame_rate;
  if (panel_->feed) panel_->feed->rate = frame_rate;
  panel_->content.dark = dark;
  panel_->content.accent = accent;
  panel_->content.opaque = !windows_system::SupportsAcrylic() || windows_system::SystemPrefersOpaqueGlass();
  BOOL animate = TRUE;
  ::SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0);
  panel_->content.reduced_motion = !animate;
}

void Preview::Show(const Window& window, const std::wstring& status, const Strokes& marks, const Policy& policy) {
  panel_->Show(window, status, marks, policy);
}

void Preview::Borrow(bool active) { panel_->Borrow(active); }
void Preview::Capturing(bool active) { panel_->Affinity(active); }
void Preview::Reset() { panel_->Reset(); }

}
