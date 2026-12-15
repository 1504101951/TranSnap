#include "mcp_rpc.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <string_view>
#include <utility>

#include "channel_values.h"
#include "json_codec.h"

namespace mcp {
namespace {

using namespace protocol::mcp;
using channel_values::Find;
using channel_values::Get;
using channel_values::Require;
using json_codec::Stringify;

const Map* Schema(const std::string& tool) {
  static const auto schema = json_codec::Parse(kSchema).value();
  for (const auto& definition : Require<List>(std::get<Map>(schema), "tools")) {
    const auto& fields = std::get<Map>(definition);
    if (Require<std::string>(fields, "name") == tool) return &Require<Map>(fields, "inputSchema");
  }
  return nullptr;
}

int64_t Integer(const V& value, const std::string& field) {
  if (const auto* integer = std::get_if<int32_t>(&value)) return *integer;
  if (const auto* large = std::get_if<int64_t>(&value)) return *large;
  const auto* number = std::get_if<double>(&value);
  if (number && *number >= 0 && *number <= UINT32_MAX && std::trunc(*number) == *number) {
    return static_cast<int64_t>(*number);
  }
  throw std::invalid_argument(field + " must be an integer.");
}

void ValidateFields(Request& request, const Map& schema) {
  const auto& properties = Require<Map>(schema, "properties");
  for (const auto& field : Require<List>(schema, "required")) {
    if (!request.args.count(field)) throw std::invalid_argument("Missing argument: " + std::get<std::string>(field));
  }
  for (auto& [key, value] : request.args) {
    const auto& name = std::get<std::string>(key);
    const auto spec = properties.find(key);
    if (spec == properties.end()) throw std::invalid_argument("Unknown argument: " + name);
    const auto& rule = std::get<Map>(spec->second);
    const auto& type = Require<std::string>(rule, "type");
    if (type == "boolean") {
      if (!std::holds_alternative<bool>(value)) throw std::invalid_argument(name + " must be a boolean.");
    } else if (type == "integer") {
      const auto number = Integer(value, name);
      const auto minimum = Get<int>(rule, "minimum").value_or(0);
      const int64_t maximum = name == "window_id" ? static_cast<int64_t>(UINT32_MAX) :
                              Get<int>(rule, "maximum").value_or(std::numeric_limits<int>::max());
      if (number < minimum || number > maximum) {
        throw std::invalid_argument(name + " must be between " + std::to_string(minimum) +
                                    " and " + std::to_string(maximum) + ".");
      }
      if (number <= INT32_MAX) value = V(static_cast<int>(number));
      else value = V(number);
    } else {
      auto* text = std::get_if<std::string>(&value);
      if (!text || text->empty() || text->find('\0') != std::string::npos) {
        throw std::invalid_argument(name + " must be a non-empty string without NUL.");
      }
      if (name != "text" || request.tool != kAct) {
        const auto start = text->find_first_not_of(" \r\n\t");
        if (start == std::string::npos) throw std::invalid_argument(name + " must not be blank.");
        *text = text->substr(start, text->find_last_not_of(" \r\n\t") - start + 1);
      }
      if (const auto* options = Find(rule, "enum")) {
        const auto& choices = std::get<List>(*options);
        if (std::find(choices.begin(), choices.end(), value) == choices.end()) {
          throw std::invalid_argument(name + " must be one of " + Stringify(*options) + ".");
        }
      }
    }
  }
}

void ValidateAction(const Request& request) {
  const auto& action = request.action;
  const bool act = request.tool == kAct;
  const auto has = [&request](const char* name) { return request.Has(name); };
  const auto require = [&has](const char* name) {
    if (!has(name)) throw std::invalid_argument(std::string("Missing argument: ") + name);
  };
  const bool window = has("window_id");
  const bool display = has("display_index");
  const int image = static_cast<int>(window) + static_cast<int>(display);
  const int xy = static_cast<int>(has("x")) + static_cast<int>(has("y"));
  if (request.tool == kCapture) {
    const auto crop = xy + has("width") + has("height");
    if (window && (crop || display || has("reference_detail"))) {
      throw std::invalid_argument("Use window_id alone or use display coordinates.");
    }
    if (crop && (!display || crop != 4)) throw std::invalid_argument("Cropping requires display_index, x, y, width and height.");
    if (!crop && has("reference_detail")) throw std::invalid_argument("reference_detail requires a crop.");
    return;
  }
  if (request.tool == kSnapshot) {
    if (window + has("app") + has("root") > 1) throw std::invalid_argument("Pass only one of app, window_id or root.");
    if ((has("role") || has("text")) && (has("interactive_only") || has("max_depth"))) {
      throw std::invalid_argument("interactive_only and max_depth do not apply when filtering by role or text.");
    }
    return;
  }
  if (request.tool == kDrag) {
    if (image != 1) throw std::invalid_argument("Pass exactly one of window_id or display_index.");
    const auto coords = xy + has("to_x") + has("to_y");
    if (has("path") ? coords != 0 : coords != 4) {
      throw std::invalid_argument("Pass path alone or all four coordinates: x, y, to_x and to_y.");
    }
    return;
  }
  const bool point = image || xy || has("reference_detail");
  if (act && ((point && (image != 1 || xy != 2 || has("ref"))) ||
              (!point && !has("ref") && (action == kClick || action == kScroll)))) {
    throw std::invalid_argument("Pass ref, or x and y with exactly one of window_id or display_index.");
  }
  if (action == kKey && has("app") && (point || has("ref"))) {
    throw std::invalid_argument("Pass an app or a point target for press_key.");
  }
  if (action == kOpen || action == kQuit) require("app");
  if (action == kType) require("text");
  if (action == kKey) require("keys");
  if (action == kScroll) require("direction");
  for (const auto& item : request.args) {
    const auto& field = std::get<std::string>(item.first);
    if (field == "action") continue;
    if (field == "return_screenshot" && request.Control()) continue;
    if (field == "app" && (action == kOpen || action == kQuit || action == kKey)) continue;
    if (field == "background" && action == kOpen) continue;
    if (act && (field == "ref" || field == "display_index" || field == "window_id" ||
                field == "x" || field == "y" || field == "reference_detail")) continue;
    if (action == kClick && (field == "button" || field == "count")) continue;
    if (action == kType && field == "text") continue;
    if (action == kKey && field == "keys") continue;
    if (action == kScroll && (field == "direction" || field == "amount")) continue;
    throw std::invalid_argument(field + " is not valid for " + action + ".");
  }
}

bool ValidId(const V& id) {
  return std::holds_alternative<std::string>(id) || std::holds_alternative<int32_t>(id) ||
         std::holds_alternative<int64_t>(id) || std::holds_alternative<double>(id);
}

Dispatch Failure(const V& id, int code, const std::string& message) {
  return {Dispatch::Kind::kReply, {}, Stringify(V(Map{
      {V("jsonrpc"), V("2.0")}, {V("id"), id},
      {V("error"), V(Map{{V("code"), V(code)}, {V("message"), V(message)}})}}))};
}

V TextContent(const std::string& text) {
  return V(Map{{V("type"), V("text")}, {V("text"), V(text)}});
}

}

bool Request::Control() const {
  return tool == protocol::mcp::kAct || tool == protocol::mcp::kDrag ||
         action == protocol::mcp::kOpen || action == protocol::mcp::kQuit;
}

bool Request::Has(const char* key) const { return Find(args, key) != nullptr; }

std::string Request::Text(const char* key, const char* fallback) const {
  return Get<std::string>(args, key).value_or(fallback);
}

int Request::Number(const char* key, int fallback) const { return Get<int>(args, key).value_or(fallback); }

bool Request::Flag(const char* key, bool fallback) const { return Get<bool>(args, key).value_or(fallback); }

uint32_t Request::Window() const {
  const auto* id = Find(args, "window_id");
  return id ? static_cast<uint32_t>(id->LongValue()) : 0;
}

Request Parse(const Map& params) {
  Request request;
  request.tool = Get<std::string>(params, "name").value_or("");
  const auto* schema = Schema(request.tool);
  if (!schema) throw std::invalid_argument("Unknown tool: " + request.tool);
  if (const auto* args = Find(params, "arguments")) {
    if (!std::holds_alternative<Map>(*args)) throw std::invalid_argument("arguments must be an object.");
    request.args = std::get<Map>(*args);
  }
  ValidateFields(request, *schema);
  request.action = request.Text("action");
  ValidateAction(request);
  return request;
}

std::string Reply(const std::string& id, const std::string& data) {
  return R"({"jsonrpc":"2.0","id":)" + id + R"(,"result":)" + data + "}";
}

std::string Result(const std::string& text, const std::string& png, bool image_first) {
  List content;
  if (!text.empty()) content.emplace_back(TextContent(text));
  if (!png.empty()) {
    content.emplace(image_first ? content.begin() : content.end(),
                    Map{{V("type"), V("image")}, {V("mimeType"), V("image/png")}, {V("data"), V(png)}});
  }
  return Stringify(V(Map{{V("isError"), V(false)}, {V("content"), V(std::move(content))}}));
}

std::string Error(const std::string& text) {
  return Stringify(V(Map{{V("isError"), V(true)}, {V("content"), V(List{TextContent(text)})}}));
}

std::string Cell(std::string text) {
  for (auto& c : text) {
    if (c == '\n' || c == '\r' || c == '\t') c = ' ';
  }
  return text;
}

Dispatch Receive(const std::string& line, const std::string& version) {
  using namespace protocol::mcp;
  const auto raw = line.size() <= kMaxRequest ? json_codec::Parse(line) : std::nullopt;
  if (!raw) return Failure(V(), -32700, "Parse error");
  const auto& message = channel_values::Arguments(&*raw);
  const auto method = Get<std::string>(message, "method");
  const auto* id = Find(message, "id");
  if (!method || Get<std::string>(message, "jsonrpc") != "2.0" || (id && !ValidId(*id))) {
    return Failure(id && ValidId(*id) ? *id : V(), -32600, "Invalid Request");
  }
  const auto& params = channel_values::Arguments(Find(message, "params"));
  if (!id) {
    const auto* cancelled = Find(params, "requestId");
    if (*method == kCancelled && cancelled && ValidId(*cancelled)) {
      return {Dispatch::Kind::kCancel, Stringify(*cancelled), {}};
    }
    return {Dispatch::Kind::kIgnore, {}, {}};
  }
  const auto key = Stringify(*id);
  const auto respond = [&key](const std::string& result) {
    return Dispatch{Dispatch::Kind::kReply, {}, Reply(key, result)};
  };
  if (*method == kPing) return respond("{}");
  if (*method == kToolsList) return respond(kSchema);
  if (*method == kInitialize) {
    constexpr std::string_view versions[] = {"2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"};
    auto negotiated = Get<std::string>(params, "protocolVersion").value_or("");
    if (std::find(std::begin(versions), std::end(versions), negotiated) == std::end(versions)) negotiated = versions[0];
    return respond(Stringify(V(Map{
        {V("protocolVersion"), V(negotiated)}, {V("capabilities"), V(Map{{V("tools"), V(Map{})}})},
        {V("serverInfo"), V(Map{{V("name"), V(kServerName)}, {V("version"), V(version)}})}})));
  }
  if (*method != kCall) return Failure(*id, -32601, "Method not found: " + *method);
  const auto name = Get<std::string>(params, "name").value_or("");
  if (!Schema(name)) return Failure(*id, -32602, "Unknown tool: " + name);
  try {
    Parse(params);
    return {Dispatch::Kind::kCall, key, Stringify(V(params))};
  } catch (const std::invalid_argument& error) {
    return respond(Error(error.what()));
  }
}

}
