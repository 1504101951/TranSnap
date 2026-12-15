#include "media_frames.h"

#include <gtest/gtest.h>

#include <stdexcept>

using media_frames::Animation;
using media_frames::Range;
using media_frames::Timestamp;

TEST(MediaFrames, TrimStartsAtZeroAndCoversEveryFrameWithoutDrift) {
  const Range range{1230, 3030};
  EXPECT_EQ(Timestamp(0), 0);
  EXPECT_EQ(Timestamp(range.Count()), 600000000);
  EXPECT_EQ(Timestamp(3), 1000000);
  EXPECT_FALSE(range.Complete(3030));
  EXPECT_TRUE((Range{0, 3030}.Complete(3030)));
  int64_t sum = 0;
  for (int i = 0; i < range.Count(); ++i) {
    EXPECT_GT(Timestamp(i + 1), Timestamp(i));
    sum += Timestamp(i + 1) - Timestamp(i);
  }
  EXPECT_EQ(sum, Timestamp(range.Count()));
}

TEST(MediaFrames, ElapsedTimeKeepsSlowCapturesOnTheThirtyFrameTimeline) {
  using media_frames::FrameAt;
  using media_frames::kTicks;
  EXPECT_EQ(FrameAt(0), 0);
  EXPECT_EQ(FrameAt(kTicks / 2), 15);
  EXPECT_EQ(FrameAt(kTicks), 30);
  int frames = 0;
  int repeats = 0;
  for (int sample = 0; sample < 200; ++sample) {
    const int due = FrameAt(sample * (kTicks / 20));
    repeats += due - frames;
    frames = due + 1;
  }
  EXPECT_EQ(repeats, 100);
  EXPECT_EQ(Timestamp(frames), 10 * kTicks);
  for (int i = 0; i <= 30 * 60 * 60; ++i) {
    ASSERT_EQ(FrameAt(Timestamp(i)), i);
  }
}

TEST(MediaFrames, AnimationKeepsSourceRateAspectAndLastPartialInterval) {
  Animation plan({17, 49}, 10, 1000, 650, 600);
  EXPECT_EQ(plan.count, 11);
  EXPECT_EQ(plan.width, 600);
  EXPECT_EQ(plan.height, 390);
  EXPECT_EQ(plan.Source(0), 17);
  EXPECT_EQ(plan.Source(10), 47);
  EXPECT_EQ(plan.Delay(0, 1000), 100);
  EXPECT_EQ(plan.Delay(10, 1000), 67);
  EXPECT_EQ(plan.Delay(10, 100), 7);
  Animation single({1, 2}, 15, 400, 300, 1200);
  EXPECT_EQ(single.count, 1);
  EXPECT_EQ(single.width, 400);
  EXPECT_EQ(single.Delay(0, 1000), 33);
}

TEST(MediaFrames, RejectsMoreThan1800FramesWithoutTruncating) {
  EXPECT_EQ(Animation({0, 5400}, 10, 10, 10, 0).count, 1800);
  EXPECT_THROW(Animation({0, 5401}, 10, 10, 10, 0), std::invalid_argument);
  EXPECT_THROW(Animation({0, 30}, 0, 10, 10, 0), std::invalid_argument);
  EXPECT_THROW(Animation({20, 20}, 5, 10, 10, 0), std::invalid_argument);
}
