#ifndef RUNNER_JSON_CODEC_H_
#define RUNNER_JSON_CODEC_H_

#include <flutter/encodable_value.h>

#include <optional>
#include <string>

namespace json_codec {

enum class FloatOverflow { Reject, UseNull };

std::optional<flutter::EncodableValue> Parse(
    const std::string& text, FloatOverflow overflow = FloatOverflow::Reject);

std::string Stringify(const flutter::EncodableValue& value);

}

#endif
