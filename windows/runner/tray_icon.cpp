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
#include "layer_canvas.h"
#include "resource.h"
#include "protocol.h"
#include "screen_capture.h"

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

void TrayIcon::SpeechStatus(bool caption, bool recording, bool paused, int seconds) {
  if (caption_ == caption && recording_ == recording && paused_ == paused && elapsed_ == seconds) return;
  caption_ = caption;
  recording_ = recording;
  paused_ = paused;
  elapsed_ = seconds;
  Add(true);
}

void TrayIcon::McpStatus(bool controlling, bool capturing) {
  if (controlling_ == controlling && mcp_capture_ == capturing) return;
  controlling_ = controlling;
  mcp_capture_ = capturing;
  Add(true);
}

void TrayIcon::CaptureStatus(bool active, bool live, int countdown) {
  if (active == active_ && live == live_ && countdown == countdown_) return;
  active_ = active;
  live_ = live;
  countdown_ = countdown;
  Add(true);
}

void TrayIcon::Add(bool modify) {
  NOTIFYICONDATAW data = IconData(window_);
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kCallbackMessage;
  const int size = ::GetSystemMetrics(SM_CXSMICON);
  std::wstring label = L"TranSnap";
  if (recording_) {
    wchar_t time[32]{};
    swprintf_s(time, L" · ● %02d:%02d", elapsed_ / 60, elapsed_ % 60);
    label += time;
    if (paused_) label += L" 已暂停";
  }
  if (controlling_) label += L" · 操控中";
  if (mcp_capture_) label += L" · MCP 采集中";
  if (active_ || controlling_ || mcp_capture_) {
    if (active_) label += live_ ? L" · 实时翻译" : L" · 采集中";
    if (countdown_) label += L" · " + std::to_wstring(countdown_) + L" 秒后开始";
    try {
      LayerCanvas canvas(size, size);
      auto* target = canvas.Begin();
      const float mid = static_cast<float>(size) / 2;
      winrt::com_ptr<ID2D1SolidColorBrush> brush;
      winrt::check_hresult(target->CreateSolidColorBrush(
          D2D1::ColorF(live_ ? 0x007AFF : 0xFF3B30, 1.0f), brush.put()));
      const auto radius = D2D1::Ellipse(D2D1::Point2F(mid, mid), mid, mid);
      if (mcp_capture_) {
        brush->SetColor(D2D1::ColorF(0x007AFF, 1.0f));
        target->FillEllipse(radius, brush.get());
        brush->SetColor(D2D1::ColorF(0xffffff, 1.0f));
        target->DrawRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(mid * 0.35f, mid * 0.55f,
            mid * 1.65f, mid * 1.45f), mid * 0.1f, mid * 0.1f), brush.get(), mid * 0.14f);
        target->DrawEllipse(D2D1::Ellipse(radius.point, mid * 0.27f, mid * 0.27f), brush.get(), mid * 0.13f);
      } else if (controlling_) {
        brush->SetColor(D2D1::ColorF(0xff9500, 1.0f));
        target->FillEllipse(radius, brush.get());
        brush->SetColor(D2D1::ColorF(0x101010, 1.0f));
        auto line = [&](float x, float y, float u, float v) {
          target->DrawLine(D2D1::Point2F(x * mid, y * mid), D2D1::Point2F(u * mid, v * mid),
                           brush.get(), mid * 0.14f);
        };
        line(0.73f, 0.72f, 1.28f, 1.66f);
        line(0.73f, 0.72f, 0.77f, 1.46f);
        line(0.73f, 0.72f, 1.43f, 1.09f);
        line(0.66f, 0.48f, 0.63f, 0.25f);
        line(0.49f, 0.68f, 0.26f, 0.64f);
        line(0.95f, 0.56f, 1.12f, 0.36f);
      } else {
        target->FillEllipse(radius, brush.get());
      }
      canvas.Finish();
      if (countdown_ && !controlling_ && !mcp_capture_) {
        canvas.Label(std::to_wstring(countdown_), {2, 2, size - 2, size - 2},
                     static_cast<double>(size) / 18, RGB(255, 255, 255), false);
      }
      data.hIcon = canvas.Icon(false);
    } catch (const winrt::hresult_error& error) {
      ::OutputDebugStringW(error.message().c_str());
    }
  }
  if (!data.hIcon) data.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, size, size, LR_DEFAULTCOLOR));
  wcscpy_s(data.szTip, label.c_str());
  ::Shell_NotifyIconW(modify ? NIM_MODIFY : NIM_ADD, &data);
  if (data.hIcon) ::DestroyIcon(data.hIcon);
  if (modify) return;
  data.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &data);
}

