#ifndef RUNNER_SCROLL_CAPTURE_H_
#define RUNNER_SCROLL_CAPTURE_H_

#include <windows.h>
#include <flutter/encodable_value.h>

#include <functional>
#include <memory>
#include <optional>
#include <string>

#include "scroll_image.h"

struct ScrollUpdate {
  int height = 0;
  int frames = 0;
  std::optional<PixelImage> preview;
  int marked_top = 0;
  int marked_height = 0;
  std::string hint;
  bool error = false;
  bool bottom = false;
};

class ScrollCapture {
 public:
  using Analyze = std::function<flutter::EncodableMap(flutter::EncodableMap)>;

  ScrollCapture(std::string id, RECT bounds, double scale, bool automatic);
  ~ScrollCapture();

  ScrollUpdate Read(const PixelImage& image, const Analyze& analyze, const std::function<bool()>& can_drive);
  void TakeOver();
  void Resume();

  const ScrollImage& Image() const { return image_; }
  const std::string& Warning() const { return warning_; }

 private:
  struct Target;
  std::unique_ptr<Target> target_;
  std::string id_;
  RECT bounds_;
  double scale_;
  ScrollImage image_;
  bool automatic_;
  bool driving_ = false;
  bool available_;
  bool marked_ = false;
  std::string warning_;
  ULONGLONG hint_at_ = 0;
};

#endif
