#include "uninstall_data.h"

#include <gtest/gtest.h>

#include <chrono>
#include <fstream>
#include <string>

namespace {

class UninstallData : public testing::Test {
 protected:
  const std::filesystem::path directory = std::filesystem::temp_directory_path() /
      ("transnap-uninstall-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count())) / "TranSnap";

  void SetUp() override {
    std::filesystem::create_directories(directory / "ScreenshotHistory");
    std::filesystem::create_directories(directory / "Fonts");
    std::filesystem::create_directories(directory / "Recordings");
    std::filesystem::create_directories(directory / "SpeechModels/local");
    for (const auto* item : {"preferences.json", "translation_history.sqlite", "translation_history.sqlite-shm",
                            "translation_history.sqlite-wal", "control.log", "ScreenshotHistory/a.png", "Fonts/ui.ttf",
                            "Recordings/meeting.m4a", "SpeechModels/local/tokens.txt"}) {
      std::ofstream(directory / item) << "contents";
    }
  }

  void TearDown() override { std::filesystem::remove_all(directory.parent_path()); }
};

}

TEST_F(UninstallData, RemovesSettingsHistoryAndOwnedFilesOnly) {
  std::ofstream(directory / "my-export.png") << "user data";
  std::ofstream(directory.parent_path() / "notes.txt") << "user data";
  uninstall::RemoveData(directory);
  ASSERT_TRUE(std::filesystem::is_regular_file(directory / "my-export.png"));
  ASSERT_TRUE(std::filesystem::is_regular_file(directory.parent_path() / "notes.txt"));
  EXPECT_EQ(std::distance(std::filesystem::directory_iterator(directory), std::filesystem::directory_iterator()), 1);
}

TEST_F(UninstallData, RefusesUnknownRootsAndRepeatedCleanupDoesNotFail) {
  EXPECT_THROW(uninstall::RemoveData({}), std::invalid_argument);
  EXPECT_THROW(uninstall::RemoveData("TranSnap"), std::invalid_argument);
  EXPECT_THROW(uninstall::RemoveData(directory.parent_path()), std::invalid_argument);
  EXPECT_TRUE(std::filesystem::exists(directory / "preferences.json"));
  uninstall::RemoveData(directory);
  EXPECT_FALSE(std::filesystem::exists(directory));
  EXPECT_NO_THROW(uninstall::RemoveData(directory));
}

TEST_F(UninstallData, LeavesUnrelatedFilesThatUseDirectoryNames) {
  const auto fonts = directory / "Fonts";
  std::filesystem::remove_all(fonts);
  std::ofstream(fonts) << "document";
  uninstall::RemoveData(directory);
  EXPECT_TRUE(std::filesystem::is_regular_file(fonts));
  std::filesystem::remove_all(directory);
  std::ofstream(directory) << "document";
  EXPECT_THROW(uninstall::RemoveData(directory), std::invalid_argument);
  EXPECT_TRUE(std::filesystem::is_regular_file(directory));
}

TEST_F(UninstallData, RemovesDirectoryLinksWithoutTraversingTheirTargets) {
  const auto target = directory.parent_path() / "user-files";
  std::filesystem::create_directory(target);
  std::ofstream(target / "personal.txt") << "keep";
  std::filesystem::remove_all(directory / "Fonts");
  std::filesystem::create_directory_symlink(target, directory / "Fonts");
  std::filesystem::create_directory_symlink(target, directory / "ScreenshotHistory" / "linked");
  uninstall::RemoveData(directory);
  EXPECT_FALSE(std::filesystem::exists(directory));
  std::string contents;
  std::ifstream(target / "personal.txt") >> contents;
  EXPECT_EQ(contents, "keep");
}

TEST_F(UninstallData, RemovesLinkedRootWithoutCleaningItsTarget) {
  const auto target = directory.parent_path() / "original";
  std::filesystem::rename(directory, target);
  std::filesystem::create_directory_symlink(target, directory);
  uninstall::RemoveData(directory);
  EXPECT_FALSE(std::filesystem::exists(directory));
  EXPECT_TRUE(std::filesystem::is_regular_file(target / "preferences.json"));
  EXPECT_TRUE(std::filesystem::is_regular_file(target / "Fonts/ui.ttf"));
}
