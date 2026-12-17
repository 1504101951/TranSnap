#ifndef RUNNER_MEETING_AUDIO_H_
#define RUNNER_MEETING_AUDIO_H_

#include <array>
#include <filesystem>
#include <functional>
#include <memory>
#include <span>

#include "voice_recognition.h"

namespace voice {

class SpeechRate {
 public:
  Samples Convert(std::span<const int16_t> input, size_t stride = 1);

 private:
  static constexpr size_t kTaps = 49;
  std::array<float, kTaps> delay_{};
  size_t index_ = 0;
  int phase_ = 0;
};

class MeetingAudio {
 public:
  MeetingAudio(const std::filesystem::path& path, uint32_t channels);
  ~MeetingAudio();
  void Write(std::span<const int16_t> frames);
  void Finish();

  static void Read(const std::filesystem::path& path, int channel, int64_t start, int64_t end,
                   const std::function<void(const Samples&)>& receive);

 private:
  struct Encoder;
  std::unique_ptr<Encoder> encoder_;
};

}

#endif
