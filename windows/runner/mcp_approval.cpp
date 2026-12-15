#include "mcp_approval.h"

#include <flutter_windows.h>
#include <winrt/base.h>

#include <utility>

#include "screen_capture.h"

namespace mcp {

Approval::Approval(HWND target, const std::wstring& app, const std::wstring& detail, std::function<void(bool)> reply)
    : reply_(std::move(reply)) {
  const auto monitor = ::MonitorFromWindow(target, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO screen{};
  screen.cbSize = sizeof(screen);
  winrt::check_bool(::GetMonitorInfoW(monitor, &screen));
  const auto dpi = FlutterDesktopGetDpiForMonitor(monitor);
  auto px = [dpi](int logical) { return ::MulDiv(logical, static_cast<int>(dpi), 96); };
  WNDCLASSW wc{};
  wc.lpfnWndProc = Process;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.lpszClassName = L"TranSnapMcpApproval";
  wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  wc.hbrBackground = ::GetSysColorBrush(COLOR_BTNFACE);
  ::RegisterClassW(&wc);
  const auto width = px(360);
  const auto left = (screen.rcWork.left + screen.rcWork.right - width) / 2;
  const auto top = screen.rcWork.top + px(48);
  window_.reset(winrt::check_pointer(::CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wc.lpszClassName, L"TranSnap",
      WS_POPUP | WS_BORDER, left, top, width, px(142), nullptr, nullptr, wc.hInstance, nullptr)));
  ::SetWindowLongPtrW(window_.get(), GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  ScreenCapture::Exclude(window_.get());
  NONCLIENTMETRICSW metrics{};
  metrics.cbSize = sizeof(metrics);
  winrt::check_bool(::SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS, sizeof(metrics), &metrics, 0, dpi));
  font_.reset(winrt::check_pointer(::CreateFontIndirectW(&metrics.lfMessageFont)));
  auto child = [&](int id, const std::wstring& text, DWORD style, int x, int y, int w, int h) {
    auto handle = winrt::check_pointer(::CreateWindowExW(
        0, id ? L"BUTTON" : L"STATIC", text.c_str(), WS_CHILD | WS_VISIBLE | style, px(x), px(y), px(w), px(h),
        window_.get(), reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)), wc.hInstance, nullptr));
    ::SendMessageW(handle, WM_SETFONT, reinterpret_cast<WPARAM>(font_.get()), TRUE);
  };
  child(0, L"允许模型操作 " + app + L"？", SS_LEFT | SS_NOPREFIX | SS_ENDELLIPSIS, 16, 16, 328, 24);
  child(0, detail, SS_LEFT | SS_NOPREFIX | SS_PATHELLIPSIS, 16, 46, 328, 40);
  child(IDCANCEL, L"拒绝", BS_PUSHBUTTON, 120, 94, 80, 32);
  child(IDOK, L"本次会话允许", BS_DEFPUSHBUTTON, 208, 94, 136, 32);
  winrt::check_bool(::SetTimer(window_.get(), 1, 30000, nullptr) != 0);
  ::ShowWindow(window_.get(), SW_SHOWNOACTIVATE);
}

Approval::~Approval() {
  ::SetWindowLongPtrW(window_.get(), GWLP_USERDATA, 0);
  Finish(false);
}

void Approval::Finish(bool allowed) {
  if (!reply_) return;
  ::KillTimer(window_.get(), 1);
  ::ShowWindow(window_.get(), SW_HIDE);
  auto resolve = std::move(reply_);
  resolve(allowed);
}

LRESULT CALLBACK Approval::Process(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  auto* approval = reinterpret_cast<Approval*>(::GetWindowLongPtrW(window, GWLP_USERDATA));
  if (approval) {
    if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    if (message == WM_COMMAND && HIWORD(wparam) == BN_CLICKED &&
        (LOWORD(wparam) == IDOK || LOWORD(wparam) == IDCANCEL) &&
        reinterpret_cast<HWND>(lparam) == ::GetDlgItem(window, LOWORD(wparam))) {
      approval->Finish(LOWORD(wparam) == IDOK);
      return 0;
    }
    if (message == WM_CLOSE || message == WM_TIMER) {
      approval->Finish(false);
      return 0;
    }
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}

}
