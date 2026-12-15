#ifndef RUNNER_CAPTURE_RUN_H_
#define RUNNER_CAPTURE_RUN_H_

#include <atomic>
#include <functional>
#include <optional>

#include "capture_effects.h"
#include "live_frames.h"
#include "ocr.h"
#include "video_io.h"

struct CaptureResult {
  std::shared_ptr<video_io::Recording> movie;
  std::shared_ptr<PixelImage> image;
  std::shared_ptr<const std::vector<uint8_t>> png;
  int frames = 0;
  std::string warning;
};

class CaptureRun {
 public:
  explicit CaptureRun(CaptureTarget settings);
  using Started = std::function<void(std::vector<CaptureSurface>)>;
  CaptureResult Execute(const std::string& id, const Started& started,
                        const ScrollCapture::Analyze& analyze, const std::function<void(ScrollUpdate)>& update);
  void Pause(bool value);
  double Elapsed() const;
  bool Mouse(UINT message, POINT point);

  const CaptureTarget target;
  const std::unique_ptr<LiveFrames> live;
  std::optional<ocr::Recognizer> recognizer;
  std::atomic_bool cancel = false;
  std::atomic_bool stop = false;
  std::atomic_bool paused = false;
  std::atomic_int frames = 0;
  std::atomic_uint scroll_revision = 0;

 private:
  std::unique_ptr<ClickEffects> clicks_;
  std::atomic_bool automatic_;
  std::atomic_bool resume_ = false;
};

#endif
