#ifndef RUNNER_LIVE_FRAMES_H_
#define RUNNER_LIVE_FRAMES_H_

#include <condition_variable>
#include <memory>
#include <mutex>
#include <optional>

#include "image_pixels.h"

struct LivePlate {
  int x;
  int y;
  std::shared_ptr<const PixelImage> pixels;

  bool operator==(const LivePlate& other) const {
    return x == other.x && y == other.y && pixels == other.pixels;
  }
};

class LiveFrames {
 public:
  struct Frame {
    int generation;
    PixelImage pixels;
  };

  void Change(int generation);
  void Close();
  int Generation() const;
  bool Submit(int generation, const PixelImage& pixels);
  std::optional<Frame> Next();
  bool Complete(Frame frame, bool recognized);
  void Show(std::vector<LivePlate> plates);
  std::vector<LivePlate> Visible() const;
  static void Composite(PixelImage& canvas, const std::vector<LivePlate>& plates);

 private:
  mutable std::mutex mutex_;
  std::condition_variable ready_;
  int generation_ = 0;
  bool closed_ = false;
  bool recognizing_ = false;
  std::optional<Frame> pending_;
  std::optional<PixelImage> previous_;
  std::vector<LivePlate> plates_;
};

#endif
