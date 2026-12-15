#include "message_window.h"

#include <windows.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>

#include "app_fonts.h"
#include "windows_system.h"

namespace message_window {
namespace {

constexpr wchar_t kWindowClass[] = L"TranSnapMessage";
constexpr double kWidth = 360;
constexpr double kPaddingX = 24;
constexpr double kPaddingY = 22;
constexpr double kSpacing = 8;
constexpr double kButtonWidth = 96;
constexpr double kButtonHeight = 28;
constexpr double kButtonRadius = 8;
constexpr int kButtonId = IDOK;
constexpr double kLightAccentLuminance = 160;
constexpr app_fonts::Style kTitleStyle{app_fonts::Role::kTitle, 17, 600};
constexpr app_fonts::Style kMessageStyle{app_fonts::Role::kUi, 13, 400};
constexpr COLORREF kLightSurface = RGB(0xF6, 0xF7, 0xF8);
constexpr COLORREF kDarkSurface = RGB(0x1C, 0x1D, 0x20);
constexpr COLORREF kLightLabel = RGB(0x1C, 0x1C, 0x1E);
constexpr COLORREF kDarkLabel = RGB(0xFF, 0xFF, 0xFF);

struct Dialog {
  std::wstring title;
  std::wstring message;
  std::wstring button;
  bool dark = false;
  double scale = 1;
  int title_height = 0;
  int message_height = 0;
  bool finished = false;

