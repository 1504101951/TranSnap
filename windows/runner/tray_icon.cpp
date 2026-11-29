#include "tray_icon.h"

#include <flutter_windows.h>
#include <oleacc.h>
#include <shellapi.h>
#include <uxtheme.h>
#include <vsstyle.h>
#include <vssym32.h>

#include <cmath>
#include <string>
#include <utility>
#include <vector>

#include "app_fonts.h"
#include "resource.h"

namespace {

constexpr UINT kIconId = 1;
constexpr double kItemHeight = 28;
constexpr double kSeparatorHeight = 9;
constexpr double kGutter = 32;
constexpr double kTrailing = 24;
constexpr double kCheckSize = 12;
constexpr wchar_t kCheckGlyph[] = L"\uE73E";
constexpr app_fonts::Style kItemStyle{app_fonts::Role::kUi, 13, 400};

double Scale() {
  POINT cursor{};
  ::GetCursorPos(&cursor);
  return FlutterDesktopGetDpiForMonitor(::MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST)) / 96.0;
}

int Physical(double logical, double scale) {
  return static_cast<int>(std::lround(logical * scale));
}

NOTIFYICONDATAW IconData(HWND window) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kIconId;
  return data;
}

}

struct TrayIcon::Item {
  MSAAMENUINFO accessible{};
  std::wstring text;
  UINT command = 0;
  bool checked = false;
};

TrayIcon::TrayIcon(HWND window, Actions actions)
    : window_(window),
      actions_(std::move(actions)),
      taskbar_created_(::RegisterWindowMessageW(L"TaskbarCreated")) {
  Add();
}

TrayIcon::~TrayIcon() {
  NOTIFYICONDATAW data = IconData(window_);
  ::Shell_NotifyIconW(NIM_DELETE, &data);
}

void TrayIcon::Add() {
  NOTIFYICONDATAW data = IconData(window_);
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kCallbackMessage;
  data.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON),
      LR_DEFAULTCOLOR));
  wcscpy_s(data.szTip, L"TranSnap");
  ::Shell_NotifyIconW(NIM_ADD, &data);
  data.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &data);
}

bool TrayIcon::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == taskbar_created_) {
    Add();
    return true;
  }
  if (message == WM_MEASUREITEM) {
    MeasureItem(*reinterpret_cast<MEASUREITEMSTRUCT*>(lparam));
    return true;
  }
  if (message == WM_DRAWITEM) {
    DrawItem(*reinterpret_cast<const DRAWITEMSTRUCT*>(lparam));
    return true;
  }
  if (message != kCallbackMessage) {
    return false;
  }
  UINT event = LOWORD(lparam);
  if (event == WM_CONTEXTMENU || event == NIN_SELECT || event == NIN_KEYSELECT) {
    ShowMenu();
  }
  return true;
}

void TrayIcon::MeasureItem(MEASUREITEMSTRUCT& measured) const {
  const auto* item = reinterpret_cast<const Item*>(measured.itemData);
  double scale = Scale();
  if (item->text.empty()) {
    measured.itemWidth = 0;
    measured.itemHeight = static_cast<UINT>(Physical(kSeparatorHeight, scale));
    return;
  }
  int text = app_fonts::Measure(item->text, kItemStyle, scale, 0).width;
  measured.itemWidth = static_cast<UINT>(Physical(kGutter + kTrailing, scale) + text);
  measured.itemHeight = static_cast<UINT>(Physical(kItemHeight, scale));
}

