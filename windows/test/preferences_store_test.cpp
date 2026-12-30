#include "preferences_store.h"

#include <gtest/gtest.h>

#include <fstream>

#include "protocol.h"

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

std::filesystem::path TemporaryDirectory(const char* name) {
  auto directory = std::filesystem::temp_directory_path() / "transnap-tests" / name;
  std::filesystem::remove_all(directory);
  return directory;
}

}

TEST(PreferencesStore, OnlyMissingFileStartsFirstLaunchEvenWithDefaultGlassOpacity) {
  auto file = TemporaryDirectory("missing") / "preferences.json";
  std::string error;
  bool first_launch = false;
  auto loaded = preferences_store::Load(file, error, first_launch);
  EXPECT_TRUE(error.empty()) << error;
  EXPECT_TRUE(first_launch);
  ASSERT_EQ(loaded.size(), 1u);
  EXPECT_EQ(loaded.at(EncodableValue(protocol::kGlassOpacityKey)), EncodableValue(0.8));
  std::filesystem::create_directories(file.parent_path());
  std::ofstream(file) << "{}";
  EXPECT_EQ(preferences_store::Load(file, error, first_launch), loaded);
  EXPECT_TRUE(error.empty()) << error;
  EXPECT_FALSE(first_launch);
}

TEST(PreferencesStore, SaveCreatesDirectoryAndLoadsBackTheSameValues) {
  auto file = TemporaryDirectory("round-trip") / "nested" / "preferences.json";
  EncodableMap preferences{
      {EncodableValue("primaryLanguage"), EncodableValue("zh-CN")},
      {EncodableValue(protocol::kGlassOpacityKey), EncodableValue(0.8)},
  };
  std::string error;
  ASSERT_TRUE(preferences_store::Save(file, preferences, error)) << error;
  EXPECT_FALSE(std::filesystem::exists(file.string() + ".tmp"));
  bool first_launch = true;
  auto loaded = preferences_store::Load(file, error, first_launch);
  EXPECT_FALSE(first_launch);
  EXPECT_TRUE(error.empty()) << error;
  EXPECT_EQ(loaded, preferences);
}

TEST(PreferencesStore, LegacyGridKeepsSlotsButOnlyNewlyAssignedModifiersPersist) {
  using V = EncodableValue;
  const auto file = TemporaryDirectory("toolbar") / "preferences.json";
  std::filesystem::create_directories(file.parent_path());
  std::ofstream(file) << "{\"" << protocol::kScreenshotToolbarKey
                      << "\":[{\"modifiers\":[\"meta\"],\"slots\":[\"arrow\"]}]}";
  std::string error;
  bool first_launch = true;
  auto loaded = preferences_store::Load(file, error, first_launch);
  ASSERT_TRUE(error.empty()) << error;
  auto& column = std::get<EncodableMap>(
      std::get<flutter::EncodableList>(loaded.at(V(protocol::kScreenshotToolbarKey))).front());
  EXPECT_EQ(column.at(V("modifiers")), V(flutter::EncodableList{}));
  EXPECT_EQ(column.at(V("slots")), V(flutter::EncodableList{V("arrow")}));
  column[V("modifiers")] = V(flutter::EncodableList{V("meta")});
  ASSERT_TRUE(preferences_store::Save(file, loaded, error)) << error;
  EXPECT_EQ(preferences_store::Load(file, error, first_launch), loaded);
}

TEST(PreferencesStore, DefaultsMissingAndInvalidOpacityAndClampsStoredNumbers) {
  auto directory = TemporaryDirectory("glass-opacity");
  std::filesystem::create_directories(directory);
  auto file = directory / "preferences.json";
  auto key = EncodableValue(protocol::kGlassOpacityKey);
  std::string error;
  std::ofstream(file, std::ios::binary) << "{\"primaryLanguage\":\"zh-CN\"}";
  bool first_launch = true;
  auto loaded = preferences_store::Load(file, error, first_launch);
  EXPECT_TRUE(error.empty()) << error;
  EXPECT_EQ(loaded.at(key), EncodableValue(0.8));
  EXPECT_EQ(loaded.at(EncodableValue("primaryLanguage")), EncodableValue("zh-CN"));

  for (const auto& [stored, expected] :
       {std::pair{"0", 0.2}, std::pair{"0.2", 0.2}, std::pair{"0.55", 0.55},
        std::pair{"0.9", 0.9}, std::pair{"2147483648", 0.9},
        std::pair{"true", 0.8}, std::pair{"\"0.55\"", 0.8}, std::pair{"1e999", 0.8}}) {
    std::ofstream(file, std::ios::binary | std::ios::trunc)
        << "{\"primaryLanguage\":\"zh-CN\",\"" << protocol::kGlassOpacityKey << "\":" << stored << "}";
    loaded = preferences_store::Load(file, error, first_launch);
    ASSERT_TRUE(error.empty()) << error;
    EXPECT_EQ(loaded.at(key), EncodableValue(expected)) << stored;
    EXPECT_EQ(loaded.at(EncodableValue("primaryLanguage")), EncodableValue("zh-CN")) << stored;
  }
}

TEST(PreferencesStore, MalformedOrNonObjectFileReportsInvalidFormat) {
  auto directory = TemporaryDirectory("malformed");
  std::filesystem::create_directories(directory);
  for (const char* content : {"{\"primaryLanguage\":", "[1,2]"}) {
    auto file = directory / "preferences.json";
    std::ofstream(file, std::ios::binary | std::ios::trunc) << content;
    std::string error;
    bool first_launch = true;
    auto loaded = preferences_store::Load(file, error, first_launch);
    EXPECT_FALSE(first_launch);
    EXPECT_NE(error.find("设置文件格式无效"), std::string::npos) << content;
    ASSERT_EQ(loaded.size(), 1u);
    EXPECT_EQ(loaded.at(EncodableValue(protocol::kGlassOpacityKey)), EncodableValue(0.8));
  }
}

TEST(PreferencesStore, WindowGlassKeepsThePreferenceWhenAccessibilityDisablesAcrylic) {
  const EncodableValue opacity(protocol::kGlassOpacityKey);
  const EncodableValue material(protocol::kGlassMaterialKey);
  const EncodableValue opaque(protocol::kPrefersOpaqueGlassKey);
  for (double stored : {0.9, 0.55, 0.2}) {
    const EncodableMap visual{{opacity, EncodableValue(stored)}};
    auto normal = preferences_store::WindowGlass(visual, true, false);
    EXPECT_EQ(normal.at(material), EncodableValue(protocol::kGlassMaterialAcrylic));
    EXPECT_EQ(normal.at(opaque), EncodableValue(false));
    EXPECT_EQ(normal.at(opacity), EncodableValue(stored));
    auto reduced = preferences_store::WindowGlass(visual, true, true);
    EXPECT_EQ(reduced.at(material), EncodableValue(protocol::kGlassMaterialAcrylic));
    EXPECT_EQ(reduced.at(opaque), EncodableValue(true));
    EXPECT_EQ(reduced.at(opacity), EncodableValue(stored));
    auto unsupported = preferences_store::WindowGlass(visual, false, false);
    EXPECT_EQ(unsupported.at(material), EncodableValue(protocol::kGlassMaterialOpaque));
    EXPECT_EQ(unsupported.at(opaque), EncodableValue(true));
    EXPECT_EQ(unsupported.at(opacity), EncodableValue(stored));
  }
}
