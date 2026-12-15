#ifndef RUNNER_MEDIA_FRAMES_H_
#define RUNNER_MEDIA_FRAMES_H_

#include <cstdint>
#include <ostream>
#include <vector>

namespace media_frames {

inline constexpr int kRate = 30;
inline constexpr int64_t kTicks = 10000000;

int64_t Timestamp(int64_t frame);
int FrameAt(int64_t ticks);

struct Range {
  int start;
  int end;
  int Count() const { return end - start; }
  double Duration() const { return static_cast<double>(Count()) / kRate; }
  bool Complete(int frames) const { return start == 0 && end == frames; }
};

struct Animation {
  Range range;
  int fps;
  int width;
  int height;
  int count;

  Animation(Range range, int fps, int source_width, int source_height, int max_width);
  int Source(int index) const;
  int Delay(int index, int units) const;
};

class Apng {
 public:
  Apng(std::ostream& output, int count);
  void Add(const std::vector<uint8_t>& png, int milliseconds);
  void Finish();

 private:
  void Chunk(const char* type, const uint8_t* data, size_t size);
  std::ostream& output_;
  int remaining_;
  uint32_t sequence_ = 0;
  std::vector<uint8_t> header_;
};

}

#endif
