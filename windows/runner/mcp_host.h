#ifndef RUNNER_MCP_HOST_H_
#define RUNNER_MCP_HOST_H_

#include <atomic>

#include "mcp_approval.h"
#include "mcp_preview.h"

class PlatformBridge;

namespace mcp {

class Host {
 public:
  Host(PlatformBridge& bridge, const std::filesystem::path& data);
  ~Host();
  void Configure(const Map& settings, bool dark, uint32_t accent);
  void OnStatus(std::function<void(bool, bool)> notify);
  std::string Helper() const;
  void Stop();

 private:
  std::string Execute(const Request& request, const Cancelled& disconnected, Accessibility& accessibility);
  void UpdateStatus();
  void CaptureStatus(bool active);
  void StartControl(uint64_t serial);
  void Tick(uint64_t serial);

  PlatformBridge& bridge_;
  const std::filesystem::path audit_;
  const std::shared_ptr<char> alive_ = std::make_shared<char>();
  Session session_;
  std::atomic<bool> settings_ready_ = false;
  std::function<void(bool, bool)> notify_;
  std::optional<uint64_t> controlling_;
  uint64_t capture_start_ = 0;
  bool capturing_ = false;
  std::unique_ptr<Approval> approval_;
  Preview preview_;
  std::unique_ptr<PipeServer> server_;
};

}

#endif
