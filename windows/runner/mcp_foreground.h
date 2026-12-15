#ifndef RUNNER_MCP_FOREGROUND_H_
#define RUNNER_MCP_FOREGROUND_H_

#include "mcp_control.h"

namespace mcp {

class Foreground {
 public:
  explicit Foreground(const Control& control);
  ~Foreground();
  Foreground(const Foreground&) = delete;
  Foreground& operator=(const Foreground&) = delete;

  void Activate(const Window& window);
  void Check();
  void Move(POINT point, const Window& window);
  void Button(bool down, bool right);
  void Scroll(bool horizontal, int amount);
  void Keys(const std::vector<WORD>& keys);

 private:
  const Control& control_;
  uint64_t idle_ = 0;
  HWND previous_ = nullptr;
  HWND active_ = nullptr;
  POINT origin_{};
  bool interrupted_ = false;
  bool moved_ = false;
  DWORD release_ = 0;
};

}

#endif
