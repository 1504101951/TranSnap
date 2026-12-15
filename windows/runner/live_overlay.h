#ifndef RUNNER_LIVE_OVERLAY_H_
#define RUNNER_LIVE_OVERLAY_H_

#include "capture_target.h"
#include "layer_canvas.h"
#include "live_frames.h"

class LiveOverlay {
 public:
  LiveOverlay(const std::vector<CaptureSurface>& surfaces, LiveFrames& frames, bool dark);
  ~LiveOverlay();
  void Apply(const flutter::EncodableList& items);
  void Refresh(bool dark);
  void Hide(bool hidden);
  void Composite(PixelImage& image, RECT display) const;
  void Tick();

 private:
  struct Screen;
  struct Chip;

  void Draw();
  const double scale_;
  LiveFrames& frames_;
  std::vector<std::unique_ptr<Screen>> screens_;
  std::vector<std::unique_ptr<Chip>> chips_;
  bool dark_;
  bool hidden_ = false;
  bool animating_ = false;
};

#endif
