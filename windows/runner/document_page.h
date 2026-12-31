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
  std::vector<ocr::Segment> segments;
  double size = 0;
  double first_word = 0;
};

struct Row {
  ocr::Box rect;
  double center = 0;
  int last = 0;
};

struct Stroke {
  double top = 0;
  double bottom = 0;
};

struct Term {
  int source_start = 0;
  int source_end = 0;
  int target_start = 0;
  int target_end = 0;
};

struct Translation {
  std::wstring text;
  std::vector<Term> terms;
};

struct Block {
  std::wstring text;
  ocr::Box rect;
  std::vector<ocr::Segment> segments;
  std::vector<Row> rows;
  std::vector<std::vector<Stroke>> strokes;
  double pitch = 0;
  double size = 0;
  Color color;
  Color background;
  ocr::Box cover;
  double headroom = 0;
  ocr::Box box;
};

bool Wide(wchar_t ch);
std::vector<Paragraph> Paragraphs(const std::vector<ocr::TextLine>& lines, const PixelImage& image);
std::vector<Block> Blocks(const std::vector<Paragraph>& paragraphs, const PixelImage& image);

}

#endif
