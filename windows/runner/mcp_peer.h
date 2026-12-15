#ifndef RUNNER_MCP_PEER_H_
#define RUNNER_MCP_PEER_H_

#include <cstdint>
#include <filesystem>
#include <string>

namespace mcp {

struct PipePeer {
  std::filesystem::path image;
  std::wstring sid;
  uint32_t session;
};

bool MatchesPipePeer(const PipePeer& expected, const PipePeer& connected);

}

#endif
