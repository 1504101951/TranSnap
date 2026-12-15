#include "live_frames.h"

#include <gtest/gtest.h>

TEST(LiveFrames, SkipsOnlyPixelsOfSuccessfulRecognition) {
  LiveFrames frames;
  frames.Change(1);
  PixelImage page(2, 3);
  ASSERT_TRUE(frames.Submit(1, page));
  auto first = frames.Next();
  ASSERT_TRUE(first);
  EXPECT_FALSE(frames.Submit(1, page));
  EXPECT_TRUE(frames.Complete(std::move(*first), true));
  EXPECT_FALSE(frames.Submit(1, page));
  page.bgra.back() = 1;
  ASSERT_TRUE(frames.Submit(1, page));
  EXPECT_TRUE(frames.Complete(std::move(*frames.Next()), false));
  ASSERT_TRUE(frames.Submit(1, page));
  EXPECT_TRUE(frames.Complete(std::move(*frames.Next()), true));
  PixelImage rotated(3, 2);
  rotated.bgra = page.bgra;
  EXPECT_TRUE(frames.Submit(1, rotated));
}

TEST(LiveFrames, PauseDropsStaleResultsAndResumeReadsUnchangedPixels) {
  LiveFrames frames;
  PixelImage page(1, 1);
  frames.Change(1);
  ASSERT_TRUE(frames.Submit(1, page));
  frames.Complete(std::move(*frames.Next()), true);
  frames.Change(0);
  EXPECT_FALSE(frames.Submit(0, page));
  frames.Change(3);
  ASSERT_TRUE(frames.Submit(3, page));
  auto paused = frames.Next();
  frames.Change(0);
  frames.Change(5);
  EXPECT_FALSE(frames.Complete(std::move(*paused), true));
  EXPECT_FALSE(frames.Submit(3, page));
  EXPECT_TRUE(frames.Submit(5, page));
  frames.Close();
  EXPECT_FALSE(frames.Next());
  EXPECT_FALSE(frames.Submit(5, page));
}

TEST(LiveFrames, ANewTranslationOrMovedPlateInvalidatesTheRecordedFrame) {
  LiveFrames frames;
  frames.Change(1);
  const auto first = std::make_shared<PixelImage>(3, 2);
  frames.Show({{24, 12, first}});
  const auto previous = frames.Visible();
  EXPECT_EQ(previous, frames.Visible());
  frames.Show({{24, 13, first}});
  EXPECT_NE(previous, frames.Visible());
  frames.Show({{24, 12, std::make_shared<PixelImage>(3, 2)}});
  EXPECT_NE(previous, frames.Visible());
  frames.Change(0);
  EXPECT_NE(previous, frames.Visible());
}

TEST(LiveFrames, OnlyVisiblePlatesReachVideoAndEdgesAreClipped) {
  LiveFrames frames;
  frames.Change(9);
  PixelImage screen(2, 1);
  screen.bgra = {200, 10, 14, 255, 9, 9, 9, 255};
  auto plate = std::make_shared<PixelImage>(2, 1);
  plate->bgra = {1, 2, 3, 255, 60, 70, 0, 128};
  frames.Show({{-1, 0, plate}});
  auto movie = screen;
  LiveFrames::Composite(movie, frames.Visible());
  EXPECT_EQ(movie.bgra, (std::vector<uint8_t>{159, 74, 6, 255, 9, 9, 9, 255}));
  frames.Change(0);
  auto snapshot = screen;
  LiveFrames::Composite(snapshot, frames.Visible());
  EXPECT_EQ(snapshot.bgra, screen.bgra);
}
