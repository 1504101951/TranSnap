#include "document_page.h"

#include <gtest/gtest.h>

#include <algorithm>

namespace {

using document_page::Blocks;
using document_page::Paragraphs;

PixelImage White(int width, int height) {
  PixelImage image(width, height);
  std::fill(image.bgra.begin(), image.bgra.end(), static_cast<uint8_t>(255));
  return image;
}

void Fill(PixelImage& image, int x, int y, int width, int height) {
  for (int row = y; row < y + height; ++row) {
    for (int column = x; column < x + width; ++column) {
      auto* pixel = image.bgra.data() + (row * image.width + column) * 4;
      std::fill(pixel, pixel + 3, static_cast<uint8_t>(0));
    }
  }
}

ocr::TextLine Text(const std::wstring& text, double x, double y, double size = 10) {
  ocr::TextLine line{text, {}};
  for (size_t i = 0; i < text.size(); ++i) {
    line.words.push_back({text.substr(i, 1), {x + static_cast<double>(i) * size, y, size, size}});
  }
  return line;
}

ocr::TextLine Beside(ocr::TextLine first, const ocr::TextLine& second) {
  first.text += second.text;
  first.words.insert(first.words.end(), second.words.begin(), second.words.end());
  return first;
}

std::vector<std::wstring> Join(const std::vector<ocr::TextLine>& lines, const PixelImage& image) {
  std::vector<std::wstring> result;
  for (const auto& paragraph : Paragraphs(lines, image)) result.push_back(paragraph.text);
  return result;
}

using Expected = std::vector<std::wstring>;

}

TEST(DocumentPage, SplitsCellsAtOneAndHalfHeightsOrRule) {
  auto image = White(200, 100);
  EXPECT_EQ(Join({Beside(Text(L"左格", 0, 20), Text(L"右格", 35, 20))}, image), (Expected{L"左格右格"}));
  EXPECT_EQ(Join({Beside(Text(L"左格", 0, 20), Text(L"右格", 35.1, 20))}, image), (Expected{L"左格", L"右格"}));
  Fill(image, 25, 0, 1, 100);
  EXPECT_EQ(Join({Beside(Text(L"左格", 0, 20), Text(L"右格", 32, 20))}, image), (Expected{L"左格", L"右格"}));
}

TEST(DocumentPage, JoinsWrappedLinesUntilGapRuleOrListItem) {
  auto image = White(200, 100);
  EXPECT_EQ(Join({Text(L"这是一句话", 0, 0), Text(L"的后半", 0, 24)}, image), (Expected{L"这是一句话的后半"}));
  EXPECT_EQ(Join({Text(L"这是一句话", 0, 0), Text(L"的后半", 0, 24.1)}, image), (Expected{L"这是一句话", L"的后半"}));
  EXPECT_EQ(Join({Text(L"•第一项", 0, 0), Text(L"•第二项", 0, 14)}, image), (Expected{L"• 第一项", L"• 第二项"}));
  EXPECT_EQ(Join({Text(L"短行", 0, 0), Text(L"很长很长的另一段", 0, 14)}, image),
            (Expected{L"短行", L"很长很长的另一段"}));
  Fill(image, 0, 17, 200, 1);
  EXPECT_EQ(Join({Text(L"这是一句话", 0, 0), Text(L"的后半", 0, 24)}, image), (Expected{L"这是一句话", L"的后半"}));
}

TEST(DocumentPage, KeepsTranslationInsideCellAndAboveNextParagraph) {
  auto image = White(400, 200);
  Fill(image, 10, 10, 300, 1);
  Fill(image, 10, 60, 300, 1);
  Fill(image, 100, 10, 1, 51);
  Fill(image, 21, 26, 28, 8);
  Fill(image, 21, 101, 28, 8);
  const auto blocks = Blocks(Paragraphs({Text(L"单元格", 20, 25), Text(L"正文段", 20, 100),
                                         Text(L"另一段很长的文字", 20, 130)}, image), image);
  ASSERT_EQ(blocks.size(), 3u);
  EXPECT_LE(blocks[0].box.x + blocks[0].box.width, 100);
  EXPECT_LE(blocks[0].box.y + blocks[0].box.height, 60);
  EXPECT_GT(blocks[0].box.y + blocks[0].box.height, 50);
  EXPECT_GE(blocks[0].cover.y, 11);
  EXPECT_EQ(blocks[0].color, (document_page::Color{0, 0, 0}));
  EXPECT_EQ(blocks[0].background, (document_page::Color{255, 255, 255}));
  EXPECT_LE(blocks[1].box.y + blocks[1].box.height, blocks[2].cover.y);
}

TEST(DocumentPage, MeasuresRowPitchAndStrikethroughWithoutMistakingRules) {
  auto image = White(200, 100);
  Fill(image, 0, 5, 30, 1);
  Fill(image, 0, 60, 200, 1);
  const auto blocks = Blocks(Paragraphs({Text(L"这是一句话", 0, 0), Text(L"的后半", 0, 20)}, image), image);
  ASSERT_EQ(blocks.size(), 1u);
  const auto& block = blocks[0];
  ASSERT_EQ(block.rows.size(), 2u);
  EXPECT_EQ(block.rows[0].last, 5);
  EXPECT_EQ(block.rows[1].last, 8);
  EXPECT_EQ(block.pitch, 20);
  EXPECT_EQ(block.strokes[1].size(), 1u);
  EXPECT_EQ(block.strokes[1][0].bottom - block.strokes[1][0].top, 1);
  EXPECT_EQ(block.strokes[4].size(), 0u);
  EXPECT_EQ(block.strokes[6].size(), 0u);
}
