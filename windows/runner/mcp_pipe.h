#ifndef RUNNER_MCP_PIPE_H_
#define RUNNER_MCP_PIPE_H_

#include <windows.h>

#include <filesystem>
#include <functional>
#include <memory>

#include "mcp_rpc.h"

namespace mcp {

using Cancelled = std::function<bool()>;

class PipeServer {
 public:
  using Execute = std::function<std::string(const Request&, const Cancelled&)>;

  explicit PipeServer(Execute execute);
  ~PipeServer();
  std::filesystem::path Helper() const;

 private:
  struct Service;
  std::unique_ptr<Service> service_;
};

std::string Forward(const std::string& request, HANDLE stop);

}

#endif
