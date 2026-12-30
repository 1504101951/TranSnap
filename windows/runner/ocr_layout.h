#ifndef RUNNER_OCR_LAYOUT_H_
#define RUNNER_OCR_LAYOUT_H_

#include <string>
#include <vector>

namespace ocr {

struct Box {
  double x;
  double y;
  double width;
  double height;
};

struct Segment {
  int start;
  int end;
  Box box;
};

struct Block {
  std::wstring text;
  Box box;
  std::vector<Segment> segments;
};

struct Word {
  std::wstring text;
  Box box;
};

struct TextLine {
  std::wstring text;
  std::vector<Word> words;
};

bool IsCjk(wchar_t ch);
size_t Marker(const std::wstring& text);
Box Union(Box a, Box b);
Block Line(const std::wstring& text, const std::vector<Word>& words);
void ReadingOrder(std::vector<Block>& blocks, double tolerance);
std::vector<Block> Paragraphs(std::vector<Block> lines);
std::wstring Markdown(const std::vector<Block>& blocks);

}

#endif
