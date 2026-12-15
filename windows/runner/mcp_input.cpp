#include "mcp_control.h"

#include <algorithm>
#include <charconv>
#include <cctype>
#include <optional>
#include <set>
#include <stdexcept>
#include <utility>

#include "mcp_foreground.h"
#include "text_encoding.h"

namespace mcp {
namespace {

using namespace protocol::mcp;

const char* Description(Route route) {
  switch (route) {
    case Route::kMenu: return "menu";
    case Route::kAccessibility: return "accessibility";
    case Route::kForeground: return "borrowed foreground";
    case Route::kProcess: return "process delivery";
  }
  throw std::logic_error(kChanged);
}

const wchar_t* Label(Route route) {
  switch (route) {
    case Route::kMenu: return L"菜单";
    case Route::kAccessibility: return L"无障碍";
    case Route::kForeground: return L"借用前台";
    case Route::kProcess: return L"进程投递";
  }
  throw std::logic_error(kChanged);
}

HWND Root(POINT point) {
  return ::GetAncestor(::WindowFromPoint(point), GA_ROOT);
}

bool Owns(const Window& window, HWND child) {
  return child && ::GetAncestor(child, GA_ROOT) == window.handle && window.Current();
}

bool Fits(POINT point) {
  return point.x >= SHRT_MIN && point.x <= SHRT_MAX && point.y >= SHRT_MIN && point.y <= SHRT_MAX;
}

LPARAM Pack(POINT point) {
  if (!Fits(point)) throw std::runtime_error("Point outside the supported Windows message range.");
  return MAKELPARAM(static_cast<WORD>(point.x), static_cast<WORD>(point.y));
}

HWND Child(const Window& window, POINT point) {
  auto target = window.handle;
  for (;;) {
    auto local = point;
    RECT bounds{};
    if (!::GetClientRect(target, &bounds) || !::ScreenToClient(target, &local) ||
        !::PtInRect(&bounds, local) || !Fits(local)) return nullptr;
    auto child = ::ChildWindowFromPointEx(target, local, CWP_SKIPINVISIBLE | CWP_SKIPTRANSPARENT | CWP_SKIPDISABLED);
    if (!child || child == target) return target;
    target = child;
  }
}

void Deliver(HWND target, UINT message, WPARAM value, LPARAM data) {
  DWORD_PTR result = 0;
  if (!::SendMessageTimeoutW(target, message, value, data, SMTO_ABORTIFHUNG | SMTO_ERRORONEXIT, 1000, &result)) {
    throw std::runtime_error("Windows refused delivery or the window stopped responding. Observe before retrying.");
  }
}

struct DeliveredButton {
  const Window& window;
  HWND target;
  bool right;
  LPARAM location = 0;
  bool held = false;

  ~DeliveredButton() {
    if (held && Owns(window, target)) ::PostMessageW(target, right ? WM_RBUTTONUP : WM_LBUTTONUP, 0, location);
  }