bool TrayIcon::HandleMessage(UINT message, WPARAM, LPARAM lparam) {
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
  const auto displays = Displays();
  std::vector<Item> items;
  auto add = [&](std::wstring title = {}, UINT id = 0, bool checked = false) {
    items.push_back(Item{{}, std::move(title), id, checked});
  };
  if (controlling_) {
    add(L"停止操控", kStopControl);
    add();
  }
  add(L"设置", kOpenSettings);
  add(L"历史记录", kOpenHistory);
  add(L"仅使用快捷键", kToggleAutomatic, !actions_.automatic());
  add();
  if (active_) add(live_ ? L"停止实时翻译" : L"停止采集", kStopCapture);
  add(L"区域截图", kRegion);
  add(L"截取显示器", kMonitor);
  add(L"打开图片", kOpenImage);
  add(L"从剪贴板打开图片", kOpenClipboard);
  add();
  add(L"翻译文档…", kDocument);
  add(L"实时字幕", kCaption, caption_);
  add(recording_ ? L"结束录音" : L"开始录音", kMeeting);
  if (recording_) {
    add(paused_ ? L"继续录音" : L"暂停录音", kPause);
    add(L"放弃录音", kDiscard);
  } else {
    add(L"录音来源", kSource);
  }
  add();
  add(L"检查更新", kCheckForUpdates);
  add(L"退出", kQuit);
  HMENU menu = ::CreatePopupMenu();
  HMENU monitors = ::CreatePopupMenu();
  for (size_t i = 0; i < displays.size(); ++i) {
    const auto& bounds = displays[i].bounds;
    const auto label = L"显示器 " + std::to_wstring(i + 1) + L"  " +
        std::to_wstring(bounds.right - bounds.left) + L" × " + std::to_wstring(bounds.bottom - bounds.top);
    ::AppendMenuW(monitors, MF_STRING, kMonitor + 1 + i, label.c_str());
  }
  HMENU sources = nullptr;
  if (!recording_) {
    sources = ::CreatePopupMenu();
    const auto value = actions_.meeting_source();
    const auto option = [&](const char* key, UINT command, const wchar_t* label) {
      ::AppendMenuW(sources, MF_STRING | (value == key ? MF_CHECKED : MF_UNCHECKED), command, label);
    };
    option(protocol::kSpeechBoth, kBoth, L"麦克风与系统声音");
    option(protocol::kSpeechMicrophone, kMic, L"仅麦克风");
    option(protocol::kSpeechSystem, kSystem, L"仅系统声音");
  }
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
    if (item.command == kMonitor || item.command == kSource) {
      info.fMask |= MIIM_SUBMENU;
      info.hSubMenu = item.command == kMonitor ? monitors : sources;
    }
    info.wID = item.command;
    info.dwItemData = reinterpret_cast<ULONG_PTR>(&item);
    ::InsertMenuItemW(menu, static_cast<UINT>(::GetMenuItemCount(menu)), TRUE, &info);
  }
  POINT cursor;
  ::GetCursorPos(&cursor);
  const auto previous = ::GetForegroundWindow();
  ::SetForegroundWindow(window_);
  UINT command = static_cast<UINT>(::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x, cursor.y,
      window_, nullptr));
  ::PostMessageW(window_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  if (::IsWindow(previous) && ::GetForegroundWindow() == window_) ::SetForegroundWindow(previous);
  if (command == kRegion) {
    actions_.screenshot(nullptr);
  } else if (command > kMonitor && command - kMonitor <= displays.size()) {
    actions_.screenshot(displays[command - kMonitor - 1].handle);
  } else if (command == kOpenImage || command == kOpenClipboard) {
    actions_.open_image(command == kOpenClipboard);
  } else if (command == kDocument) {
    actions_.document();
  } else if (command == kCaption) {
    actions_.speech(protocol::kSpeechCaptions, {});
  } else if (command == kMeeting) {
    actions_.speech(protocol::kSpeechMeeting, {});
  } else if (command == kPause) {
    actions_.speech(protocol::kSpeechPause, {});
  } else if (command == kDiscard) {
    actions_.speech(protocol::kSpeechDiscard, {});
  } else if (command == kBoth || command == kMic || command == kSystem) {
    actions_.speech(protocol::kSpeechSource, command == kBoth ? protocol::kSpeechBoth :
                    command == kMic ? protocol::kSpeechMicrophone : protocol::kSpeechSystem);
  } else if (command == kOpenSettings) {
    actions_.open_settings();
  } else if (command == kOpenHistory) {
    actions_.open_history();
  } else if (command == kToggleAutomatic) {
    actions_.toggle_automatic();
  } else if (command == kStopCapture) {
    actions_.stop_capture();
  } else if (command == kStopControl) {
    actions_.stop_control();
  } else if (command == kCheckForUpdates) {
    actions_.check_for_updates();
  } else if (command == kQuit) {
    actions_.quit();
  }
}
