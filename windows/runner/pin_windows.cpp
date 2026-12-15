#include "pin_windows.h"

#include <windowsx.h>

#include <algorithm>
#include <cmath>

#include "clipboard.h"
#include "layer_canvas.h"
#include "message_window.h"
#include "protocol.h"

namespace {

constexpr wchar_t kPinClass[] = L"TranSnapPin";

}

struct PinWindows::Pin {
  PinWindows& owner;
  PixelImage image;
  std::vector<uint8_t> png;
  HWND window = nullptr;
  POINT drag{};
  bool hovering = false;
  bool over = false;
  bool pressed = false;
  double zoom = 1.0;

  float Scale() const {
    return static_cast<float>(::GetDpiForWindow(window)) / 96.0f;
  }

  bool CloseHit(POINT cursor) const {
    RECT bounds{};
    ::GetClientRect(window, &bounds);
    const float scale = Scale();
    const float x = static_cast<float>(bounds.right - cursor.x) / scale;
    const float y = static_cast<float>(cursor.y) / scale;
    return x >= 6 && y >= 6 && x <= 30 && y <= 30;
  }

  void Redraw(double factor, const POINT* initial = nullptr) {
    RECT bounds{};
    ::GetWindowRect(window, &bounds);
    const auto monitor = initial ? ::MonitorFromPoint(*initial, MONITOR_DEFAULTTONEAREST) :
                                   ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    winrt::check_bool(::GetMonitorInfoW(monitor, &info));
    const float scale = Scale();
    const long inset = std::lround(8 * scale);
    const auto work = info.rcWork;
    zoom = std::clamp(factor, 0.2, 5.0);
    const double fit = std::min({zoom, (work.right - work.left - inset * 4.0) / image.width,
                                      (work.bottom - work.top - inset * 4.0) / image.height});
    const long width = std::max(std::lround(40 * scale), std::lround(image.width * fit));
    const long height = std::max(std::lround(40 * scale), std::lround(image.height * fit));
    const long x = initial ? initial->x : (bounds.left + bounds.right - width) / 2;
    const long y = initial ? initial->y : (bounds.top + bounds.bottom - height) / 2;
    const POINT origin{std::clamp(x, work.left + inset, std::max(work.left + inset, work.right - inset - width)),
                       std::clamp(y, work.top + inset, std::max(work.top + inset, work.bottom - inset - height))};
    LayerCanvas canvas(width, height);
    auto* target = canvas.Begin();
    const float w = static_cast<float>(width);
    const float h = static_cast<float>(height);
    const float ratio = std::min(w / static_cast<float>(image.width), h / static_cast<float>(image.height));
    const float margin_x = (w - static_cast<float>(image.width) * ratio) / 2;
    const float margin_y = (h - static_cast<float>(image.height) * ratio) / 2;
    canvas.Draw(image, D2D1::RectF(margin_x, margin_y, w - margin_x, h - margin_y));
    if (hovering) {
      const auto center = D2D1::Point2F(w - 18 * scale, 18 * scale);
      const float unit = scale * (pressed ? 0.92f : 1.0f);
      const auto circle = D2D1::Ellipse(center, 12 * unit, 12 * unit);
      winrt::com_ptr<ID2D1SolidColorBrush> brush;
      winrt::check_hresult(target->CreateSolidColorBrush(
          D2D1::ColorF(0, over ? 0.78f : 0.60f), brush.put()));
      target->FillEllipse(circle, brush.get());
      brush->SetColor(D2D1::ColorF(0xFFFFFF, 0.22f));
      target->DrawEllipse(circle, brush.get(), 0.5f * unit);
      brush->SetColor(D2D1::ColorF(0xFFFFFF, 1.0f));
      for (const float sign : {-1.0f, 1.0f}) {
        const auto a = D2D1::Point2F(center.x - 3 * unit, center.y - sign * 3 * unit);
        const auto b = D2D1::Point2F(center.x + 3 * unit, center.y + sign * 3 * unit);
        target->DrawLine(a, b, brush.get(), 1.6f * unit);
        for (const auto point : {a, b}) {
          target->FillEllipse(D2D1::Ellipse(point, 0.8f * unit, 0.8f * unit), brush.get());
        }
      }
    }
    canvas.Finish();
    canvas.Present(window, origin);
  }
};

PinWindows::PinWindows() {
  WNDCLASSW cls{};
  cls.lpfnWndProc = Process;
  cls.style = CS_DBLCLKS;
  cls.hInstance = ::GetModuleHandleW(nullptr);
  cls.lpszClassName = kPinClass;
  cls.hCursor = ::LoadCursorW(nullptr, IDC_HAND);
  ::RegisterClassW(&cls);
}

PinWindows::~PinWindows() {
  while (!pins_.empty()) {
    auto handle = pins_.begin()->first;
    ::SetWindowLongPtrW(handle, GWLP_USERDATA, 0);
    ::DestroyWindow(handle);
    pins_.erase(handle);
  }
}

