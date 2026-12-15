#ifndef RUNNER_CHANNEL_VALUES_H_
#define RUNNER_CHANNEL_VALUES_H_

#include <flutter/encodable_value.h>

#include <optional>
#include <stdexcept>

namespace channel_values {

using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;

inline const Value* Find(const Map& map, const char* key) {
  const auto entry = map.find(Value(key));
  return entry == map.end() ? nullptr : &entry->second;
}

template <typename T>
std::optional<T> Get(const Map& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* typed = value ? std::get_if<T>(value) : nullptr;
  return typed ? std::optional<T>(*typed) : std::nullopt;
}

template <typename T>
const T& Require(const Map& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* typed = value ? std::get_if<T>(value) : nullptr;
  if (!typed) throw std::invalid_argument(std::string("缺少有效参数：") + key);
  return *typed;
}

inline const Map& Arguments(const Value* value) {
  static const Map empty;
  const auto* map = value ? std::get_if<Map>(value) : nullptr;
  return map ? *map : empty;
}

}

#endif
