#include "overlay_morph.h"

#include <gtest/gtest.h>

#include <algorithm>

using overlay_morph::At;
using overlay_morph::Duration;
using overlay_morph::Frame;
using overlay_morph::Morph;

namespace {

const Frame kTrigger{100, 200, 72, 28};
const Frame kCard{100, 200, 720, 420};

}

TEST(OverlayMorph, ExpandStartsAtTriggerOvershootsWithinThreePercentAndEndsAtCard) {
  Morph morph{kTrigger, kCard};
  EXPECT_DOUBLE_EQ(At(morph, 0).width, 72);
  double widest = 0;
  for (double elapsed = 0; elapsed < Duration(morph); elapsed += 5) {
    Frame frame = At(morph, elapsed);
    widest = std::max(widest, frame.width);
    EXPECT_DOUBLE_EQ(frame.left, 100);
    EXPECT_DOUBLE_EQ(frame.top, 200);
  }
  EXPECT_GT(widest, 720);
  EXPECT_LT(widest, 720 + 648 * 0.03);
  EXPECT_DOUBLE_EQ(At(morph, Duration(morph)).width, 720);
}

TEST(OverlayMorph, CollapseShrinksMonotonicallyWithoutUndershoot) {
  Morph morph{kCard, kTrigger};
  double previous = 420;
  for (double elapsed = 0; elapsed <= Duration(morph); elapsed += 5) {
    double height = At(morph, elapsed).height;
    EXPECT_LE(height, previous);
    EXPECT_GE(height, 28);
    previous = height;
  }
  EXPECT_DOUBLE_EQ(previous, 28);
}

TEST(OverlayMorph, HeightOnlyEasesOutIn160MillisecondsAndKeepsTopLeft) {
  const Frame small{100, 200, 720, 148};
  for (const auto& morph : {Morph{small, kCard}, Morph{kCard, small}}) {
    EXPECT_DOUBLE_EQ(Duration(morph), 160);
    const auto middle = At(morph, 80);
    EXPECT_DOUBLE_EQ(middle.height, morph.from.height + (morph.to.height - morph.from.height) * 0.875);
    EXPECT_DOUBLE_EQ(middle.top, 200);
    EXPECT_DOUBLE_EQ(middle.left, 100);
    EXPECT_DOUBLE_EQ(At(morph, 160).height, morph.to.height);
  }
}

TEST(OverlayMorph, MovesIntoTheVisibleAreaInStepWithTheSize) {
  Morph morph{{900, 200, 72, 28}, {272, 200, 720, 420}};
  Frame frame = At(morph, 110);
  EXPECT_NEAR((900 - frame.left) / 628, (frame.width - 72) / 648, 1e-9);
}
