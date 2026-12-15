#include "mcp_peer.h"

#include <gtest/gtest.h>

#include <chrono>
#include <cwctype>
#include <fstream>

#ifdef _WIN32
#include <windows.h>
#endif

namespace {

class PipePeerTest : public testing::Test {
 protected:
  const std::filesystem::path root = std::filesystem::temp_directory_path() /
      ("TranSnap Pipe Test " + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
  const mcp::PipePeer helper{root / "transnap-mcp.exe", L"S-1-5-21-100", 2};

  void SetUp() override {
    std::filesystem::create_directories(root / "other");
    std::ofstream(helper.image) << "helper";
  }

  void TearDown() override { std::filesystem::remove_all(root); }
};

}

TEST_F(PipePeerTest, AcceptsSameImageUserAndSession) {
  EXPECT_TRUE(mcp::MatchesPipePeer(helper, {root / "other/../transnap-mcp.exe", helper.sid, 2}));
}

TEST_F(PipePeerTest, RejectsDifferentUserOrSessionForSameImage) {
  EXPECT_FALSE(mcp::MatchesPipePeer(helper, {helper.image, L"S-1-5-21-101", 2}));
  EXPECT_FALSE(mcp::MatchesPipePeer(helper, {helper.image, helper.sid, 3}));
}

TEST_F(PipePeerTest, RejectsHardLinksWithWrongDirectoryOrName) {
  const auto outside = root / "other" / helper.image.filename();
  const auto renamed = root / "TranSnap.exe";
  std::filesystem::create_hard_link(helper.image, outside);
  std::filesystem::create_hard_link(helper.image, renamed);
  EXPECT_FALSE(mcp::MatchesPipePeer(helper, {outside, helper.sid, 2}));
  EXPECT_FALSE(mcp::MatchesPipePeer(helper, {renamed, helper.sid, 2}));
}

#ifdef _WIN32
TEST_F(PipePeerTest, AcceptsDosNamespaceDriveCaseAndShortNames) {
  auto drive_path = (root / "TRANSNAP-MCP.EXE").wstring();
  ASSERT_EQ(drive_path.at(1), L':');
  drive_path[0] = static_cast<wchar_t>(std::iswlower(drive_path[0]) ? std::towupper(drive_path[0])
                                                                  : std::towlower(drive_path[0]));
  EXPECT_TRUE(mcp::MatchesPipePeer(helper, {LR"(\\?\)" + drive_path, helper.sid, 2}));
  const auto size = ::GetShortPathNameW(helper.image.c_str(), nullptr, 0);
  ASSERT_NE(size, 0u);
  std::wstring alias(size, L'\0');
  const auto length = ::GetShortPathNameW(helper.image.c_str(), alias.data(), size);
  ASSERT_NE(length, 0u);
  ASSERT_LT(length, size);
  alias.resize(length);
  EXPECT_TRUE(mcp::MatchesPipePeer(helper, {alias, helper.sid, 2}));
}
#endif