void PinWindows::Show(PixelImage image, std::vector<uint8_t> png, POINT origin) {
  auto pin = std::make_unique<Pin>(Pin{*this, std::move(image), std::move(png)});
  HWND handle = winrt::check_pointer(::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST, kPinClass, L"贴图",
      WS_POPUP, origin.x, origin.y, 1, 1, nullptr, nullptr, ::GetModuleHandleW(nullptr), nullptr));
  pin->window = handle;
  ::SetWindowLongPtrW(handle, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(pin.get()));
  auto& installed = pins_[handle] = std::move(pin);
  try {
    installed->Redraw(1, &origin);
    selected_ = handle;
    ::ShowWindow(handle, SW_SHOWNOACTIVATE);
  } catch (...) {
    ::DestroyWindow(handle);
    throw;
  }
}

void PinWindows::SelectAt(POINT point) {
  if (pins_.empty()) return;
  const HWND hit = ::WindowFromPoint(point);
  selected_ = pins_.contains(hit) ? hit : nullptr;
}

bool PinWindows::CloseSelected() {
  if (!selected_) return false;
  return ::PostMessageW(selected_, WM_CLOSE, 0, 0) != FALSE;
}

LRESULT CALLBACK PinWindows::Process(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  auto* pin = reinterpret_cast<Pin*>(::GetWindowLongPtrW(window, GWLP_USERDATA));
  if (!pin) return ::DefWindowProcW(window, message, wparam, lparam);
  POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
  try {
    switch (message) {
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
      case WM_MOUSEMOVE: {
        const bool over = pin->CloseHit(point);
        if (!pin->hovering || over != pin->over) {
          pin->hovering = true;
          pin->over = over;
          TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window, 0};
          ::TrackMouseEvent(&track);
          pin->Redraw(pin->zoom);
        }
        if (::GetCapture() == window && !pin->pressed) {
          ::ClientToScreen(window, &point);
          ::SetWindowPos(window, nullptr, point.x - pin->drag.x, point.y - pin->drag.y, 0, 0,
                         SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER);
        }
        return 0;
      }
      case WM_MOUSELEAVE:
        pin->hovering = false;
        pin->over = false;
        pin->Redraw(pin->zoom);
        return 0;
      case WM_LBUTTONDOWN:
        pin->owner.selected_ = window;
        pin->drag = point;
        pin->pressed = pin->CloseHit(point);
        ::SetCapture(window);
        if (pin->pressed) pin->Redraw(pin->zoom);
        return 0;
      case WM_LBUTTONUP:
        ::ReleaseCapture();
        if (pin->pressed && pin->CloseHit(point)) {
          ::PostMessageW(window, WM_CLOSE, 0, 0);
        } else if (pin->pressed) {
          pin->pressed = false;
          pin->Redraw(pin->zoom);
        }
        return 0;
      case WM_CONTEXTMENU: {
        std::unique_ptr<std::remove_pointer_t<HMENU>, decltype(&::DestroyMenu)> menu(
            winrt::check_pointer(::CreatePopupMenu()), ::DestroyMenu);
        ::AppendMenuW(menu.get(), MF_STRING, 1, L"复制");
        ::AppendMenuW(menu.get(), MF_STRING, 2, L"重置 100%");
        ::AppendMenuW(menu.get(), MF_STRING, 3, L"关闭");
        const int action = ::TrackPopupMenu(menu.get(), TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                            point.x, point.y, 0, window, nullptr);
        if (!::IsWindow(window)) return 0;
        if (action == 1 && !clipboard::SetImage(pin->png, pin->image)) {
          message_window::Show(L"贴图", L"无法复制图片，请重试。", protocol::kAcknowledgeButton, false);
        }
        if (action == 2) pin->Redraw(1);
        if (action == 3) ::PostMessageW(window, WM_CLOSE, 0, 0);
        return 0;
      }
      case WM_LBUTTONDBLCLK:
        ::PostMessageW(window, WM_CLOSE, 0, 0);
        return 0;
      case WM_MOUSEWHEEL:
        if ((GET_KEYSTATE_WPARAM(wparam) & MK_CONTROL) != 0) {
          pin->owner.selected_ = window;
          pin->Redraw(pin->zoom * (GET_WHEEL_DELTA_WPARAM(wparam) > 0 ? 1.05 : 0.95));
        }
        return 0;
      case WM_NCDESTROY: {
        ::SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        auto& owner = pin->owner;
        if (owner.selected_ == window) owner.selected_ = nullptr;
        owner.pins_.erase(window);
        break;
      }
    }
  } catch (const winrt::hresult_error& error) {
    ::PostMessageW(window, WM_CLOSE, 0, 0);
    message_window::Show(L"贴图", error.message().c_str(), protocol::kAcknowledgeButton, false);
    return 0;
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}
