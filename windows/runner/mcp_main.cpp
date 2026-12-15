#include <fcntl.h>
#include <io.h>
#include <windows.h>
#include <winrt/base.h>

#include <atomic>
#include <iostream>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#include "mcp_pipe.h"

namespace {

void Emit(const std::string& data) {
  static std::mutex output;
  std::lock_guard lock(output);
  std::cout << data << '\n' << std::flush;
}

struct Call {
  winrt::handle stop{winrt::check_pointer(::CreateEventW(nullptr, TRUE, FALSE, nullptr))};
  std::atomic_bool done = false;
  std::thread worker;

  explicit Call(mcp::Dispatch request) : worker([this, request = std::move(request)]() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    auto result = mcp::Forward(request.data, stop.get());
    if (::WaitForSingleObject(stop.get(), 0) == WAIT_TIMEOUT) Emit(mcp::Reply(request.id, result));
    winrt::uninit_apartment();
    done = true;
  }) {}

  ~Call() {
    ::SetEvent(stop.get());
    worker.join();
  }
};

bool ReadLine(std::string& line) {
  line.clear();
  char c = 0;
  while (std::cin.get(c)) {
    if (c == '\n') return true;
    if (line.size() <= mcp::kMaxRequest) line.push_back(c);
  }
  return !line.empty();
}

}

int main() {
  ::_setmode(::_fileno(stdin), _O_BINARY);
  ::_setmode(::_fileno(stdout), _O_BINARY);
  std::ios::sync_with_stdio(false);
  std::cin.tie(nullptr);
  std::map<std::string, std::unique_ptr<Call>> pending;
  std::string line;
  while (ReadLine(line)) {
    if (line.empty() || line == "\r") continue;
    if (!::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, line.data(),
                               static_cast<int>(line.size()), nullptr, 0)) line.clear();
    auto request = mcp::Receive(line, FLUTTER_VERSION);
    std::erase_if(pending, [](const auto& pair) { return pair.second->done.load(); });
    switch (request.kind) {
      case mcp::Dispatch::Kind::kReply:
        Emit(request.data);
        break;
      case mcp::Dispatch::Kind::kCall: {
        const auto key = request.id;
        if (pending.contains(key) || pending.size() >= 16) {
          Emit(mcp::Reply(key, mcp::Error("Duplicate request id or too many outstanding calls.")));
          break;
        }
        pending.emplace(key, std::make_unique<Call>(std::move(request)));
        break;
      }
      case mcp::Dispatch::Kind::kCancel:
        pending.erase(request.id);
        break;
      case mcp::Dispatch::Kind::kIgnore:
        break;
    }
  }
  for (auto& [id, call] : pending) ::SetEvent(call->stop.get());
  return EXIT_SUCCESS;
}
