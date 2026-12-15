#ifndef RUNNER_MCP_RPC_H_
#define RUNNER_MCP_RPC_H_

#include <flutter/encodable_value.h>

#include <string>

#include "protocol.h"

namespace mcp {

using V = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;

struct Request {
  std::string tool;
  std::string action;
  Map args;

  bool Control() const;
  bool Has(const char* key) const;
  std::string Text(const char* key, const char* fallback = "") const;
  int Number(const char* key, int fallback = 0) const;
  bool Flag(const char* key, bool fallback = false) const;
  uint32_t Window() const;
};

struct Dispatch {
  enum class Kind { kReply, kCall, kCancel, kIgnore };
  Kind kind;
  std::string id;
  std::string data;
};

inline constexpr size_t kMaxRequest = 1024 * 1024;
inline constexpr size_t kMaxResponse = 32 * 1024 * 1024;

Request Parse(const Map& params);
Dispatch Receive(const std::string& line, const std::string& version);
std::string Reply(const std::string& id, const std::string& data);
std::string Result(const std::string& text, const std::string& png = {}, bool image_first = false);
std::string Error(const std::string& text);
std::string Cell(std::string text);

}

#endif
