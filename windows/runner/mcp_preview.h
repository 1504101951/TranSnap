#ifndef RUNNER_MCP_PREVIEW_H_
#define RUNNER_MCP_PREVIEW_H_

#include "mcp_control.h"

namespace mcp {

class Preview {
 public:
  explicit Preview(std::function<void()> stop);
  ~Preview();
  void Configure(int frame_rate, bool dark, uint32_t accent);
  void Show(const Window& window, const std::wstring& status, const Strokes& marks, const Policy& policy);
  void Borrow(bool active);
  void Capturing(bool active);
  void Reset();

 private:
  struct Panel;
  std::unique_ptr<Panel> panel_;
};

}

#endif
