#include "main_thread.h"

#include <windows.h>
#include <roapi.h>

#include <deque>
#include <map>
#include <mutex>
#include <thread>
#include <utility>

namespace main_thread {
namespace {

constexpr wchar_t kWindowClass[] = L"TranSnapMainThread";
constexpr UINT kRunTask = WM_APP + 1;

std::mutex g_task_lock;
std::deque<std::function<void()>> g_pending;
HWND g_window = nullptr;
UINT_PTR g_next_timer = 1;
std::map<UINT_PTR, std::function<void()>> g_timers;

LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kRunTask) {
    std::function<void()> task;
    {
      std::lock_guard lock(g_task_lock);
      if (window != g_window || g_pending.empty()) return 0;
      task = std::move(g_pending.front());
      g_pending.pop_front();
    }
    task();
    return 0;
  }
  if (message == WM_TIMER) {
    ::KillTimer(window, wparam);
    auto found = g_timers.find(wparam);
    if (found == g_timers.end()) {
      return 0;
    }
    auto task = std::move(found->second);
    g_timers.erase(found);
    task();
    return 0;
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}

}

void Start() {
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = ::GetModuleHandleW(nullptr);
  window_class.lpszClassName = kWindowClass;
  ::RegisterClassW(&window_class);
  const auto window = ::CreateWindowExW(0, kWindowClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
                                          window_class.hInstance, nullptr);
  std::lock_guard lock(g_task_lock);
  g_window = window;
}

void Stop() {
  HWND window;
  std::deque<std::function<void()>> pending;
  {
    std::lock_guard lock(g_task_lock);
    window = std::exchange(g_window, nullptr);
    pending.swap(g_pending);
  }
  g_timers.clear();
  if (window) {
    ::DestroyWindow(window);
  }
}

HWND__* Window() {
  std::lock_guard lock(g_task_lock);
  return g_window;
}

void Background(std::function<void()> task) {
  std::thread([task = std::move(task)]() {
    const auto result = ::RoInitialize(RO_INIT_MULTITHREADED);
    task();
    if (SUCCEEDED(result)) ::RoUninitialize();
  }).detach();
}

void Post(std::function<void()> task) {
  std::lock_guard lock(g_task_lock);
  if (g_window && ::PostMessageW(g_window, kRunTask, 0, 0)) g_pending.push_back(std::move(task));
}

void After(unsigned milliseconds, std::function<void()> task) {
  UINT_PTR timer = g_next_timer++;
  g_timers[timer] = std::move(task);
  ::SetTimer(g_window, timer, milliseconds, nullptr);
}

}
