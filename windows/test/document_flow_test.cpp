#include "document_flow.h"

#include <gtest/gtest.h>

#include <string>

namespace {

constexpr double kFloorTolerance = 0.5;

double Width(const std::wstring& text, double size) {
  return static_cast<double>(text.size()) * size;
}

document_page::Block TwoRows() {
  document_page::Block block;
  block.text = L"返回 order 列表等待更新";
  const auto add = [&](int start, int end, double x, double y, double width) {
    block.segments.push_back({start, end, {x, y, width, 20}});
  };
  add(0, 1, 20, 20, 20);
  add(1, 2, 40, 20, 20);
  add(3, 8, 66, 20, 50);
  add(9, 10, 122, 20, 20);
  add(10, 11, 142, 20, 20);
  add(11, 12, 20, 50, 20);
  add(12, 13, 40, 50, 20);
  add(13, 14, 60, 50, 20);
  add(14, 15, 80, 50, 20);
  block.rect = {20, 20, 142, 50};
  block.size = 20;
  block.pitch = 30;
  block.rows = {{{20, 20, 142, 20}, 30, 5}, {{20, 50, 80, 20}, 60, 9}};
  block.strokes.resize(block.segments.size());
  block.cover = {18, 18, 146, 54};
  block.box = {20, 18, 180, 60};
  return block;
}

std::wstring Line(const document_page::Flow& flow, int line) {
  std::wstring text;
  for (const auto& piece : flow.pieces) {
    if (piece.line == line) text += piece.text;
  }
  return text;
}

}

TEST(DocumentFlow, KeepsOriginalPiecesAndRowsAroundShorterTerm) {
  const auto block = TwoRows();
  const auto flow = document_page::Reflow(block, {L"返回 订单 列表等待更新", {{3, 8, 3, 5}}}, Width);
  EXPECT_EQ(flow.scale, 1);
  EXPECT_EQ(Line(flow, 0), L"返回订单列表");
  EXPECT_EQ(Line(flow, 1), L"等待更新");
  EXPECT_EQ(flow.pieces[0].x, 20);
  EXPECT_EQ(flow.pieces[0].center, 30);
  EXPECT_EQ(flow.pieces[2].term, 0);
  EXPECT_EQ(flow.pieces[2].x, 66);
  EXPECT_EQ(flow.pieces[4].source.x, 122);
  EXPECT_EQ(flow.pieces[4].x, 112);
  EXPECT_EQ(flow.pieces.back().center, 60);
}

TEST(DocumentFlow, LongTermShrinksInsideBoxWithoutLosingText) {
  const auto block = TwoRows();
  const auto flow = document_page::Reflow(
      block, {L"返回 很长的订单名称说明文字 列表等待更新", {{3, 8, 3, 15}}}, Width);
  EXPECT_LT(flow.scale, 1);
  std::wstring text;
  for (const auto& piece : flow.pieces) {
    text += piece.text;
    EXPECT_LE(piece.x + piece.width, 200 + kFloorTolerance);
    EXPECT_LE(piece.center + block.size * flow.scale / 2, 78 + kFloorTolerance);
  }
  EXPECT_EQ(text, L"返回很长的订单名称说明文字列表等待更新");
}

TEST(DocumentFlow, ClosingPunctuationStaysWithPreviousText) {
  auto block = TwoRows();
  block.text = L"返回 order ，表等待更新";
  const auto flow = document_page::Reflow(block, {L"返回 订单详情 ，表等待更新", {{3, 8, 3, 7}}}, Width);
  for (size_t index = 1; index < flow.pieces.size(); ++index) {
    if (flow.pieces[index].text == L"，") {
      EXPECT_EQ(flow.pieces[index].line, flow.pieces[index - 1].line);
    }
  }
}

TEST(DocumentFlow, SplitsRecognizedWordAroundTermAndRequiresStrokeOnWholeTerm) {
  document_page::Block block;
  block.text = L"用order列";
  block.segments = {{0, 7, {0, 0, 70, 20}}};
  block.rect = block.box = block.cover = {0, 0, 200, 20};
  block.size = 20;
  block.rows = {{{0, 0, 70, 20}, 10, 1}};
  block.strokes = {{{-1, 1}}};
  const document_page::Translation translation{L"用订单列", {{1, 6, 1, 3}}};
  EXPECT_TRUE(document_page::Reflows(block, translation));
  const auto flow = document_page::Reflow(block, translation, Width);
  ASSERT_EQ(flow.pieces.size(), 4u);
  EXPECT_EQ(flow.pieces[0].source.width, 10);
  EXPECT_EQ(flow.pieces[3].source.x, 60);
  EXPECT_EQ(document_page::TermStrokes(block, translation.terms[0]).size(), 1u);
  block.strokes = {{}};
  EXPECT_TRUE(document_page::TermStrokes(block, translation.terms[0]).empty());
  block.text = L"\u0627order列";
  EXPECT_FALSE(document_page::Reflows(block, translation));
}
