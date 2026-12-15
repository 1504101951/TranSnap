#include "mcp_host.h"

#include <chrono>
#include <future>
#include <stdexcept>
#include <utility>

#include "channel_values.h"
#include "channel_work.h"
#include "main_thread.h"
#include "platform_bridge.h"
#include "screen_capture.h"
#include "text_encoding.h"

namespace mcp {
namespace {

using namespace protocol::mcp;
using channel_values::Get;

template <typename T, typename Start>
T OnMain(std::weak_ptr<char> alive, const Cancelled& cancelled, Start start, DWORD timeout = 5000) {
  auto result = std::make_shared<std::promise<T>>();
  auto future = result->get_future();
  std::weak_ptr<std::promise<T>> pending = result;
  main_thread::Post([alive, pending, start = std::move(start)]() {
    const auto promise = pending.lock();
    if (!promise || alive.expired()) return;
    try {
      start([pending](T value) {
        if (auto answer = pending.lock()) answer->set_value(std::move(value));
      });
    } catch (...) {
      promise->set_exception(std::current_exception());
    }
  });
  const auto end = ::GetTickCount64() + timeout;
  while (future.wait_for(std::chrono::milliseconds(10)) != std::future_status::ready) {
    if (cancelled()) throw std::runtime_error(kExpired);
    if (::GetTickCount64() >= end) throw std::runtime_error("TranSnap did not respond in time.");
  }
  if (cancelled()) throw std::runtime_error(kExpired);
  return future.get();
}

std::wstring Detail(const Request& request, const Window& target) {
  if (request.action == kOpen) return L"打开应用：" + target.file;
  if (request.action == kQuit) return L"优雅退出应用：" + target.file;
  const auto action = request.action == kClick ? L"点击" : request.action == kType ? L"输入文字" :
                      request.action == kKey ? L"按键" : request.action == kScroll ? L"滚动" : L"拖拽";
  std::wstring location;
  if (request.Has("ref")) location = Utf16FromUtf8(request.Text("ref"));
  else if (request.Has("x")) {
    location = L"(" + std::to_wstring(request.Number("x")) + L", " + std::to_wstring(request.Number("y")) + L")";
  } else location = request.tool == kDrag ? L"路径" : L"焦点元素";
  return std::wstring(action) + L"：" + location + L" · " + Utf16FromUtf8(Cell(target.Title()));
}

void Audit(const std::filesystem::path& path, const std::string& action, const Window& target, bool allowed) {
  std::filesystem::create_directories(path.parent_path());
  SYSTEMTIME time{};
  ::GetSystemTime(&time);
  char timestamp[32]{};
  ::sprintf_s(timestamp, "%04u-%02u-%02uT%02u:%02u:%02uZ", static_cast<unsigned>(time.wYear),
              static_cast<unsigned>(time.wMonth), static_cast<unsigned>(time.wDay),
              static_cast<unsigned>(time.wHour), static_cast<unsigned>(time.wMinute), static_cast<unsigned>(time.wSecond));
  const auto record = std::string(timestamp) + "\t" + action + (allowed ? "\tallowed\t" : "\tdenied\t") +
                      Cell(Utf8FromUtf16(target.file.c_str())) + "\t" + std::to_string(target.Id()) + "\r\n";
  winrt::handle log(::CreateFileW(path.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ, nullptr, OPEN_ALWAYS,
                                 FILE_ATTRIBUTE_NORMAL, nullptr));
  DWORD written = 0;
  if (!log || !::WriteFile(log.get(), record.data(), static_cast<DWORD>(record.size()), &written, nullptr) ||
      written != record.size()) throw std::runtime_error("Could not append to control.log. Control action cancelled.");
}

}

Host::Host(PlatformBridge& bridge, const std::filesystem::path& data)
    : bridge_(bridge), audit_(data / protocol::kControlLogFile), preview_([this]() { Stop(); }) {
  server_ = std::make_unique<PipeServer>(
      [this, access = std::make_shared<Accessibility>()](const Request& request, const Cancelled& disconnected) {
        return Execute(request, disconnected, *access);
      });
}

Host::~Host() {
  notify_ = nullptr;
  Stop();
  server_.reset();
}

void Host::Configure(const Map& settings, bool dark, uint32_t accent) {
  Policy policy;
  policy.mode = Get<std::string>(settings, protocol::kMcpControlModeKey).value_or(kModeOff);
  const auto& apps = channel_values::Arguments(channel_values::Find(settings, protocol::kExcludedAppsKey));
  for (const auto& pair : apps) {
    if (const auto* id = std::get_if<std::string>(&pair.first)) policy.excluded.insert(FoldWindowsName(Utf16FromUtf8(*id)));
  }
  if (session_.Configure(std::move(policy))) {
    controlling_.reset();
    approval_.reset();
    preview_.Reset();
    UpdateStatus();
  }
  const auto rate = Get<int>(settings, protocol::kMcpPreviewRateKey).value_or(10);
  preview_.Configure(rate == 5 || rate == 15 || rate == 30 ? rate : 10, dark, accent);
  settings_ready_ = true;
}

void Host::OnStatus(std::function<void(bool, bool)> notify) {
  notify_ = std::move(notify);
  UpdateStatus();
}

std::string Host::Helper() const { return Utf8FromUtf16(server_->Helper().c_str()); }

void Host::Stop() {
  session_.Stop();
  controlling_.reset();
  approval_.reset();
  preview_.Reset();
  UpdateStatus();
}

void Host::UpdateStatus() {
  if (notify_) notify_(controlling_.has_value(), capturing_ || ::GetTickCount64() < capture_start_);
}

void Host::CaptureStatus(bool active) {
  preview_.Capturing(active);
  capturing_ = active;
  const auto now = ::GetTickCount64();
  if (active) capture_start_ = now + 1000;
  else if (capture_start_ > now) {
    main_thread::After(static_cast<unsigned>(capture_start_ - now), [this, alive = std::weak_ptr<char>(alive_)]() {
      if (!alive.expired()) UpdateStatus();
    });
  }
  UpdateStatus();
}

void Host::StartControl(uint64_t serial) {
  if (!session_.Current(serial, ::GetTickCount64())) throw std::runtime_error(kExpired);
  if (controlling_ == serial) return;
  preview_.Reset();
  controlling_ = serial;
  Tick(serial);
  UpdateStatus();
}

void Host::Tick(uint64_t serial) {
  if (controlling_ != serial) return;
  if (!session_.Active(::GetTickCount64())) {
    controlling_.reset();
    approval_.reset();
    preview_.Reset();
    UpdateStatus();
    return;
  }
  main_thread::After(1000, [this, alive = std::weak_ptr<char>(alive_), serial]() {
    if (!alive.expired()) Tick(serial);
  });
}

std::string Host::Execute(const Request& request, const Cancelled& disconnected, Accessibility& accessibility) {
  if (!settings_ready_) throw std::runtime_error("TranSnap settings are unavailable.");
  const auto access = session_.Read(::GetTickCount64());
  const auto serial = access.serial;
  if (request.Control() && access.policy.mode == kModeOff) throw std::runtime_error(kDisabled);
  const Cancelled cancelled = [&]() {
    return disconnected() || !session_.Current(serial, ::GetTickCount64());
  };
  std::weak_ptr<char> alive = alive_;
  const Desktop desktop(access.policy, [&](Map input) {
    auto plan = OnMain<Map>(alive, cancelled, [this, input = std::move(input)](auto reply) {
      bridge_.RequestApplication(protocol::kPrepareMcpGeometry, V(input), [reply](const V* value) {
        reply(channel_values::Arguments(value));
      });
    });
    if (plan.empty()) throw std::runtime_error("The TranSnap application is not ready. Retry shortly.");
    if (const auto error = Get<std::string>(plan, "error")) throw std::invalid_argument(*error);
    return plan;
  });
  auto capture = [&](auto read) {
    RequireScreenCaptureSupport();
    auto finish = [this, alive]() {
      if (!alive.expired()) CaptureStatus(false);
    };
    try {
      OnMain<bool>(alive, cancelled, [this](auto reply) {
        CaptureStatus(true);
        reply(true);
      });
      auto output = read();
      main_thread::Post(finish);
      return output;
    } catch (...) {
      main_thread::Post(finish);
      throw;
    }
  };
  auto read_only = [&]() -> std::string {
    if (request.tool == kCapture) return capture([&]() { return desktop.Capture(request); });
    if (request.tool == kSnapshot) return accessibility.Snapshot(desktop, request, cancelled);
    if (request.action == kList) return desktop.ListApps();
    if (request.action == kDisplays) return desktop.ListDisplays();
    if (request.action == kWindows) return desktop.ListWindows();
    throw std::invalid_argument("Unknown MCP action.");
  };
  if (!request.Control()) {
    auto response = read_only();
    if (cancelled()) throw std::runtime_error(kExpired);
    return response;
  }
  auto admit = [&](const Window& target) {
    if (cancelled()) throw std::runtime_error(kExpired);
    const bool ask = session_.NeedsApproval(serial, target.file, ::GetTickCount64());
    auto dismiss = [this, alive, serial]() {
      if (!alive.expired() && controlling_ == serial) approval_.reset();
    };
    bool allowed;
    try {
      allowed = OnMain<bool>(alive, cancelled, [this, serial, ask, target, detail = Detail(request, target)](auto reply) {
        StartControl(serial);
        if (!ask) return reply(true);
        approval_ = std::make_unique<Approval>(target.handle, Utf16FromUtf8(target.Name()), detail, reply);
      }, 31000);
    } catch (...) {
      main_thread::Post(dismiss);
      throw;
    }
    main_thread::Post(dismiss);
    Audit(audit_, request.tool == kDrag ? kDrag : request.action, target, allowed);
    if (!allowed) throw std::runtime_error("The user denied control of this application.");
    if (ask) session_.Approve(serial, target.file, ::GetTickCount64());
    if (cancelled()) throw std::runtime_error(kExpired);
  };
  auto show = [&](const Window& window, const std::wstring& status, const Strokes& marks) {
    OnMain<bool>(alive, cancelled, [this, serial, window, status, marks, policy = access.policy](auto reply) {
      if (controlling_ != serial) throw std::runtime_error(kExpired);
      preview_.Show(window, status, marks, policy);
      reply(true);
    });
  };
  auto borrow = [&](bool active) {
    auto restore = [this, alive, serial]() {
      if (!alive.expired() && controlling_ == serial) preview_.Borrow(false);
    };
    if (!active) return main_thread::Post(restore);
    try {
      OnMain<bool>(alive, cancelled, [this, serial](auto reply) {
        if (controlling_ != serial) throw std::runtime_error(kExpired);
        preview_.Borrow(true);
        reply(true);
      });
    } catch (...) {
      main_thread::Post(restore);
      throw;
    }
  };
  Control control{desktop, accessibility, cancelled, admit, show, borrow};
  auto result = request.tool == kApp ? control.App(request) :
                request.tool == kDrag ? control.Drag(request) : control.Act(request);
  control.Check();
  if (!request.Flag("return_screenshot")) return Result(result.message);
  control.Wait(300);
  std::string png;
  try {
    png = capture([&]() { return desktop.Screenshot(result.window ? &*result.window : nullptr, result.display); });
  } catch (...) {
    result.message += " Screenshot unavailable: " + channel_work::Error();
  }
  control.Check();
  return Result(result.message, png);
}

}
