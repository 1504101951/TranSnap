#ifndef RUNNER_MCP_SESSION_H_
#define RUNNER_MCP_SESSION_H_

#include <array>
#include <cstdint>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "image_pixels.h"
#include "protocol.h"

namespace mcp {

using ProtectedAreas = std::map<std::pair<uint32_t, uint32_t>, std::array<long, 4>>;

void MaskProtectedAreas(PixelImage& image, const ProtectedAreas& before, const ProtectedAreas& after);

struct Policy {
  std::string mode = protocol::mcp::kModeOff;
  std::set<std::wstring> excluded;

  bool Blocked(const std::wstring& file) const;
  bool CanQuit(const std::wstring& file) const;
};

struct Reference {
  uint64_t snapshot;
  size_t ordinal;
};

Reference ParseReference(const std::string& ref);

struct Chord {
  bool control = false;
  bool shift = false;
  bool alt = false;
  std::string key;
};

protocol::mcp::Route MouseRoute(bool web, bool can_deliver, bool cross_application);
protocol::mcp::Route KeyRoute(const Chord& keys, bool menu);
Chord ParseKeys(const std::string& keys);

class Session {
 public:
  struct Access {
    Policy policy;
    uint64_t serial;
  };

  bool Configure(Policy policy);
  Access Read(uint64_t now);
  bool NeedsApproval(uint64_t serial, const std::wstring& file, uint64_t now);
  void Approve(uint64_t serial, const std::wstring& file, uint64_t now);
  bool Current(uint64_t serial, uint64_t now);
  bool Active(uint64_t now);
  void Stop();

 private:
  void Expire(uint64_t now);
  void Clear();
  std::mutex mutex_;
  Policy policy_;
  uint64_t serial_ = 0;
  uint64_t started_ = 0;
  uint64_t last_ = 0;
  bool active_ = false;
  std::set<std::wstring> approved_;
};

}

#endif
