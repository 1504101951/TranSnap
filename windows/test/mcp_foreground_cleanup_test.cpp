#include "mcp_foreground_cleanup.h"

#include <gtest/gtest.h>

TEST(ForegroundCleanup, InterruptedDragReleasesOnlyItsButtonInPlace) {
  const auto drag = mcp::EndForeground(4, true, true, true);
  EXPECT_EQ(drag.release, 4u);
  EXPECT_FALSE(drag.restore_cursor);
  EXPECT_FALSE(drag.restore_focus);
  EXPECT_EQ(mcp::EndForeground(0, true, true, true).release, 0u);
}

TEST(ForegroundCleanup, UninterruptedActionRestoresBorrowedState) {
  const auto drag = mcp::EndForeground(4, true, true, false);
  EXPECT_EQ(drag.release, 4u);
  EXPECT_TRUE(drag.restore_cursor);
  EXPECT_TRUE(drag.restore_focus);
  const auto keys = mcp::EndForeground(0, false, false, false);
  EXPECT_EQ(keys.release, 0u);
  EXPECT_FALSE(keys.restore_cursor);
  EXPECT_FALSE(keys.restore_focus);
}

TEST(ForegroundCleanup, PartialChordReleasesOnlyKeysStillDown) {
  EXPECT_EQ(mcp::HeldChordKeys(3, 0), 0u);
  EXPECT_EQ(mcp::HeldChordKeys(3, 2), 2u);
  EXPECT_EQ(mcp::HeldChordKeys(3, 3), 3u);
  EXPECT_EQ(mcp::HeldChordKeys(3, 4), 2u);
  EXPECT_EQ(mcp::HeldChordKeys(3, 6), 0u);
}
