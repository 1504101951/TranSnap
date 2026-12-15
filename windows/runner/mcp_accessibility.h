#ifndef RUNNER_MCP_ACCESSIBILITY_H_
#define RUNNER_MCP_ACCESSIBILITY_H_

#include <deque>

#include "mcp_desktop.h"
#include "mcp_pipe.h"
#include "uia_automation.h"

namespace mcp {

using Element = uia::ComPtr<IUIAutomationElement>;

struct Node {
  Window window;
  Element element;
  bool web;
};

class Accessibility {
 public:
  std::string Snapshot(const Desktop& desktop, const Request& request, const Cancelled& cancelled);
  Node Resolve(const Desktop& desktop, const std::string& ref);
  Node Hit(const Desktop& desktop, const Window& window, POINT point, const Cancelled& cancelled);
  static void CheckMenuItem(IUIAutomationElement* element);
  bool Press(const Node& node, const Cancelled& cancelled);
  bool ReplaceSelection(const Node& node, const std::wstring& text, const Cancelled& cancelled);
  void Focus(const Node& node);
  HWND FocusedWindow(const Node& node);

 private:
  struct Tree {
    uint64_t id;
    std::vector<Node> items;
  };

  void Connect();
  std::deque<Tree> trees_;
  uint64_t next_ = 1;
  uia::ComPtr<IUIAutomation> automation_;
  uia::ComPtr<IUIAutomationTreeWalker> walker_;
};

}

#endif
