#include "mcp_rpc.h"

#include <gtest/gtest.h>

#include "channel_values.h"
#include "json_codec.h"

namespace {

using namespace mcp;
using channel_values::Require;

Map Decode(const std::string& text) { return std::get<Map>(json_codec::Parse(text).value()); }

Request Call(const std::string& args) { return Parse(Decode(args)); }

}

TEST(McpRpc, NegotiatesVersionsAndPreservesToolOrder) {
  const auto init = Receive(R"({"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"2025-03-26"}})", "1.2");
  const auto response = Decode(init.data);
  EXPECT_EQ(Require<std::string>(response, "id"), "a");
  EXPECT_EQ(Require<std::string>(Require<Map>(response, "result"), "protocolVersion"), "2025-03-26");
  const auto list = Receive(R"({"jsonrpc":"2.0","id":3,"method":"tools/list"})", "1.2");
  const auto schema = Decode(list.data);
  const auto& definitions = Require<List>(Require<Map>(schema, "result"), "tools");
  std::vector<std::string> names;
  for (const auto& tool : definitions) names.push_back(Require<std::string>(std::get<Map>(tool), "name"));
  EXPECT_EQ(names, (std::vector<std::string>{"app", "capture", "snapshot", "act", "drag"}));
  EXPECT_LT(list.data.find("\"window_id\""), list.data.find("\"reference_detail\""));
}

TEST(McpRpc, RejectsInvalidParamsBeforeForwardingAndKeepsTypedRequestIds) {
  for (const auto& args : {R"({"name":"capture","arguments":{"window_id":7,"x":2}})",
                           R"({"name":"app","arguments":{"action":"list","app":"x"}})",
                           R"({"name":"act","arguments":{"action":"click","ref":"@s1:e1","count":3}})",
                           R"({"name":"snapshot","arguments":{"root":"x","window_id":7}})",
                           R"({"name":"snapshot","arguments":{"role":"button","max_depth":5}})",
                           R"({"name":"capture","arguments":{"display_index":true}})",
                           R"({"name":"drag","arguments":{"display_index":0,"path":"M1 1","x":3}})"}) {
    auto response = Receive(std::string(R"({"jsonrpc":"2.0","id":8,"method":"tools/call","params":)") + args + "}", "1");
    ASSERT_EQ(response.kind, Dispatch::Kind::kReply);
    EXPECT_TRUE(Require<bool>(Require<Map>(Decode(response.data), "result"), "isError"));
  }
  const auto call = Receive(R"({"jsonrpc":"2.0","id":"8","method":"tools/call","params":{"name":"capture"}})", "1");
  const auto cancel = Receive(R"({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":8}})", "1");
  EXPECT_EQ(call.kind, Dispatch::Kind::kCall);
  EXPECT_EQ(cancel.kind, Dispatch::Kind::kCancel);
  EXPECT_NE(call.id, cancel.id);
  EXPECT_EQ(Receive("{", "1").kind, Dispatch::Kind::kReply);
}

TEST(McpRpc, SeparatesReadOnlyToolsAndPreservesTypingWhitespace) {
  EXPECT_FALSE(Call(R"({"name":"app","arguments":{"action":"windows"}})").Control());
  EXPECT_FALSE(Call(R"({"name":"snapshot","arguments":{"text":" OK "}})").Control());
  auto window = Call(R"({"name":"capture","arguments":{"window_id":4294967295}})");
  EXPECT_FALSE(window.Control());
  EXPECT_EQ(window.Window(), UINT32_MAX);
  EXPECT_TRUE(Call(R"({"name":"app","arguments":{"action":"open","app":"x"}})").Control());
  auto input = Call(R"({"name":"act","arguments":{"action":"type_text","text":" a\n "}})");
  EXPECT_TRUE(input.Control());
  EXPECT_EQ(input.Text("text"), " a\n ");
  EXPECT_THROW(Call(R"({"name":"act","arguments":{"action":"press_key","app":"a","keys":"ctrl+a","ref":"r"}})"),
               std::invalid_argument);
}

TEST(McpRpc, ProducesImageBeforeMarkdownAndKeepsTablesOnOneRowPerElement) {
  const auto response = Decode(Result(Cell("a\tb\nc"), "YQ==", true));
  const auto& content = Require<List>(response, "content");
  ASSERT_EQ(content.size(), 2u);
  EXPECT_EQ(Require<std::string>(std::get<Map>(content[0]), "mimeType"), "image/png");
  EXPECT_EQ(Require<std::string>(std::get<Map>(content[1]), "text"), "a b c");
}