  void Send(POINT point, UINT message, bool down) {
    if (!Owns(window, target) || !::ScreenToClient(target, &point)) throw std::runtime_error(kChanged);
    location = Pack(point);
    if (down) held = true;
    Deliver(target, message, down ? (right ? MK_RBUTTON : MK_LBUTTON) : 0, location);
    held = down;
  }
};

WORD VirtualKey(const std::string& key) {
  if (key.size() == 1) {
    const auto c = static_cast<unsigned char>(key[0]);
    if (std::isalnum(c)) return static_cast<WORD>(std::toupper(c));
  }
  if (key.size() >= 2 && key.front() == 'f') {
    int number = 0;
    const auto end = key.data() + key.size();
    const auto result = std::from_chars(key.data() + 1, end, number);
    if (result.ptr == end && result.ec == std::errc{} && number >= 1 && number <= 24) {
      return static_cast<WORD>(VK_F1 + number - 1);
    }
  }
  struct KeyCode {
    const char* name;
    WORD code;
  };
  static constexpr KeyCode names[]{
      {"enter", VK_RETURN}, {"return", VK_RETURN}, {"backspace", VK_BACK}, {"tab", VK_TAB}, {"esc", VK_ESCAPE},
      {"space", VK_SPACE}, {"home", VK_HOME}, {"end", VK_END}, {"pageup", VK_PRIOR}, {"pagedown", VK_NEXT},
      {"left", VK_LEFT}, {"up", VK_UP}, {"right", VK_RIGHT}, {"down", VK_DOWN}, {"insert", VK_INSERT},
      {"del", VK_DELETE}, {"-", VK_OEM_MINUS}, {"=", VK_OEM_PLUS}, {"[", VK_OEM_4}, {"]", VK_OEM_6},
      {"\\", VK_OEM_5}, {";", VK_OEM_1}, {"'", VK_OEM_7}, {",", VK_OEM_COMMA}, {".", VK_OEM_PERIOD},
      {"/", VK_OEM_2}, {"\x60", VK_OEM_3}};
  for (const auto& entry : names) {
    if (key == entry.name) return entry.code;
  }
  throw std::invalid_argument("Unknown key. Use a letter, digit, F1-F24, return, tab or arrow.");
}

std::vector<WORD> Keys(const Chord& chord) {
  std::vector<WORD> keys;
  if (chord.control) keys.push_back(VK_CONTROL);
  if (chord.alt) keys.push_back(VK_MENU);
  if (chord.shift) keys.push_back(VK_SHIFT);
  keys.push_back(VirtualKey(chord.key));
  return keys;
}

void FindCommands(HMENU menu, const std::vector<WORD>& keys, std::set<UINT>& commands, int depth = 0) {
  if (!menu || depth > 16) return;
  const int count = ::GetMenuItemCount(menu);
  for (int index = 0; index < count; ++index) {
    wchar_t label[512]{};
    MENUITEMINFOW item{};
    item.cbSize = sizeof(item);
    item.fMask = MIIM_ID | MIIM_STRING | MIIM_SUBMENU | MIIM_STATE;
    item.dwTypeData = label;
    item.cch = static_cast<UINT>(std::size(label));
    if (!::GetMenuItemInfoW(menu, static_cast<UINT>(index), TRUE, &item)) continue;
    if (item.hSubMenu) {
      FindCommands(item.hSubMenu, keys, commands, depth + 1);
      continue;
    }
    const auto* shortcut = std::wcschr(label, L'\t');
    if (!shortcut) continue;
    try {
      const auto current = ParseKeys(Utf8FromUtf16(shortcut + 1));
      if (Keys(current) != keys) continue;
    } catch (const std::invalid_argument&) {
      continue;
    }
    if (item.fState & (MFS_DISABLED | MFS_GRAYED)) throw std::runtime_error("The matching menu item is disabled.");
    if (item.wID && item.wID <= 0xffff) commands.insert(item.wID);
  }
}

void SendKeys(HWND focus, const std::vector<WORD>& keys, bool alt) {
  std::vector<WORD> held;
  auto post = [focus, alt](WORD key, bool up) {
    const auto scan = ::MapVirtualKeyW(key, MAPVK_VK_TO_VSC_EX);
    DWORD data = 1 | ((scan & 0xff) << 16);
    if (scan & 0xff00) data |= 1UL << 24;
    if (alt && key != VK_MENU) data |= 1UL << 29;
    if (up) data |= 3UL << 30;
    const auto message = alt ? (up ? WM_SYSKEYUP : WM_SYSKEYDOWN) : (up ? WM_KEYUP : WM_KEYDOWN);
    return ::PostMessageW(focus, message, key, static_cast<LPARAM>(data));
  };
  for (const auto key : keys) {
    if (!post(key, false)) break;
    held.push_back(key);
  }
  bool ok = held.size() == keys.size();
  for (auto it = held.rbegin(); it != held.rend(); ++it) {
    if (!post(*it, true)) ok = false;
  }
  if (!ok) throw std::runtime_error("Windows denied key delivery. Check the target before retrying.");
}

Window AppWindow(const Desktop& desktop, const std::string& app) {
  const auto windows = desktop.Find(app);
  if (windows.empty()) throw std::runtime_error("The target application is not running.");
  for (const auto& window : windows) {
    if (window.pid != windows.front().pid) {
      throw std::runtime_error("Several processes match the app. Pass window_id and coordinates instead.");
    }
  }
  return windows.front();
}

std::optional<POINT> Center(const Node& node) {
  RECT bounds{}, visible{};
  if (!node.element || FAILED(node.element->get_CurrentBoundingRectangle(&bounds)) ||
      !::IntersectRect(&visible, &node.window.bounds, &bounds)) return std::nullopt;
  return POINT{visible.left + (visible.right - visible.left) / 2, visible.top + (visible.bottom - visible.top) / 2};
}

Route Click(const Control& control, const Node& node, const std::optional<POINT>& point, bool by_ref,
            bool right, int count) {
  Accessibility::CheckMenuItem(node.element.Get());
  if ((by_ref || node.web) && !right && count == 1 && control.accessibility.Press(node, control.cancelled)) {
    return Route::kAccessibility;
  }
  if (!point) throw std::runtime_error("The element has no clickable position. Expand its root or use coordinates.");
  auto target = Child(node.window, *point);
  const auto route = MouseRoute(node.web, target != nullptr, false);
  if (route == Route::kForeground) {
    Foreground foreground(control);
    foreground.Activate(node.window);
    foreground.Move(*point, node.window);
    for (int i = 0; i < count; ++i) {
      foreground.Button(true, right);
      foreground.Button(false, right);
    }
  } else {
    DeliveredButton mouse{node.window, target, right};
    for (int i = 0; i < count; ++i) {
      control.Check();
      const auto down = right ? WM_RBUTTONDOWN : WM_LBUTTONDOWN;
      const auto twice = right ? WM_RBUTTONDBLCLK : WM_LBUTTONDBLCLK;
      mouse.Send(*point, i && (::GetClassLongPtrW(target, GCL_STYLE) & CS_DBLCLKS) ? twice : down, true);
      mouse.Send(*point, right ? WM_RBUTTONUP : WM_LBUTTONUP, false);
    }
  }
  return route;
}

Route Scroll(const Control& control, const Node& node, POINT point, const std::string& direction, int amount) {
  const bool horizontal = direction == kLeft || direction == kRight;
  const int sign = (direction == kUp || direction == kRight) ? 1 : -1;
  auto target = Child(node.window, point);
  if (!target || !Fits(point)) {
    Foreground foreground(control);
    foreground.Activate(node.window);
    foreground.Move(point, node.window);
    foreground.Scroll(horizontal, sign * amount);
    return Route::kForeground;
  }
  while (amount > 0) {
    control.Check();
    if (!Owns(node.window, target)) throw std::runtime_error(kChanged);
    const auto lines = std::min(amount, SHRT_MAX / WHEEL_DELTA);
    const int delta = sign * lines * WHEEL_DELTA;
    Deliver(target, horizontal ? WM_MOUSEHWHEEL : WM_MOUSEWHEEL, MAKEWPARAM(0, static_cast<WORD>(delta)), Pack(point));
    amount -= lines;
  }
  return Route::kProcess;
}

Route Type(const Control& control, const Node& node, const std::wstring& text) {
  control.Check();
  if (control.accessibility.ReplaceSelection(node, text, control.cancelled)) return Route::kAccessibility;
  control.accessibility.Focus(node);
  const auto focus = control.accessibility.FocusedWindow(node);
  for (wchar_t c : text) {
    control.Check();
    if (!Owns(node.window, focus) || control.accessibility.FocusedWindow(node) != focus) throw std::runtime_error(kChanged);
    Deliver(focus, WM_CHAR, c, 1);
  }
  return Route::kProcess;
}

Route PressKey(const Control& control, const Node& node, const Chord& chord) {
  const auto keys = Keys(chord);
  std::set<UINT> commands;
  const auto& window = node.window;
  if (chord.control) FindCommands(::GetMenu(window.handle), keys, commands);
  if (commands.size() > 1) throw std::runtime_error("Several menu commands use this shortcut. Click the item by ref.");
  const auto route = KeyRoute(chord, !commands.empty());
  control.Check();
  if (route == Route::kMenu) {
    if (!window.Current()) throw std::runtime_error(kChanged);
    Deliver(window.handle, WM_COMMAND, MAKEWPARAM(*commands.begin(), 0), 0);
    return route;
  }
  control.desktop.Validate(window);
  if (route == Route::kForeground) {
    Foreground foreground(control);
    foreground.Activate(window);
    control.accessibility.Focus(node);
    control.accessibility.FocusedWindow(node);
    foreground.Keys(keys);
  } else {
    control.accessibility.Focus(node);
    const auto focus = control.accessibility.FocusedWindow(node);
    if (!Owns(window, focus)) throw std::runtime_error(kChanged);
    SendKeys(focus, keys, chord.alt);
  }
  return route;
}

}

void Control::Check() const {
  if (cancelled()) throw std::runtime_error(kExpired);
}

void Control::Wait(unsigned long milliseconds) const {
  const auto end = ::GetTickCount64() + milliseconds;
  for (;;) {
    Check();
    const auto now = ::GetTickCount64();
    if (now >= end) return;
    ::Sleep(static_cast<DWORD>(std::min<uint64_t>(end - now, 10)));
  }
}

ActionResult Control::Act(const Request& request) const {
  const auto& action = request.action;
  const bool reference = request.Has("ref");
  const bool display_point = request.Has("display_index");
  const bool coordinate = display_point || request.Window();
  std::optional<Chord> chord;
  if (action == kKey) {
    chord = ParseKeys(request.Text("keys"));
    Keys(*chord);
  }
  std::optional<POINT> point;
  Node node{};
  if (reference) {
    node = accessibility.Resolve(desktop, request.Text("ref"));
  } else if (coordinate) {
    if (display_point) {
      point = desktop.Point(request, desktop.Monitor(request.Number("display_index")));
      node.window = desktop.At(*point);
    } else {
      node.window = desktop.ById(request.Window());
      if (!::IsIconic(node.window.handle)) point = desktop.Point(request, node.window.bounds);
    }
  } else {
    node.window = request.Has("app") ? AppWindow(desktop, request.Text("app")) : desktop.Frontmost();
  }
  const auto window = node.window;
  const auto operation = action == kClick ? L"点击" : action == kType ? L"输入文字" : action == kKey ? L"按键" : L"滚动";
  admit(window);
  Check();
  preview(window, operation, {});
  if (action != kKey || !::IsIconic(window.handle)) desktop.Validate(window);
  if (reference) {
    node = accessibility.Resolve(desktop, request.Text("ref"));
    if (node.window.handle != window.handle || node.window.pid != window.pid) throw std::runtime_error(kStale);
    point = Center(node);
    BOOL enabled = FALSE;
    if (FAILED(node.element->get_CurrentIsEnabled(&enabled)) || !enabled) {
      throw std::runtime_error("The referenced element is disabled or unavailable.");
    }
  }
  if (display_point && Root(*point) != window.handle) throw std::runtime_error(kChanged);
  if (coordinate && point && (action == kClick || action == kType)) {
    node = accessibility.Hit(desktop, window, *point, cancelled);
    desktop.Validate(window);
  }
  Check();
  Route route;
  std::string message;
  std::string focus;
  Strokes marks;
  if (action == kClick) {
    route = Click(*this, node, point, reference, request.Text("button") == kRight, request.Number("count", 1));
    message = "Clicked in ";
    if (point) marks.push_back({*point});
  } else if (action == kType) {
    if (coordinate) {
      const auto clicked = Click(*this, node, point, false, false, 1);
      focus = std::string(" (click via ") + Description(clicked) + ")";
      Wait(300);
      desktop.Validate(window);
      node = accessibility.Hit(desktop, window, *point, cancelled);
      marks.push_back({*point});
    }
    const auto text = Utf16FromUtf8(request.Text("text"));
    route = Type(*this, node, text);
    message = "Typed text into ";
  } else if (action == kKey) {
    route = PressKey(*this, node, *chord);
    message = "Pressed " + request.Text("keys") + " in ";
  } else {
    if (!point) throw std::runtime_error("No scrollable location for this element. Use window coordinates.");
    const auto direction = request.Text("direction");
    const auto amount = request.Number("amount", 3);
    route = Scroll(*this, node, *point, direction, amount);
    message = "Scrolled " + direction + " " + std::to_string(amount) + " lines in ";
  }
  Check();
  preview(window, std::wstring(operation) + L" · " + Label(route), marks);
  const auto place = desktop.Locate(window.bounds);
  return {message + window.Name() + " via " + Description(route) + focus + ".",
          request.Number("display_index", place ? place->display : 0),
          request.Window() ? std::optional<Window>(window) : std::nullopt};
}

ActionResult Control::Drag(const Request& request) const {
  std::optional<Window> fixed;
  if (request.Window()) fixed = desktop.Validate(desktop.ById(request.Window()));
  const int display = request.Number("display_index");
  const auto paths = desktop.Drag(request, fixed ? fixed->bounds : desktop.Monitor(display));
  if (paths.empty()) throw std::invalid_argument("Drag requires at least one stroke with a segment.");
  std::map<HWND, Window> targets;
  std::vector<const Window*> apps;
  std::vector<std::vector<const Window*>> mapping;
  std::vector<HWND> recipients;
  bool web = false;
  bool can_deliver = true;
  for (const auto& stroke : paths) {
    if (stroke.size() < 2) throw std::invalid_argument("Each drag stroke requires at least two points.");
    auto& samples = mapping.emplace_back();
    for (const auto point : stroke) {
      Check();
      const auto handle = fixed ? fixed->handle : Root(point);
      if (!targets.count(handle)) {
        const auto target = fixed ? *fixed : desktop.At(point);
        if (handle != target.handle) throw std::runtime_error(kChanged);
        auto& inserted = targets.emplace(handle, target).first->second;
        if (std::none_of(apps.begin(), apps.end(), [&](const auto* app) { return app->pid == inserted.pid; })) {
          apps.push_back(&inserted);
        }
      }
      samples.push_back(&targets.at(handle));
    }
    const auto& first = *samples.front();
    auto child = Child(first, stroke.front());
    recipients.push_back(child);
    can_deliver = can_deliver && child && std::all_of(samples.begin(), samples.end(),
        [&](const auto* item) { return item->handle == first.handle; });
    if (!web) web = accessibility.Hit(desktop, first, stroke.front(), cancelled).web;
    if (!web) web = accessibility.Hit(desktop, *samples.back(), stroke.back(), cancelled).web;
  }
  std::string names;
  for (const auto* app : apps) {
    admit(*app);
    names += (names.empty() ? "" : ", ") + app->Name();
  }
  for (const auto& entry : targets) desktop.Validate(entry.second);
  const auto route = MouseRoute(web, can_deliver, apps.size() > 1);
  const auto delay = static_cast<DWORD>(request.Number("step_delay_ms", 3));
  const auto& final_target = *mapping.back().back();
  const auto status = std::wstring(L"拖拽 · ") + Label(route);
  preview(final_target, status, {});
  if (!fixed) {
    for (size_t i = 0; i < paths.size(); ++i) {
      for (size_t j = 0; j < paths[i].size(); ++j) {
        if (Root(paths[i][j]) != mapping[i][j]->handle) throw std::runtime_error(kChanged);
      }
    }
  }
  if (route == Route::kForeground) {
    Foreground foreground(*this);
    foreground.Activate(*mapping.front().front());
    for (size_t i = 0; i < paths.size(); ++i) {
      const auto& path = paths[i];
      for (size_t j = 0; j < path.size(); ++j) {
        if (j) Wait(delay);
        foreground.Move(path[j], *mapping[i][j]);
        if (!j) foreground.Button(true, false);
      }
      foreground.Button(false, false);
    }
  } else {
    for (size_t i = 0; i < paths.size(); ++i) {
      const auto& path = paths[i];
      const auto& window = *mapping[i].front();
      desktop.Validate(window);
      auto recipient = recipients[i];
      if (recipient != Child(window, path.front())) throw std::runtime_error(kChanged);
      DeliveredButton mouse{window, recipient, false};
      Check();
      mouse.Send(path.front(), WM_LBUTTONDOWN, true);
      for (size_t j = 1; j < path.size(); ++j) {
        Wait(delay);
        mouse.Send(path[j], WM_MOUSEMOVE, true);
      }
      mouse.Send(path.back(), WM_LBUTTONUP, false);
    }
  }
  Check();
  preview(final_target, status, paths);
  return {"Dragged in " + names + " via " + Description(route) + ".", display, fixed};
}

}
