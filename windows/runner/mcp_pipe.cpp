#include "mcp_pipe.h"

#include <sddl.h>
#include <winrt/base.h>

#include <algorithm>
#include <stdexcept>
#include <thread>
#include <utility>
#include <vector>

#include "channel_work.h"
#include "json_codec.h"
#include "mcp_peer.h"

namespace mcp {
namespace {

using namespace protocol::mcp;
using Path = std::filesystem::path;

winrt::handle Checked(HANDLE handle) {
  if (!handle || handle == INVALID_HANDLE_VALUE) winrt::throw_last_error();
  return winrt::handle(handle);
}

std::wstring Sid(HANDLE process) {
  winrt::handle token;
  winrt::check_bool(::OpenProcessToken(process, TOKEN_QUERY, token.put()));
  DWORD bytes = 0;
  ::GetTokenInformation(token.get(), TokenUser, nullptr, 0, &bytes);
  if (!bytes) winrt::throw_last_error();
  std::vector<uint8_t> data(bytes);
  winrt::check_bool(::GetTokenInformation(token.get(), TokenUser, data.data(), bytes, &bytes));
  wchar_t* sid = nullptr;
  winrt::check_bool(::ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(data.data())->User.Sid, &sid));
  std::unique_ptr<wchar_t, decltype(&::LocalFree)> storage(sid, ::LocalFree);
  return sid;
}

DWORD Session(DWORD process) {
  DWORD session = 0;
  winrt::check_bool(::ProcessIdToSessionId(process, &session));
  return session;
}

Path Image(HANDLE process) {
  std::wstring path(32768, L'\0');
  DWORD length = static_cast<DWORD>(path.size());
  winrt::check_bool(::QueryFullProcessImageNameW(process, 0, path.data(), &length));
  path.resize(length);
  return Path(path);
}

struct Identity {
  const std::wstring sid = Sid(::GetCurrentProcess());
  const DWORD session = Session(::GetCurrentProcessId());
  const std::wstring pipe = kPipePrefix + sid + L"." + std::to_wstring(session);
  const PipePeer peer;

  explicit Identity(bool server)
      : peer{std::filesystem::canonical(Image(::GetCurrentProcess())).parent_path() / (server ? kHelper : kHost),
             sid, session} {
    if (server && !std::filesystem::is_regular_file(peer.image)) throw std::runtime_error(kUntrusted);
  }

  winrt::handle Authenticate(HANDLE channel, bool server) const {
    DWORD pid = 0;
    const BOOL found = server ? ::GetNamedPipeClientProcessId(channel, &pid)
                              : ::GetNamedPipeServerProcessId(channel, &pid);
    if (!found || !pid) throw std::runtime_error(kUntrusted);
    winrt::handle process(::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, pid));
    if (!process || ::WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT) throw std::runtime_error(kUntrusted);
    const PipePeer connected{Image(process.get()), Sid(process.get()), Session(pid)};
    if (!MatchesPipePeer(peer, connected)) throw std::runtime_error(kUntrusted);
    DWORD owner = 0;
    const BOOL alive = server ? ::GetNamedPipeClientProcessId(channel, &owner)
                              : ::GetNamedPipeServerProcessId(channel, &owner);
    if (!alive || owner != pid || ::WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT) {
      throw std::runtime_error(kUntrusted);
    }
    return process;
  }

  winrt::handle Listen() const {
    const std::wstring acl = L"D:P(A;;0x12019b;;;" + sid + L")";
    PSECURITY_DESCRIPTOR descriptor = nullptr;
    winrt::check_bool(::ConvertStringSecurityDescriptorToSecurityDescriptorW(
        acl.c_str(), SDDL_REVISION_1, &descriptor, nullptr));
    std::unique_ptr<void, decltype(&::LocalFree)> release(descriptor, ::LocalFree);
    SECURITY_ATTRIBUTES access{sizeof(access), descriptor, FALSE};
    return Checked(::CreateNamedPipeW(pipe.c_str(),
        PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE | FILE_FLAG_OVERLAPPED,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
        1, 65536, 65536, 1000, &access));
  }
};

struct Channel {
  HANDLE pipe;
  HANDLE stop;
  winrt::handle event = Checked(::CreateEventW(nullptr, TRUE, FALSE, nullptr));

  DWORD Finish(OVERLAPPED& task, DWORD timeout) const {
    const HANDLE events[] = {stop, event.get()};
    if (::WaitForMultipleObjects(2, events, FALSE, timeout) != WAIT_OBJECT_0 + 1) {
      ::CancelIoEx(pipe, &task);
      DWORD transferred = 0;
      ::GetOverlappedResult(pipe, &task, &transferred, TRUE);
      throw std::runtime_error(kExpired);
    }
    DWORD count = 0;
    winrt::check_bool(::GetOverlappedResult(pipe, &task, &count, FALSE));
    return count;
  }

  void Connect() const {
    ::ResetEvent(event.get());
    OVERLAPPED task{};
    task.hEvent = event.get();
    if (::ConnectNamedPipe(pipe, &task)) return;
    const auto error = ::GetLastError();
    if (error == ERROR_PIPE_CONNECTED) return;
    if (error != ERROR_IO_PENDING) winrt::throw_last_error();
    Finish(task, INFINITE);
  }

