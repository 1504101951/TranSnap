#ifndef RUNNER_VOICE_RECOGNITION_H_
#define RUNNER_VOICE_RECOGNITION_H_

#include <flutter/encodable_value.h>

#include <functional>
#include <memory>
#include <mutex>
#include <span>
#include <string>
#include <vector>

namespace voice {

using Bytes = std::vector<uint8_t>;
using Samples = std::vector<float>;
using Phrase = std::function<void(int64_t, int64_t, std::span<const float>)>;

Bytes Pcm(std::span<const float> samples);

class Segmentation {
 public:
  Segmentation(const std::string& models, Phrase phrase);
  ~Segmentation();
  void Accept(std::span<const float> samples);
  void Finish();

 private:
  struct Detector;
  std::unique_ptr<Detector> detector_;
};

class Recognizer {
 public:
  std::string Decode(const std::string& models, const std::string& language, const Bytes& pcm);
  void Release();

 private:
  struct Engine;
  std::mutex mutex_;
  std::shared_ptr<Engine> engine_;
};

flutter::EncodableList IdentifySpeakers(const std::string& models, const Samples& samples);

}

#endif
