#ifndef RUNNER_PREFERENCES_STORE_H_
#define RUNNER_PREFERENCES_STORE_H_

#include <flutter/encodable_value.h>

#include <filesystem>
#include <string>

namespace preferences_store {

flutter::EncodableMap Load(const std::filesystem::path& file, std::string& error, bool& first_launch);

flutter::EncodableMap WindowGlass(const flutter::EncodableMap& visual, bool supports_acrylic,
                                 bool prefers_opaque);

bool Save(const std::filesystem::path& file,
          const flutter::EncodableMap& preferences,
          std::string& error);

}

#endif
