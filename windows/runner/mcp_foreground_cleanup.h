#ifndef RUNNER_MCP_FOREGROUND_CLEANUP_H_
#define RUNNER_MCP_FOREGROUND_CLEANUP_H_

#include <algorithm>
#include <cstddef>

namespace mcp {

constexpr std::size_t HeldChordKeys(std::size_t chord_size, std::size_t sent) {
  return std::min(sent, 2 * chord_size - sent);
}

struct ForegroundCleanup {
  unsigned long release;
  bool restore_cursor;
  bool restore_focus;
};

constexpr ForegroundCleanup EndForeground(unsigned long held_button, bool moved, bool borrowed_focus,
                                          bool interrupted) {
  return {held_button, moved && !interrupted, borrowed_focus && !interrupted};
}

}

#endif
