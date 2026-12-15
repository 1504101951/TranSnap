#ifndef RUNNER_MCP_DESKTOP_H_
#define RUNNER_MCP_DESKTOP_H_

#include <windows.h>

#include <functional>
#include <optional>
#include <vector>

#include "mcp_rpc.h"
#include "mcp_session.h"
#include "screen_capture.h"

namespace mcp {

struct Window {
  HWND handle;
  DWORD pid;
  std::wstring file;
  RECT bounds;

  std::string Name() const;
  std::string Title() const;
  bool Current() const;
  bool Protected(const Policy& policy) const;
  uint32_t Id() const;
};

struct Screen {
  Display display;
  SIZE standard;
  SIZE low;
};

struct Location {
  int display;
  RECT area;
  std::string Fields() const;
};

class Desktop {
 public:
  using Plan = std::function<Map(Map)>;

  Desktop(Policy rules, Plan prepare);
  Window Frontmost() const;
  Window At(POINT point) const;
  Window ById(uint32_t id) const;
  std::vector<Window> Find(const std::string& app) const;
  std::vector<Window> Windows() const;
  Window Validate(const Window& old, bool fixed = true) const;
  std::optional<Location> Locate(RECT bounds) const;
  std::string ListApps() const;
  std::string ListDisplays() const;
  std::string ListWindows() const;
  std::string Capture(const Request& request) const;
  std::string Screenshot(const Window* window, int display) const;
  std::vector<std::vector<POINT>> Drag(const Request& request, RECT frame) const;
  POINT Point(const Request& request, RECT frame) const;
  RECT Monitor(int index) const;

  const Policy policy;

 private:
  const Plan prepare_;
  std::vector<Screen> screens_;
  const Screen& GetScreen(int index) const;
  SIZE Reference(RECT frame, bool low) const;
  PixelImage Image(const Window* window, int index) const;
};

}

#endif
