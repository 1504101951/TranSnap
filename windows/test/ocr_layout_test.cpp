#include "ocr_layout.h"

#include <gtest/gtest.h>

namespace {

ocr::Block Row(const std::wstring& text, double x, double y) {
  return ocr::Line(text, {{text, {x, y, 100, 10}}});
}

}

TEST(OcrLayout, JoinsAlignedLinesAndPreservesSegmentOffsets) {
  auto blocks = ocr::Paragraphs({Row(L"中文API!", 0, 12), Row(L"Hello", 0, 0)});
  ASSERT_EQ(blocks.size(), 1u);
  EXPECT_EQ(blocks[0].text, L"Hello 中文API!");
  EXPECT_EQ(blocks[0].box.height, 22);
  ASSERT_EQ(blocks[0].segments.size(), 4u);
  EXPECT_EQ(blocks[0].segments[2].start, 8);
  EXPECT_EQ(blocks[0].segments[2].end, 11);
  EXPECT_EQ(blocks[0].segments[2].box.y, 12);
}

TEST(OcrLayout, PreservesListItemsAndNormalizesMarkdownMarkers) {
  auto blocks = ocr::Paragraphs({Row(L"• 第一", 0, 0), Row(L"- 二", 0, 12),
                                 Row(L"* 三", 0, 24), Row(L"1) text", 0, 36),
                                 Row(L"12. last", 0, 48)});
  EXPECT_EQ(ocr::Markdown(blocks), L"- 第一\n- 二\n- 三\n1. text\n12. last");
}

TEST(OcrLayout, KeepsNegativeValuesDecimalsAndVersionsAsText) {
  auto lines = std::vector{Row(L"-2°C", 0, 0), Row(L"12.5%", 0, 30),
                           Row(L"1.0.8", 0, 60), Row(L"2)第二项", 0, 90),
                           Row(L"3.第三项", 0, 120)};
  EXPECT_EQ(ocr::Markdown(lines), L"-2°C\n\n12.5%\n\n1.0.8\n\n2. 第二项\n3. 第三项");
}

TEST(OcrLayout, KeepsTableRowsSeparateAndOrdersWithinOnePoint) {
  auto blocks = ocr::Paragraphs({Row(L"right", 120, 0), Row(L"left", 0, 1),
                                 Row(L"row2", 0, 13)});
  EXPECT_EQ(ocr::Markdown(blocks), L"left\n\nright\n\nrow2");
  auto lines = std::vector{Row(L"A", 40, 9), Row(L"B", 0, 10.01)};
  ocr::ReadingOrder(lines, 1);
  EXPECT_EQ(lines.front().text, L"A");
}

TEST(OcrLayout, OrdersBothScreensAtTwoPixelsPerPoint) {
  auto lines = std::vector{Row(L"right", 2910, 10), Row(L"middle", 1020, 12),
                           Row(L"left", 10, 11), Row(L"next", 1, 12.01)};
  ocr::ReadingOrder(lines, 2);
  EXPECT_EQ(lines[0].text, L"left");
  EXPECT_EQ(lines[1].text, L"middle");
  EXPECT_EQ(lines[2].text, L"right");
  EXPECT_EQ(lines[3].text, L"next");
}
