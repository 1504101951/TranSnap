#ifndef RUNNER_MCP_CONTROL_H_
#define RUNNER_MCP_CONTROL_H_

#include "mcp_accessibility.h"

namespace mcp {

using Strokes = std::vector<std::vector<POINT>>;

struct ActionResult {
  std::string message;
  int display;
  std::optional<Window> window;
};

struct Control {
  const Desktop& desktop;
  Accessibility& accessibility;
  Cancelled cancelled;
  std::function<void(const Window&)> admit;
  std::function<void(const Window&, const std::wstring&, const Strokes&)> preview;
  std::function<void(bool)> borrow;

  void Check() const;
  void Wait(unsigned long milliseconds) const;
  ActionResult App(const Request& request) const;
  ActionResult Act(const Request& request) const;
  ActionResult Drag(const Request& request) const;
};

}

#endif