  void Transfer(void* buffer, size_t length, bool writing, DWORD timeout) const {
    auto* next = static_cast<uint8_t*>(buffer);
    const auto end = ::GetTickCount64() + timeout;
    while (length) {
      if (::WaitForSingleObject(stop, 0) != WAIT_TIMEOUT) throw std::runtime_error(kExpired);
      ::ResetEvent(event.get());
      OVERLAPPED task{};
      task.hEvent = event.get();
      DWORD size = 0;
      const auto chunk = static_cast<DWORD>(std::min<size_t>(length, 65536));
      const BOOL done = writing ? ::WriteFile(pipe, next, chunk, &size, &task)
                                : ::ReadFile(pipe, next, chunk, &size, &task);
      if (!done) {
        if (::GetLastError() != ERROR_IO_PENDING) winrt::throw_last_error();
        const auto now = ::GetTickCount64();
        size = Finish(task, now < end ? static_cast<DWORD>(end - now) : 0);
      }
      if (!size) throw std::runtime_error("The peer closed the MCP connection.");
      next += size;
      length -= size;
    }
  }

  std::string Read(size_t limit, DWORD timeout) const {
    uint32_t size = 0;
    Transfer(&size, sizeof(size), false, timeout);
    if (!size || size > limit) throw std::runtime_error("Invalid MCP message length.");
    std::string message(size, '\0');
    Transfer(message.data(), size, false, 10000);
    if (!::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, message.data(),
                               static_cast<int>(message.size()), nullptr, 0)) {
      throw std::runtime_error("MCP messages must be UTF-8.");
    }
    return message;
  }

  void Send(std::string& message) const {
    if (message.size() > kMaxResponse) throw std::runtime_error("MCP response is too large.");
    uint32_t size = static_cast<uint32_t>(message.size());
    Transfer(&size, sizeof(size), true, 10000);
    Transfer(message.data(), size, true, 10000);
  }
};

}

struct PipeServer::Service {
  Identity identity{true};
  winrt::handle pipe = identity.Listen();
  winrt::handle stop = Checked(::CreateEventW(nullptr, TRUE, FALSE, nullptr));
  std::thread worker;

  explicit Service(Execute execute) : worker([this, execute = std::move(execute)]() mutable {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    while (::WaitForSingleObject(stop.get(), 0) == WAIT_TIMEOUT) {
      try {
        Channel channel{pipe.get(), stop.get()};
        channel.Connect();
        auto process = identity.Authenticate(pipe.get(), true);
        auto cancelled = [&]() {
          return ::WaitForSingleObject(stop.get(), 0) != WAIT_TIMEOUT ||
                 ::WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT ||
                 !::PeekNamedPipe(pipe.get(), nullptr, 0, nullptr, nullptr, nullptr);
        };
        std::string response;
        try {
          const auto incoming = json_codec::Parse(channel.Read(kMaxRequest, 5000));
          if (!incoming || !std::holds_alternative<Map>(*incoming)) throw std::invalid_argument("Invalid MCP request.");
          response = execute(Parse(std::get<Map>(*incoming)), cancelled);
        } catch (...) {
          response = Error(channel_work::Error());
        }
        if (!cancelled()) {
          channel.Send(response);
          uint8_t ack = 0;
          channel.Transfer(&ack, 1, false, 2000);
        }
      } catch (...) {
        if (::WaitForSingleObject(stop.get(), 0) == WAIT_TIMEOUT) {
          ::OutputDebugStringW(L"TranSnap MCP connection refused or disconnected.\n");
        }
      }
      ::DisconnectNamedPipe(pipe.get());
    }
    execute = nullptr;
    winrt::uninit_apartment();
  }) {}

  ~Service() {
    ::SetEvent(stop.get());
    worker.join();
  }
};

PipeServer::PipeServer(Execute execute) : service_(std::make_unique<Service>(std::move(execute))) {}

PipeServer::~PipeServer() = default;

std::filesystem::path PipeServer::Helper() const { return service_->identity.peer.image; }

std::string Forward(const std::string& request, HANDLE stop) {
  try {
    const Identity identity(false);
    const auto timeout = ::GetTickCount64() + 3000;
    while (::WaitForSingleObject(stop, 0) == WAIT_TIMEOUT) {
      const auto raw = ::CreateFileW(identity.pipe.c_str(), GENERIC_READ | FILE_WRITE_DATA,
                                     0, nullptr, OPEN_EXISTING, FILE_FLAG_OVERLAPPED |
                                     SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr);
      if (raw == INVALID_HANDLE_VALUE) {
        const auto code = ::GetLastError();
        if (code == ERROR_FILE_NOT_FOUND) return Error(kNotRunning);
        if (code != ERROR_PIPE_BUSY) return Error(kUntrusted);
        if (::GetTickCount64() >= timeout) return Error("Another MCP request is still running. Retry shortly.");
        ::WaitNamedPipeW(identity.pipe.c_str(), 100);
        continue;
      }
      winrt::handle pipe(raw);
      auto server = identity.Authenticate(raw, false);
      Channel channel{raw, stop};
      auto outgoing = request;
      channel.Send(outgoing);
      auto result = channel.Read(kMaxResponse, 180000);
      uint8_t ack = 1;
      channel.Transfer(&ack, 1, true, 2000);
      return result;
    }
    return Error(kExpired);
  } catch (...) {
    return Error(channel_work::Error());
  }
}

}
