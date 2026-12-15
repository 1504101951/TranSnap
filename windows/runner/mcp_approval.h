#ifndef RUNNER_MCP_APPROVAL_H_
#define RUNNER_MCP_APPROVAL_H_

#include <windows.h>

#include <functional>
#include <memory>
#include <string>

namespace mcp {

class Approval {
 public:
  Approval(HWND target, const std::wstring& app, const std::wstring& detail, std::function<void(bool)> reply);
  ~Approval();

 private:
  static LRESULT CALLBACK Process(HWND window, UINT message, WPARAM wparam, LPARAM lparam);
  void Finish(bool allowed);

  std::function<void(bool)> reply_;
  std::unique_ptr<std::remove_pointer_t<HFONT>, decltype(&::DeleteObject)> font_{nullptr, ::DeleteObject};
  std::unique_ptr<std::remove_pointer_t<HWND>, decltype(&::DestroyWindow)> window_{nullptr, ::DestroyWindow};
};

}

#endif
