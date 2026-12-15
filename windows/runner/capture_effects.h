#ifndef RUNNER_CAPTURE_EFFECTS_H_
#define RUNNER_CAPTURE_EFFECTS_H_

#include <array>
#include <deque>
#include <mutex>

#include "capture_target.h"
#include "layer_canvas.h"
#include "scroll_capture.h"

class CaptureDecorations {
 public:
  CaptureDecorations(const CaptureTarget& spec, UINT32 accent);
  void Flow(double elapsed);
  void Preview(const ScrollUpdate& update);
  void Hint(const std::string& text, RECT anchor, bool error, bool dark);
  void HideHint();

 private:
  Display display_;
  RECT region_;
  UINT32 accent_;
  std::unique_ptr<PopupLayer> shade_;
  struct Edge {
    PopupLayer window;
    std::unique_ptr<LayerCanvas> canvas;
  };
  std::array<std::unique_ptr<Edge>, 4> edges_;
  std::unique_ptr<PopupLayer> preview_;
  std::unique_ptr<PopupLayer> hint_;
};

class CapturedCursor {
 public:
  void Paint(PixelImage& frame, RECT bounds);

 private:
  HCURSOR cursor_ = nullptr;
  POINT hotspot_{};
  std::unique_ptr<LayerCanvas> canvas_;
};

class ClickEffects {
 public:
  explicit ClickEffects(const CaptureTarget& target);
  void Mouse(UINT message, POINT point);
  void Paint(PixelImage& frame);
  void Clear();

 private:
  struct Pulse {
    POINT point;
    ULONGLONG start;
    bool right;
    bool trail;
  };

  std::mutex mutex_;
  std::string style_;
  RECT bounds_;
  double scale_;
  std::optional<Pulse> held_;
  std::deque<Pulse> events_;
  std::unique_ptr<LayerCanvas> sprite_;
};

#endif
