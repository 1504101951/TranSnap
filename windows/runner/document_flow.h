#ifndef RUNNER_DOCUMENT_FLOW_H_
#define RUNNER_DOCUMENT_FLOW_H_

#include <functional>
#include <string>
#include <vector>

#include "document_page.h"

namespace document_page {

inline constexpr double kGlyphCenter = 0.36;

struct Piece {
  std::wstring text;
  ocr::Box source;
  int row = -1;
  int term = -1;
  double width = 0;
  double gap = 0;
  bool breakable = false;
  int line = 0;
  double x = 0;
  double center = 0;
};

struct Flow {
  double scale = 1;
  std::vector<Piece> pieces;
};

using Measure = std::function<double(const std::wstring& text, double size)>;

bool Reflows(const Block& block, const Translation& translation);
Flow Reflow(const Block& block, const Translation& translation, const Measure& measure);
std::vector<Stroke> TermStrokes(const Block& block, const Term& term);

}

#endif
