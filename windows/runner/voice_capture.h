#ifndef RUNNER_VOICE_CAPTURE_H_
#define RUNNER_VOICE_CAPTURE_H_

#include <flutter/encodable_value.h>

#include <functional>
#include <memory>
#include <string>

namespace voice {

class Capture {
 public:
  using Event = std::function<void(flutter::EncodableMap)>;
  using Completion = std::function<void(int64_t, const std::string&)>;

  explicit Capture(Event event);
  ~Capture();

  void Request(const std::string& method, const flutter::EncodableMap& args, Completion completion);

 private:
  struct Worker;
  std::unique_ptr<Worker> worker_;
};

}

#endif
