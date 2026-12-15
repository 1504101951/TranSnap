#ifndef RUNNER_SCROLL_IMAGE_H_
#define RUNNER_SCROLL_IMAGE_H_

#include <optional>

#include "image_pixels.h"

class ScrollImage {
 public:
  static std::vector<uint8_t> Samples(const PixelImage& image);
  void Append(const PixelImage& image, int advance, int bottom);
  PixelImage Finish() const;
  PixelImage Preview(int width, int maximum_height) const;
  int Height() const { return height_; }
  int Width() const { return strips_.empty() ? 0 : strips_.front().width; }
  int Frames() const { return static_cast<int>(strips_.size()); }

 private:
  int height_ = 0;
  std::vector<PixelImage> strips_;
  std::optional<PixelImage> footer_;
};

#endif
