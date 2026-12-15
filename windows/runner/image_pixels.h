#ifndef RUNNER_IMAGE_PIXELS_H_
#define RUNNER_IMAGE_PIXELS_H_

#include <cstdint>
#include <cstring>
#include <vector>

struct PixelImage {
  int width;
  int height;
  std::vector<uint8_t> bgra;

  PixelImage(int width, int height);
  PixelImage Crop(int x, int y, int crop_width, int crop_height) const;
  void Place(const PixelImage& source, int x, int y);
  void Composite(const uint8_t* source, int source_width, int source_height, int x, int y);
};

namespace image_pixels {

inline void Blend(uint8_t* dest, const uint8_t* source) {
  const int opacity = source[3];
  if (!opacity) return;
  if (opacity == 255) {
    std::memcpy(dest, source, 4);
    return;
  }
  for (int i = 0; i < 4; ++i) {
    dest[i] = static_cast<uint8_t>(source[i] + dest[i] * (255 - opacity) / 255);
  }
}

struct Comparison {
  PixelImage mask;
  int different;
};

PixelImage Stitch(const std::vector<PixelImage>& images, bool vertical);
std::vector<PixelImage> Split(const PixelImage& image, int parts);
Comparison Compare(const PixelImage& first, const PixelImage& second);

}

#endif