  int Physical(double logical) const { return static_cast<int>(std::lround(logical * scale)); }
};

void PaintBody(HWND window, const Dialog& dialog) {
  PAINTSTRUCT paint{};
  HDC context = ::BeginPaint(window, &paint);
  RECT client{};
  ::GetClientRect(window, &client);
  HBRUSH surface = ::CreateSolidBrush(dialog.dark ? kDarkSurface : kLightSurface);
  ::FillRect(context, &client, surface);
  ::DeleteObject(surface);
  COLORREF label = dialog.dark ? kDarkLabel : kLightLabel;
  int padding_x = dialog.Physical(kPaddingX);
  int padding_y = dialog.Physical(kPaddingY);
  RECT title{padding_x, padding_y, client.right - padding_x, padding_y + dialog.title_height};
  app_fonts::Draw(context, title, dialog.title, kTitleStyle, dialog.scale, label,
                  app_fonts::Align::kLeading, true);
  int top = title.bottom + dialog.Physical(kSpacing);
  RECT message{padding_x, top, client.right - padding_x, top + dialog.message_height};
  app_fonts::Draw(context, message, dialog.message, kMessageStyle, dialog.scale, label,
                  app_fonts::Align::kLeading, true);
  ::EndPaint(window, &paint);
}

void PaintButton(const DRAWITEMSTRUCT& item, const Dialog& dialog) {
  int64_t accent = windows_system::SystemAccent();
  COLORREF fill = RGB((accent >> 16) & 0xFF, (accent >> 8) & 0xFF, accent & 0xFF);
  double luminance = GetRValue(fill) * 0.299 + GetGValue(fill) * 0.587 + GetBValue(fill) * 0.114;
  HBRUSH surface = ::CreateSolidBrush(dialog.dark ? kDarkSurface : kLightSurface);
  ::FillRect(item.hDC, &item.rcItem, surface);
  ::DeleteObject(surface);
  HBRUSH brush = ::CreateSolidBrush(fill);
  HGDIOBJ previous_brush = ::SelectObject(item.hDC, brush);
  HGDIOBJ previous_pen = ::SelectObject(item.hDC, ::GetStockObject(NULL_PEN));
  int diameter = dialog.Physical(kButtonRadius * 2);
  ::RoundRect(item.hDC, item.rcItem.left, item.rcItem.top, item.rcItem.right + 1,
              item.rcItem.bottom + 1, diameter, diameter);
  ::SelectObject(item.hDC, previous_pen);
  ::SelectObject(item.hDC, previous_brush);
  ::DeleteObject(brush);
  app_fonts::Draw(item.hDC, item.rcItem, dialog.button, kMessageStyle, dialog.scale,
                  luminance > kLightAccentLuminance ? kLightLabel : kDarkLabel,
                  app_fonts::Align::kCenter, false);
  if (item.itemState & ODS_FOCUS && !(item.itemState & ODS_NOFOCUSRECT)) {
    RECT focus = item.rcItem;
    ::InflateRect(&focus, -dialog.Physical(3), -dialog.Physical(3));
    ::DrawFocusRect(item.hDC, &focus);
  }
}

LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  auto* dialog = reinterpret_cast<Dialog*>(::GetWindowLongPtrW(window, GWLP_USERDATA));
  if (!dialog) {
    return ::DefWindowProcW(window, message, wparam, lparam);
  }
  switch (message) {
    case WM_PAINT:
      PaintBody(window, *dialog);
      return 0;
    case WM_DRAWITEM:
      PaintButton(*reinterpret_cast<const DRAWITEMSTRUCT*>(lparam), *dialog);
      return TRUE;
    case WM_COMMAND:
      if (LOWORD(wparam) == IDOK || LOWORD(wparam) == IDCANCEL) {
        dialog->finished = true;
      }
      return 0;
    case WM_CLOSE:
      dialog->finished = true;
      return 0;
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}

}

void Show(const std::wstring& title, const std::wstring& message, const std::wstring& button,
          bool dark) {
  HINSTANCE module = ::GetModuleHandleW(nullptr);
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = module;
  window_class.lpszClassName = kWindowClass;
  window_class.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  ::RegisterClassW(&window_class);

  POINT cursor{};
  ::GetCursorPos(&cursor);
  HMONITOR monitor = ::MonitorFromPoint(cursor, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  ::GetMonitorInfoW(monitor, &info);

  Dialog dialog;
  dialog.title = title;
  dialog.message = message;
  dialog.button = button;
  dialog.dark = dark;
  dialog.scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
  int width = dialog.Physical(kWidth);
  int padding_x = dialog.Physical(kPaddingX);
  int padding_y = dialog.Physical(kPaddingY);
  int text_width = width - padding_x * 2;
  dialog.title_height = app_fonts::Measure(title, kTitleStyle, dialog.scale, text_width).height;
  dialog.message_height =
      app_fonts::Measure(message, kMessageStyle, dialog.scale, text_width).height;
  int button_top = padding_y + dialog.title_height + dialog.Physical(kSpacing) +
                   dialog.message_height + padding_y;
  int height = button_top + dialog.Physical(kButtonHeight) + padding_y;

  DWORD style = WS_POPUP | WS_CAPTION | WS_SYSMENU;
  DWORD extended = WS_EX_TOPMOST | WS_EX_DLGMODALFRAME;
  RECT frame{0, 0, width, height};
  ::AdjustWindowRectExForDpi(&frame, style, FALSE, extended,
                             static_cast<UINT>(std::lround(dialog.scale * 96)));
  int frame_width = frame.right - frame.left;
  int frame_height = frame.bottom - frame.top;
  int left = (info.rcWork.left + info.rcWork.right - frame_width) / 2;
  int top = (info.rcWork.top + info.rcWork.bottom - frame_height) / 2;
  HWND window = ::CreateWindowExW(extended, kWindowClass, L"TranSnap", style, left, top, frame_width,
                                  frame_height, nullptr, nullptr, module, nullptr);
  if (!window) {
    return;
  }
  windows_system::SetDarkFrame(window, dark);
  HWND control = ::CreateWindowExW(
      0, L"BUTTON", button.c_str(), WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_OWNERDRAW,
      width - padding_x - dialog.Physical(kButtonWidth), button_top, dialog.Physical(kButtonWidth),
      dialog.Physical(kButtonHeight), window, reinterpret_cast<HMENU>(static_cast<INT_PTR>(kButtonId)),
      module, nullptr);
  ::SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&dialog));
  ::ShowWindow(window, SW_SHOWNORMAL);
  ::SetForegroundWindow(window);
  ::SetFocus(control);
  ::MessageBeep(MB_ICONWARNING);

  MSG event{};
  while (!dialog.finished) {
    BOOL received = ::GetMessageW(&event, nullptr, 0, 0);
    if (received <= 0) {
      ::PostQuitMessage(static_cast<int>(event.wParam));
      break;
    }
    if (event.message == WM_KEYDOWN && event.wParam == VK_RETURN &&
        (event.hwnd == window || event.hwnd == control)) {
      dialog.finished = true;
      continue;
    }
    if (!::IsDialogMessageW(window, &event)) {
      ::TranslateMessage(&event);
      ::DispatchMessageW(&event);
    }
  }
  ::SetWindowLongPtrW(window, GWLP_USERDATA, 0);
  ::DestroyWindow(window);
}

}
