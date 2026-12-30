#ifndef RUNNER_DOCUMENT_PAGE_H_
#define RUNNER_DOCUMENT_PAGE_H_

#include <cstdint>
#include <string>
#include <vector>

#include "image_pixels.h"
#include "ocr_layout.h"

namespace document_page {

struct Color {
  uint8_t blue = 0;
  uint8_t green = 0;
  uint8_t red = 0;

  bool operator==(const Color&) const = default;
};

struct Paragraph {
  std::wstring text;
  std::vector<ocr::Box> lines;
  double size = 0;
  double first_word = 0;
};

struct Block {
  std::wstring text;
  ocr::Box rect;
  ocr::Box first_line;
  double size = 0;
  Color color;
  Color background;
  ocr::Box cover;
  ocr::Box box;
};

std::vector<Paragraph> Paragraphs(const std::vector<ocr::TextLine>& lines, const PixelImage& image);
std::vector<Block> Blocks(const std::vector<Paragraph>& paragraphs, const PixelImage& image);

}

#endif
