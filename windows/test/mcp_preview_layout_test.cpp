#include "mcp_preview_layout.h"

#include <gtest/gtest.h>

using namespace mcp;

TEST(McpPreview, OpensInWorkAreaOfScaledLeftMonitorAndClampsOnDragAndResize) {
  const Frame screen{-2880, -160, 2880, 1500};
  auto current = PreviewFrame(screen, 1.5, 16.0 / 9, false, {});
  EXPECT_DOUBLE_EQ(current.width, 480);
  EXPECT_DOUBLE_EQ(current.height, 336);
  EXPECT_DOUBLE_EQ(current.left, -504);
  EXPECT_DOUBLE_EQ(current.top, 980);
  auto dragged = PreviewFrame(screen, 1.5, 2, false, Frame{10, -900, 120, 0});
  EXPECT_DOUBLE_EQ(dragged.left, -360);
  EXPECT_DOUBLE_EQ(dragged.top, -160);
  auto enlarged = PreviewFrame(screen, 1.5, 2, false, Frame{-3000, 1700, 1200, 0});
  EXPECT_DOUBLE_EQ(enlarged.width, 960);
  EXPECT_DOUBLE_EQ(enlarged.left, -2880);
  EXPECT_DOUBLE_EQ(enlarged.top, 794);
}

TEST(McpPreview, FullScreenFitsBothInsetsAndKeepsTheImageRatioDuringZoom) {
  const Frame screen{0, 0, 1920, 1080};
  const auto compact = PreviewFrame(screen, 1, 1, false, {});
  const auto full = PreviewFrame(screen, 1, 1, true, compact);
  EXPECT_DOUBLE_EQ(full.top, 48);
  EXPECT_DOUBLE_EQ(full.width, 940);
  EXPECT_DOUBLE_EQ(full.left, 490);
  const auto wide = PreviewFrame(screen, 1, 3, true, compact);
  EXPECT_DOUBLE_EQ(wide.left, 64);
  EXPECT_DOUBLE_EQ(wide.width, 1792);
  const auto midway = Transition(compact, full, 125);
  EXPECT_DOUBLE_EQ(midway.width, 630);
  EXPECT_DOUBLE_EQ(midway.height, 674);
  EXPECT_DOUBLE_EQ(Transition(compact, full, 251).top, 48);
}

TEST(McpPreview, AllowsDraggingOnlyOutsideControlsAndDisablesTheGripWhenExpanded) {
  EXPECT_EQ(PreviewHit(10, 183, 320, 180, false), HitPart::kOutside);
  EXPECT_EQ(PreviewHit(2, 190, 320, 180, false), HitPart::kMove);
  EXPECT_EQ(PreviewHit(300, 162, 320, 180, false), HitPart::kResize);
  EXPECT_EQ(PreviewHit(300, 162, 320, 180, true), HitPart::kMove);
  EXPECT_EQ(PreviewHit(214, 190, 320, 180, false), HitPart::kFull);
  EXPECT_EQ(PreviewHit(245, 221, 320, 180, true), HitPart::kFull);
  EXPECT_EQ(PreviewHit(246, 221, 320, 180, false), HitPart::kMove);
  EXPECT_EQ(PreviewHit(252, 190, 320, 180, false), HitPart::kStop);
  EXPECT_EQ(PreviewHit(315, 221, 320, 180, true), HitPart::kStop);
}
