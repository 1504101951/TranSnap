#include "image_pixels.h"

#include <algorithm>
#include <cstring>
#include <limits>
#include <stdexcept>
#include <utility>

PixelImage::PixelImage(int w, int h) : width(w), height(h) {
  if (w <= 0 || h <= 0 || static_cast<int64_t>(w) * h > std::numeric_limits<int>::max() / 4) {
    throw std::invalid_argument("图片尺寸无效或过大。");
  }
  bgra.resize(static_cast<size_t>(w) * h * 4);
}

PixelImage PixelImage::Crop(int x, int y, int crop_width, int crop_height) const {
  if (crop_width <= 0 || crop_height <= 0 || x < 0 || y < 0 ||
      x > width - crop_width || y > height - crop_height) {
    throw std::invalid_argument("选区必须位于同一张图片内。");
  }
  PixelImage result(crop_width, crop_height);
  for (int row = 0; row < crop_height; ++row) {
    std::memcpy(result.bgra.data() + row * crop_width * 4,
                bgra.data() + ((y + row) * width + x) * 4,
                static_cast<size_t>(crop_width) * 4);
  }
  return result;
}

void PixelImage::Place(const PixelImage& source, int x, int y) {
  const int left = std::max(0, -x);
  const int top = std::max(0, -y);
  const int right = std::min(source.width, width - x);
  const int bottom = std::min(source.height, height - y);
  if (left >= right) return;
  for (int row = top; row < bottom; ++row) {
    std::memcpy(bgra.data() + ((y + row) * width + x + left) * 4,
                source.bgra.data() + (row * source.width + left) * 4,
                static_cast<size_t>(right - left) * 4);
  }
}

void PixelImage::Composite(const uint8_t* source, int source_width, int source_height, int x, int y) {
  const int left = std::max(0, -x);
  const int right = std::min(source_width, width - x);
  const int bottom = std::min(source_height, height - y);
  for (int row = std::max(0, -y); row < bottom; ++row) {
    for (int col = left; col < right; ++col) {
      auto* pixel = bgra.data() + ((row + y) * width + col + x) * 4;
      image_pixels::Blend(pixel, source + (row * source_width + col) * 4);
    }
  }
}

namespace image_pixels {

PixelImage Stitch(const std::vector<PixelImage>& images, bool vertical) {
  if (images.size() < 2) throw std::invalid_argument("拼接至少需要 2 张截图。");
  int width = 0;
  int height = 0;
  for (const auto& image : images) {
    if (image.width > std::numeric_limits<int>::max() - width ||
        image.height > std::numeric_limits<int>::max() - height) {
      throw std::invalid_argument("图片过大，无法拼接。");
    }
    width = vertical ? std::max(width, image.width) : width + image.width;
    height = vertical ? height + image.height : std::max(height, image.height);
  }
  PixelImage result(width, height);
  int offset = 0;
  for (const auto& image : images) {
    result.Place(image, vertical ? (width - image.width) / 2 : offset,
                 vertical ? offset : (height - image.height + 1) / 2);
    offset += vertical ? image.height : image.width;
  }
  return result;
}

std::vector<PixelImage> Split(const PixelImage& image, int parts) {
  if (parts < 2 || parts > 10 || parts > image.height) {
    throw std::invalid_argument("段数需在 2–10 之间且不超过图片高度。");
  }
  const int piece = image.height / parts;
  std::vector<PixelImage> result;
  for (int i = 0; i < parts; ++i) {
    const int y = i * piece;
    result.push_back(image.Crop(0, y, image.width, i + 1 == parts ? image.height - y : piece));
  }
  return result;
}

Comparison Compare(const PixelImage& first, const PixelImage& second) {
  Comparison result{PixelImage(std::max(first.width, second.width),
                               std::max(first.height, second.height)), 0};
  const int width = std::min(first.width, second.width);
  const int height = std::min(first.height, second.height);
  constexpr uint8_t highlight[] = {29, 35, 153, 153};
  for (int y = 0; y < result.mask.height; ++y) {
    for (int x = 0; x < result.mask.width; ++x) {
      if (y < height && x < width &&
          std::memcmp(first.bgra.data() + (y * first.width + x) * 4,
                      second.bgra.data() + (y * second.width + x) * 4, 4) == 0) continue;
      ++result.different;
      std::memcpy(result.mask.bgra.data() + (y * result.mask.width + x) * 4, highlight, 4);
    }
  }
  return result;
}

}
