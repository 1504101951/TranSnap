#ifndef RUNNER_CHANNEL_WORK_H_
#define RUNNER_CHANNEL_WORK_H_

#include <flutter/encodable_value.h>
#include <flutter/method_result.h>
#include <winrt/base.h>

#include <cstdio>
#include <exception>
#include <functional>
#include <memory>
#include <string>

#include "main_thread.h"
#include "text_encoding.h"

namespace channel_work {

using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Reply = std::shared_ptr<Result>;

inline std::string Error(const winrt::hresult_error& error) {
  char code[20]{};
  std::snprintf(code, sizeof(code), "HRESULT 0x%08X", static_cast<unsigned>(error.code().value));
  const auto message = Utf8FromUtf16(error.message().c_str());
  return message.empty() ? std::string(code) : message + " (" + code + ")";
}

inline std::string Error() {
  try {
    throw;
  } catch (const winrt::hresult_error& error) {
    return Error(error);
  } catch (const std::exception& error) {
    return error.what();
  }
}

template <typename Work, typename Complete>
void Run(std::unique_ptr<Result> result, const char* code, Work work, Complete complete) {
  main_thread::Background([reply = Reply(std::move(result)), code, work = std::move(work),
                           complete = std::move(complete)]() mutable {
    try {
      auto value = std::make_shared<decltype(work())>(work());
      main_thread::Post([reply, code, value, complete = std::move(complete)]() mutable {
        try {
          complete(std::move(*value), reply);
        } catch (...) {
          reply->Error(code, Error());
        }
      });
    } catch (...) {
      main_thread::Post([reply, code, message = Error()]() { reply->Error(code, message); });
    }
  });
}

inline void Success(Value value, const Reply& reply) {
  reply->Success(value);
}

}

#endif
