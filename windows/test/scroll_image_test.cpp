#include "scroll_image.h"

#include <gtest/gtest.h>

#include <stdexcept>

TEST(ScrollImage, SamplesRgbWithSideInsetsAndSkipsAlpha) {
  PixelImage image(100, 2);
  image.bgra[5 * 4] = 31;
  image.bgra[5 * 4 + 1] = 21;
  image.bgra[5 * 4 + 2] = 11;
  image.bgra[(100 + 93) * 4] = 93;
  const auto samples = ScrollImage::Samples(image);
  ASSERT_EQ(samples.size(), 45u * 2 * 3);
  EXPECT_EQ(samples[0], 11);
  EXPECT_EQ(samples[1], 21);
  EXPECT_EQ(samples[2], 31);
  EXPECT_EQ(samples.back(), 93);
}

TEST(ScrollImage, AppendsOnlyAcceptedRowsAndKeepsFirstHeaderAndLastFooter) {
  ScrollImage result;
  EXPECT_THROW(result.Finish(), std::runtime_error);
  PixelImage frame(4, 64);
  for (int y = 0; y < 64; ++y) frame.bgra[y * 16] = static_cast<uint8_t>(y);
  result.Append(frame, 0, 0);
  frame.bgra[0] = 199;
  frame.bgra[63 * 16] = 123;
  result.Append(frame, 0, 0);
  EXPECT_EQ(result.Frames(), 1);
  EXPECT_EQ(result.Finish().bgra[63 * 16], 63);
  for (int y = 50; y < 60; ++y) frame.bgra[y * 16] = static_cast<uint8_t>(y + 10);
  result.Append(frame, 10, 4);
  const auto image = result.Finish();
  EXPECT_EQ(image.height, 74);
  EXPECT_EQ(result.Frames(), 2);
  for (int y = 0; y < 70; ++y) EXPECT_EQ(image.bgra[y * 16], y);
  EXPECT_EQ(image.bgra[73 * 16], 123);
  const auto preview = result.Preview(4, 7);
  EXPECT_EQ(preview.bgra, image.Crop(0, 67, 4, 7).bgra);
}