void TrayIcon::DrawItem(const DRAWITEMSTRUCT& drawn) const {
  const auto* item = reinterpret_cast<const Item*>(drawn.itemData);
  double scale = Scale();
  bool selected = (drawn.itemState & ODS_SELECTED) != 0;
  int state = selected ? MPI_HOT : MPI_NORMAL;
  COLORREF label = ::GetSysColor(selected ? COLOR_HIGHLIGHTTEXT : COLOR_MENUTEXT);
  HTHEME theme = ::OpenThemeData(window_, VSCLASS_MENU);
  RECT bounds = drawn.rcItem;
  if (theme) {
    ::DrawThemeBackground(theme, drawn.hDC, MENU_POPUPBACKGROUND, 0, &bounds, nullptr);
    ::GetThemeColor(theme, MENU_POPUPITEM, state, TMT_TEXTCOLOR, &label);
  } else {
    ::FillRect(drawn.hDC, &bounds, ::GetSysColorBrush(selected ? COLOR_HIGHLIGHT : COLOR_MENU));
  }
  if (item->text.empty()) {
    RECT line = bounds;
    line.top = (bounds.top + bounds.bottom) / 2;
    line.bottom = line.top + 1;
    ::FillRect(drawn.hDC, &line, ::GetSysColorBrush(COLOR_3DLIGHT));
    if (theme) {
      ::CloseThemeData(theme);
    }
    return;
  }
  if (theme) {
    ::DrawThemeBackground(theme, drawn.hDC, MENU_POPUPITEM, state, &bounds, nullptr);
    ::CloseThemeData(theme);
  }
  RECT text = bounds;
  text.left += Physical(kGutter, scale);
  app_fonts::Draw(drawn.hDC, text, item->text, kItemStyle, scale, label,
                  app_fonts::Align::kLeading, false);
  if (!item->checked) {
    return;
  }
  HFONT font = ::CreateFontW(-Physical(kCheckSize, scale), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                             DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                             CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe MDL2 Assets");
  HGDIOBJ previous = ::SelectObject(drawn.hDC, font);
  ::SetBkMode(drawn.hDC, TRANSPARENT);
  ::SetTextColor(drawn.hDC, label);
  RECT check = bounds;
  check.right = check.left + Physical(kGutter, scale);
  ::DrawTextW(drawn.hDC, kCheckGlyph, -1, &check, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
  ::SelectObject(drawn.hDC, previous);
  ::DeleteObject(font);
}

void TrayIcon::ShowMenu() {
  std::vector<Item> items(6);
  items[0].text = L"设置…";
  items[0].command = kOpenSettings;
  items[1].text = L"翻译历史…";
  items[1].command = kOpenHistory;
  items[3].text = L"仅使用快捷键";
  items[3].command = kToggleAutomatic;
  items[3].checked = !actions_.automatic();
  items[5].text = L"退出";
  items[5].command = kQuit;
  HMENU menu = ::CreatePopupMenu();
  for (Item& item : items) {
    bool separator = item.text.empty();
    item.accessible.dwMSAASignature = static_cast<DWORD>(MSAA_MENU_SIG);
    item.accessible.cchWText = static_cast<DWORD>(item.text.size());
    item.accessible.pszWText = item.text.data();
    MENUITEMINFOW info{};
    info.cbSize = sizeof(info);
    info.fMask = MIIM_FTYPE | MIIM_ID | MIIM_DATA | MIIM_STATE;
    info.fType = MFT_OWNERDRAW | (separator ? MFT_SEPARATOR : 0u);
    info.fState = item.checked ? MFS_CHECKED : MFS_UNCHECKED;
    info.wID = item.command;
    info.dwItemData = reinterpret_cast<ULONG_PTR>(&item);
    ::InsertMenuItemW(menu, static_cast<UINT>(::GetMenuItemCount(menu)), TRUE, &info);
  }
  POINT cursor;
  ::GetCursorPos(&cursor);
  ::SetForegroundWindow(window_);
  UINT command = static_cast<UINT>(::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x, cursor.y,
      window_, nullptr));
  ::PostMessageW(window_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  if (command == kOpenSettings) {
    actions_.open_settings();
  } else if (command == kOpenHistory) {
    actions_.open_history();
  } else if (command == kToggleAutomatic) {
    actions_.toggle_automatic();
  } else if (command == kQuit) {
    actions_.quit();
  }
}
