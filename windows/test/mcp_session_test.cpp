#include "mcp_session.h"

#include <gtest/gtest.h>

#include "text_encoding.h"

namespace {

using namespace mcp;
using namespace protocol::mcp;

const std::wstring editor = LR"(C:\Apps\Editor.exe)";
const std::wstring notes = LR"(C:\Apps\Notes.exe)";

}

TEST(McpSession, DefaultsToReadOnlyAndChecksEveryApplicationEvenInFullMode) {
  Session session;
  auto off = session.Read(0);
  EXPECT_THROW(session.NeedsApproval(off.serial, editor, 1), std::runtime_error);
  session.Configure({kModeFull, {FoldWindowsName(notes)}});
  auto full = session.Read(10);
  EXPECT_FALSE(session.NeedsApproval(full.serial, editor, 11));
  EXPECT_THROW(session.NeedsApproval(full.serial, L"c:/apps/NOTES.exe", 12), std::runtime_error);
  EXPECT_FALSE(full.policy.CanQuit(L"C:/Windows/explorer.exe"));
  EXPECT_TRUE(full.policy.CanQuit(editor));
  for (const auto* name : {L"TranSnap.exe", L"SystemSettings.exe", L"1Password.exe", L"Bitwarden.exe", L""}) {
    EXPECT_THROW(session.NeedsApproval(full.serial, name, 13), std::runtime_error);
  }
}

TEST(McpSession, AStableProtectedWindowIsOpaqueBeforeCropAndOcr) {
  PixelImage image(3, 2);
  image.bgra.assign(24, 85);
  const ProtectedAreas hidden{{{64, 52}, {1, 0, 3, 2}}};
  MaskProtectedAreas(image, hidden, hidden);
  EXPECT_EQ(image.bgra, (std::vector<uint8_t>{85, 85, 85, 85, 0, 0, 0, 255, 0, 0, 0, 255,
                                               85, 85, 85, 85, 0, 0, 0, 255, 0, 0, 0, 255}));
}

TEST(McpSession, AProtectedWindowChangeDiscardsTheWholeDisplayFrame) {
  PixelImage image(6, 2);
  const ProtectedAreas before{{{64, 52}, {0, 0, 1, 2}}};
  const ProtectedAreas moved{{{64, 52}, {5, 0, 6, 2}}};
  const ProtectedAreas reused{{{64, 79}, {0, 0, 1, 2}}};
  EXPECT_THROW(MaskProtectedAreas(image, before, moved), std::runtime_error);
  EXPECT_THROW(MaskProtectedAreas(image, before, reused), std::runtime_error);
  EXPECT_THROW(MaskProtectedAreas(image, {}, before), std::runtime_error);
  EXPECT_THROW(MaskProtectedAreas(image, before, {}), std::runtime_error);
}

TEST(McpSession, ExclusionsIgnoreCaseInInternationalWindowsPathsButKeepDistinctFolders) {
  Session session;
  session.Configure({kModeFull, {FoldWindowsName(LR"(C:\Éditeur\ПРОЕКТ\编辑.exe)")}});
  const auto access = session.Read(0);
  EXPECT_THROW(session.NeedsApproval(access.serial, L"c:/éditeur/проект/编辑.EXE", 1), std::runtime_error);
  EXPECT_FALSE(session.NeedsApproval(access.serial, L"c:/editeur/проект/编辑.EXE", 2));
}

TEST(McpSession, ApprovalsArePerExecutableAndLateApprovalCannotReviveAStoppedSession) {
  Session session;
  session.Configure({kModeAsk, {}});
  const auto serial = session.Read(0).serial;
  EXPECT_TRUE(session.NeedsApproval(serial, editor, 1));
  session.Approve(serial, editor, 2);
  EXPECT_FALSE(session.NeedsApproval(serial, L"C:/apps/EDITOR.exe", 3));
  EXPECT_TRUE(session.NeedsApproval(serial, notes, 4));
  session.Stop();
  EXPECT_THROW(session.Approve(serial, notes, 5), std::runtime_error);
  EXPECT_TRUE(session.NeedsApproval(session.Read(6).serial, editor, 7));
  const auto active = session.Read(8);
  session.Configure({kModeAsk, {FoldWindowsName(notes)}});
  EXPECT_FALSE(session.Current(active.serial, 9));
  EXPECT_FALSE(session.Active(9));
}

TEST(McpSession, EndsAtFiveMinutesIdleOrThirtyMinutesEvenWithActivity) {
  Session session;
  session.Configure({kModeAsk, {}});
  const auto initial = session.Read(0).serial;
  session.NeedsApproval(initial, editor, 0);
  EXPECT_TRUE(session.Active(299999));
  EXPECT_FALSE(session.Active(300000));
  const auto current = session.Read(300000).serial;
  for (uint64_t now = 300000; now < 2100000; now += 60000) {
    session.NeedsApproval(current, editor, now);
  }
  EXPECT_TRUE(session.Active(2099999));
  EXPECT_FALSE(session.Active(2100000));
}

TEST(McpSession, NormalizesMacAliasesAndRefusesQuitAndSystemShortcuts) {
  const auto save = ParseKeys(" Shift + CMD + S ");
  EXPECT_TRUE(save.control && save.shift);
  EXPECT_EQ(save.key, "s");
  for (const auto* keys : {"cmd+q", "command+opt+escape", "alt+f4", "ctrl+shift+esc", "ctrl+alt+del",
                           "ALT + F04", "Ctrl+Q", "Control+Option+Escape",
                           "alt+tab", "ctrl+ctrl+a", "win+l", "+s", "ctrl+"}) {
    EXPECT_THROW(ParseKeys(keys), std::invalid_argument);
  }
}

TEST(McpSession, ParsesPositiveOneBasedReferencesWithoutTrailingDataOrOverflow) {
  const auto ref = ParseReference("@s42:e400");
  EXPECT_EQ(ref.snapshot, 42u);
  EXPECT_EQ(ref.ordinal, 400u);
  for (const auto* value : {"s1:e1", "@s:e1", "@s1:", "@s-1:e2", "@s1:e0", "@s1:e2@",
                            "@s18446744073709551616:e1", "@s1:e18446744073709551616"}) {
    EXPECT_THROW(ParseReference(value), std::invalid_argument);
  }
}

TEST(McpSession, UsesBackgroundDeliveryUnlessWebGesturesOrUnmatchedShortcutsNeedForeground) {
  EXPECT_EQ(MouseRoute(false, true, false), Route::kProcess);
  EXPECT_EQ(MouseRoute(false, false, false), Route::kForeground);
  EXPECT_EQ(MouseRoute(true, true, false), Route::kForeground);
  EXPECT_EQ(MouseRoute(false, true, true), Route::kForeground);
  EXPECT_EQ(KeyRoute(ParseKeys("alt+left"), false), Route::kProcess);
  EXPECT_EQ(KeyRoute(ParseKeys("cmd+s"), true), Route::kMenu);
  EXPECT_EQ(KeyRoute(ParseKeys("ctrl+v"), false), Route::kForeground);
}
