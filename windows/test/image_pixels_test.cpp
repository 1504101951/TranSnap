#include "image_pixels.h"

#include <gtest/gtest.h>

#include <stdexcept>

TEST(ImagePixels, SplittingKeepsRemainderAndReassemblesOriginalPixels) {
  PixelImage image(3, 7);
  for (size_t i = 0; i < image.bgra.size(); ++i) image.bgra[i] = static_cast<uint8_t>(i);
  const auto parts = image_pixels::Split(image, 3);
  ASSERT_EQ(parts.size(), 3u);
  EXPECT_EQ(parts.back().height, 3);
  EXPECT_EQ(image_pixels::Stitch(parts, true).bgra, image.bgra);
  EXPECT_THROW(image_pixels::Split(image, 8), std::invalid_argument);
  EXPECT_THROW(image.Crop(-1, 0, 3, 5), std::invalid_argument);
  EXPECT_THROW(image.Crop(2, 2, 2, 3), std::invalid_argument);
}

TEST(ImagePixels, ComposesCenteredAndClipsAtTheCanvas) {
  PixelImage tile(1, 1);
  tile.bgra = {1, 2, 3, 255};
  PixelImage canvas(3, 2);
  const auto vertical = image_pixels::Stitch({canvas, tile}, true);
  EXPECT_EQ(vertical.Crop(1, 2, 1, 1).bgra, tile.bgra);
  EXPECT_EQ(vertical.Crop(2, 2, 1, 1).bgra[3], 0);
  const auto horizontal = image_pixels::Stitch({tile, canvas}, false);
  EXPECT_EQ(horizontal.Crop(0, 1, 1, 1).bgra, tile.bgra);
  canvas.Place(vertical, -1, -2);
  EXPECT_EQ(canvas.Crop(0, 0, 1, 1).bgra, tile.bgra);
}

TEST(ImagePixels, ComparesAlphaAndCountsMissingPixelsOnBothAxes) {
  PixelImage left(2, 1);
  PixelImage right(1, 2);
  EXPECT_EQ(image_pixels::Compare(left, left).different, 0);
  EXPECT_EQ(image_pixels::Compare(left, right).different, 3);
  right.bgra[3] = 255;
  const auto diff = image_pixels::Compare(left, right);
  EXPECT_EQ(diff.different, 4);
  EXPECT_EQ(diff.mask.bgra[3], 153);
}

TEST(ImagePixels, PremultipliedLayersKeepTransparentEdgesAndWindowsBelow) {
  PixelImage base(3, 1);
  base.bgra = {14, 80, 60, 255, 200, 10, 14, 255, 0, 0, 0, 0};
  PixelImage top(4, 1);
  top.bgra = {200, 88, 77, 255, 0, 0, 0, 0, 60, 70, 0, 128, 40, 30, 10, 80};
  base.Composite(top.bgra.data(), top.width, top.height, -1, 0);
  EXPECT_EQ(base.bgra, (std::vector<uint8_t>{14, 80, 60, 255, 159, 74, 6, 255, 40, 30, 10, 80}));
}
