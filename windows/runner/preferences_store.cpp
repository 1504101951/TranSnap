#include "preferences_store.h"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <optional>
#include <sstream>
#include <system_error>
#include <utility>

#include "json_codec.h"
#include "protocol.h"
#include "text_encoding.h"
#include "text_file.h"

namespace preferences_store {
namespace {

double ReadGlassOpacity(const flutter::EncodableValue& value) {
  std::optional<double> opacity;
  if (const auto* real = std::get_if<double>(&value)) opacity = *real;
  if (const auto* integer = std::get_if<int32_t>(&value)) opacity = *integer;
  if (const auto* wide = std::get_if<int64_t>(&value)) opacity = static_cast<double>(*wide);
  return opacity && std::isfinite(*opacity)
             ? std::clamp(*opacity, protocol::kGlassOpacityMinimum, protocol::kGlassOpacityMaximum)
             : protocol::kGlassOpacityFallback;
}

}

flutter::EncodableMap Load(const std::filesystem::path& file, std::string& error, bool& first_launch) {
  error.clear();
  flutter::EncodableMap preferences;
  std::error_code code;
  const bool exists = std::filesystem::exists(file, code);
  first_launch = !exists && !code;
  if (exists) {
    std::ifstream stream(file, std::ios::binary);
    if (!stream) {
      error = "无法读取设置文件。";
    } else {
      std::ostringstream buffer;
      buffer << stream.rdbuf();
      auto value = json_codec::Parse(buffer.str(), json_codec::FloatOverflow::UseNull);
      auto* map = value ? std::get_if<flutter::EncodableMap>(&*value) : nullptr;
      if (map) {
        preferences = std::move(*map);
      } else {
        error = "设置文件格式无效：" + Utf8FromUtf16(file.wstring().c_str());
      }
    }
  } else if (code) {
    error = "无法读取设置文件：" + code.message();
  }
  using flutter::EncodableValue;
  if (!preferences.erase(EncodableValue(protocol::kToolbarConfiguredKey))) {
    const auto grid = preferences.find(EncodableValue(protocol::kScreenshotToolbarKey));
    if (grid != preferences.end()) {
      if (auto* columns = std::get_if<flutter::EncodableList>(&grid->second)) {
        for (auto& value : *columns) {
          if (auto* column = std::get_if<flutter::EncodableMap>(&value)) {
            (*column)[EncodableValue("modifiers")] = EncodableValue(flutter::EncodableList{});
          }
        }
      }
    }
  }
  auto& opacity = preferences[flutter::EncodableValue(protocol::kGlassOpacityKey)];
  opacity = flutter::EncodableValue(ReadGlassOpacity(opacity));
  return preferences;
}

flutter::EncodableMap WindowGlass(const flutter::EncodableMap& visual, bool supports_acrylic,
                                 bool prefers_opaque) {
  using flutter::EncodableValue;
  const bool opaque = prefers_opaque || !supports_acrylic;
  const EncodableValue opacity(protocol::kGlassOpacityKey);
  return {
      {opacity, visual.at(opacity)},
      {EncodableValue(protocol::kGlassMaterialKey),
       EncodableValue(supports_acrylic ? protocol::kGlassMaterialAcrylic : protocol::kGlassMaterialOpaque)},
      {EncodableValue(protocol::kPrefersOpaqueGlassKey), EncodableValue(opaque)},
  };
}

bool Save(const std::filesystem::path& file,
          const flutter::EncodableMap& preferences,
          std::string& error) {
  std::error_code code;
  std::filesystem::create_directories(file.parent_path(), code);
  if (code) {
    error = "无法创建设置目录：" + code.message();
    return false;
  }
  auto stored = preferences;
  stored[flutter::EncodableValue(protocol::kToolbarConfiguredKey)] = flutter::EncodableValue(true);
  if (!text_file::WriteAtomically(
          file, json_codec::Stringify(flutter::EncodableValue(stored)))) {
    error = "无法保存设置文件。";
    return false;
  }
  return true;
}

}
