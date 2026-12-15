#include "scroll_image.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>

std::vector<uint8_t> ScrollImage::Samples(const PixelImage& image) {
  const int inset = std::max(1, image.width / 20);
  const int step = std::max(1, (image.width - inset * 2) / 32);
  std::vector<uint8_t> result;
  result.reserve(static_cast<size_t>(std::max(0, image.width - inset * 2 + step - 1) / step) * image.height * 3);
  for (int y = 0; y < image.height; ++y) {
    for (int x = inset; x < image.width - inset; x += step) {
      const auto* pixel = image.bgra.data() + (y * image.width + x) * 4;
      result.push_back(pixel[2]);
      result.push_back(pixel[1]);
      result.push_back(pixel[0]);
    }
  }
  return result;
}

void ScrollImage::Append(const PixelImage& image, int advance, int bottom) {
  if (strips_.empty()) {
    strips_.push_back(image);
    height_ = image.height;
    return;
  }
  if (advance == 0) return;
  auto extra = image.Crop(0, image.height - bottom - advance, image.width, advance);
  auto footer = bottom > 0 ? std::make_optional(image.Crop(0, image.height - bottom, image.width, bottom))
                           : std::nullopt;
  if (strips_.size() == 1 && bottom > 0) {
    strips_.front() = strips_.front().Crop(0, 0, image.width, image.height - bottom);
  }
  strips_.push_back(std::move(extra));
  footer_ = std::move(footer);
  height_ += advance;
}

PixelImage ScrollImage::Finish() const {
  if (strips_.empty()) throw std::runtime_error("还没有捕获到图像。");
  PixelImage result(Width(), Height());
  int y = 0;
  for (const auto& strip : strips_) {
    result.Place(strip, 0, y);
    y += strip.height;
  }
  if (footer_) result.Place(*footer_, 0, y);
  return result;
}

PixelImage ScrollImage::Preview(int width, int maximum_height) const {
  if (strips_.empty()) throw std::runtime_error("还没有捕获到图像。");
  width = std::min(width, Width());
  const double scale = static_cast<double>(width) / Width();
  const auto rows = std::min(maximum_height, std::max(1, static_cast<int>(std::lround(Height() * scale))));
  PixelImage image(width, rows);
  int index = Frames() - 1;
  const PixelImage* strip = footer_ ? &*footer_ : &strips_[static_cast<size_t>(index--)];
  int offset = 0;
  for (int y = rows - 1; y >= 0; --y) {
    const int from_end = std::min(Height() - 1, static_cast<int>((rows - 1 - y) / scale));
    while (from_end >= offset + strip->height && index >= 0) {
      offset += strip->height;
      strip = &strips_[static_cast<size_t>(index--)];
    }
    const auto* row = strip->bgra.data() + (strip->height - 1 - from_end + offset) * Width() * 4;
    for (int x = 0; x < width; ++x) {
      std::memcpy(image.bgra.data() + (y * width + x) * 4, row + static_cast<int>(x / scale) * 4, 4);
    }
  }
  return image;
}
