#include "mcp_foreground.h"

#include <stdexcept>

#include "mcp_foreground_cleanup.h"
#include "selection_monitor.h"

namespace mcp {
namespace {

using namespace protocol::mcp;

bool Held() {
  for (int key : {VK_LBUTTON, VK_RBUTTON, VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2, VK_CONTROL, VK_SHIFT,
                  VK_MENU, VK_LWIN, VK_RWIN}) {
    if (::GetAsyncKeyState(key) & 0x8000) return true;
  }
  return false;
}

bool Mouse(DWORD flags, DWORD data = 0, POINT point = {}) {
  INPUT input{};
  input.type = INPUT_MOUSE;
  input.mi.dwFlags = flags;
  input.mi.dwExtraInfo = protocol::kSyntheticEventTag;
  input.mi.mouseData = data;
  if (flags & MOUSEEVENTF_MOVE) {
    const auto x = point.x - ::GetSystemMetrics(SM_XVIRTUALSCREEN);
    const auto y = point.y - ::GetSystemMetrics(SM_YVIRTUALSCREEN);
    const int width = ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
    const int height = ::GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if (x < 0 || x >= width || y < 0 || y >= height) return false;
    input.mi.dwFlags |= MOUSEEVENTF_VIRTUALDESK | MOUSEEVENTF_ABSOLUTE;
    input.mi.dx = static_cast<LONG>((65536LL * x + 32768) / width);
    input.mi.dy = static_cast<LONG>((65536LL * y + 32768) / height);
  }
  return ::SendInput(1, &input, sizeof(INPUT)) == 1;
}

INPUT Key(WORD key, bool up) {
  INPUT input{};
  input.type = INPUT_KEYBOARD;
  input.ki.wVk = key;
  input.ki.dwExtraInfo = protocol::kSyntheticEventTag;
  if (up) input.ki.dwFlags = KEYEVENTF_KEYUP;
  if ((key >= VK_PRIOR && key <= VK_DOWN) || key == VK_INSERT || key == VK_DELETE) {
    input.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
  }
  return input;
}

}

Foreground::Foreground(const Control& control) : control_(control) {
  const auto deadline = ::GetTickCount64() + 10000;
  for (;;) {
    control_.Check();
    const auto input = SelectionMonitor::LastUserInput();
    if (!input) throw std::runtime_error("Keyboard and mouse interruption monitoring is unavailable.");
    if (::GetTickCount64() >= *input + 1000 && !Held()) {
      idle_ = *input;
      break;
    }
    if (::GetTickCount64() >= deadline) throw std::runtime_error(kUserBusy);
    control_.Wait(40);
  }
  previous_ = ::GetForegroundWindow();
  if (!::GetCursorPos(&origin_)) throw std::runtime_error(kChanged);
  control_.borrow(true);
}

Foreground::~Foreground() {
  const auto current = ::GetForegroundWindow();
  const bool interrupted = interrupted_ || control_.cancelled() || SelectionMonitor::LastUserInput() != idle_ ||
                           current != (active_ ? active_ : previous_);
  const auto cleanup = EndForeground(release_, moved_, active_ && previous_ && previous_ != current, interrupted);
  if (cleanup.release) Mouse(cleanup.release);
  if (cleanup.restore_cursor) Mouse(MOUSEEVENTF_MOVE, 0, origin_);
  if (cleanup.restore_focus && ::IsWindow(previous_) && !::IsIconic(previous_) &&
      ::GetForegroundWindow() == active_) ::SetForegroundWindow(previous_);
  control_.borrow(false);
}

void Foreground::Check() {
  control_.Check();
  if (SelectionMonitor::LastUserInput() != idle_) {
    interrupted_ = true;
    throw std::runtime_error(kInterrupted);
  }
  if (::GetForegroundWindow() != (active_ ? active_ : previous_)) {
    interrupted_ = true;
    throw std::runtime_error(kChanged);
  }
}

void Foreground::Activate(const Window& window) {
  control_.desktop.Validate(window);
  Check();
  if (::GetForegroundWindow() != window.handle && !::SetForegroundWindow(window.handle)) {
    throw std::runtime_error("Windows denied foreground activation. Activate the target and retry.");
  }
  active_ = window.handle;
  control_.Wait(50);
  Check();
  control_.desktop.Validate(window);
}

void Foreground::Move(POINT point, const Window& window) {
  Check();
  if (!window.Current() || ::GetAncestor(::WindowFromPoint(point), GA_ROOT) != window.handle) {
    throw std::runtime_error("Another window covers the target. Observe again before retrying.");
  }
  if (!Mouse(MOUSEEVENTF_MOVE, 0, point)) throw std::runtime_error(kChanged);
  moved_ = true;
  Check();
}

void Foreground::Button(bool down, bool right) {
  Check();
  const auto up = right ? MOUSEEVENTF_RIGHTUP : MOUSEEVENTF_LEFTUP;
  if (!Mouse(down ? (right ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_LEFTDOWN) : up)) throw std::runtime_error(kChanged);
  release_ = down ? up : 0;
}

void Foreground::Scroll(bool horizontal, int amount) {
  Check();
  if (!Mouse(horizontal ? MOUSEEVENTF_HWHEEL : MOUSEEVENTF_WHEEL, static_cast<DWORD>(amount * WHEEL_DELTA))) {
    throw std::runtime_error(kChanged);
  }
}

void Foreground::Keys(const std::vector<WORD>& keys) {
  Check();
  if (Held()) {
    interrupted_ = true;
    throw std::runtime_error(kInterrupted);
  }
  std::vector<INPUT> events;
  for (WORD key : keys) events.push_back(Key(key, false));
  for (auto it = keys.rbegin(); it != keys.rend(); ++it) events.push_back(Key(*it, true));
  const auto count = ::SendInput(static_cast<UINT>(events.size()), events.data(), sizeof(INPUT));
  if (count != events.size()) {
    auto pressed = HeldChordKeys(keys.size(), count);
    while (pressed) {
      auto release = Key(keys[--pressed], true);
      ::SendInput(1, &release, sizeof(INPUT));
    }
    throw std::runtime_error("Windows refused part of the keyboard input. Observe before retrying.");
  }
}

}
