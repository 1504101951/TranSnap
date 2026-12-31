#include "document_flow.h"

#include <algorithm>
#include <string_view>
#include <utility>

namespace document_page {
namespace {

constexpr double kSinglePitch = 1.45;
constexpr double kLeastPitch = 1.3;
constexpr double kHalfLine = 0.55;
constexpr double kSpace = 0.25;
constexpr double kTermGap = 0.3;
constexpr double kShrink = 0.97;
constexpr double kBreakWords = 0.7;
constexpr double kSmallest = 0.2;
constexpr std::wstring_view kClosing =
    L",.;:!?)]}%\u2019\u201D\u2026\u3001\u3002\u3009\u300B\u300D\u300F\u3011\u3015"
    L"\uFF01\uFF05\uFF09\uFF0C\uFF0E\uFF1A\uFF1B\uFF1F\uFF3D\uFF5D";
constexpr std::wstring_view kOpening =
    L"([{\u2018\u201C\u3008\u300A\u300C\u300E\u3010\u3014\uFF08\uFF3B\uFF5B";

bool RightToLeft(wchar_t ch) {
  return (ch >= 0x0590 && ch <= 0x08FF) || (ch >= 0xFB1D && ch <= 0xFEFC);
}

bool Breakable(wchar_t previous, wchar_t next) {
  return (Wide(previous) || Wide(next)) && kClosing.find(next) == std::wstring_view::npos &&
      kOpening.find(previous) == std::wstring_view::npos;
}

int RowOf(const Block& block, int segment) {
  for (size_t index = 0; index < block.rows.size(); ++index) {
    if (segment < block.rows[index].last) return static_cast<int>(index);
  }
  return static_cast<int>(block.rows.size()) - 1;
}

double GapAfter(const Block& block, int segment) {
  const size_t next = static_cast<size_t>(segment) + 1;
  if (next >= block.segments.size()) return 0;
  const auto& current = block.segments[segment];
  if (RowOf(block, segment) == RowOf(block, static_cast<int>(next))) {
    return std::max(0.0, block.segments[next].box.x - current.box.x - current.box.width);
  }
  return current.end < block.segments[next].start ? block.size * kSpace : 0;
}

class Builder {
 public:
  Builder(const Block& block, const Translation& translation) : block_(block) {
    int source = 0;
    for (size_t index = 0; index < translation.terms.size(); ++index) {
      const auto& term = translation.terms[index];
      Copy(source, term.source_start);
      Replace(translation.text.substr(term.target_start, term.target_end - term.target_start),
              static_cast<int>(index));
      source = term.source_end;
      for (size_t segment = 0; segment < block.segments.size(); ++segment) {
        if (block.segments[segment].end != source || pieces_.empty()) continue;
        pieces_.back().gap = std::min(GapAfter(block, static_cast<int>(segment)), block.size * kTermGap);
      }
    }
    Copy(source, static_cast<int>(block.text.size()));
  }

  std::vector<Piece> Take() { return std::move(pieces_); }

 private:
  void Add(Piece piece) {
    piece.breakable = pieces_.empty() || pieces_.back().gap > block_.size * 0.1
        ? pieces_.empty() || kClosing.find(piece.text.front()) == std::wstring_view::npos
        : Breakable(pieces_.back().text.back(), piece.text.front());
    pieces_.push_back(std::move(piece));
  }

  void Copy(int start, int end) {
    for (size_t index = 0; index < block_.segments.size(); ++index) {
      const auto& segment = block_.segments[index];
      const int first = std::max(start, segment.start);
      const int last = std::min(end, segment.end);
      if (first >= last) continue;
      const double share = segment.box.width / (segment.end - segment.start);
      Piece piece;
      piece.text = block_.text.substr(first, last - first);
      piece.source = {segment.box.x + share * (first - segment.start), segment.box.y,
                      share * (last - first), segment.box.height};
      piece.row = RowOf(block_, static_cast<int>(index));
      piece.width = piece.source.width;
      piece.gap = last == segment.end ? GapAfter(block_, static_cast<int>(index)) : 0;
      Add(std::move(piece));
    }
  }

  void Replace(const std::wstring& text, int term) {
    std::wstring word;
    auto flush = [&]() {
      if (word.empty()) return;
      Piece piece;
      piece.text = std::exchange(word, {});
      piece.term = term;
      Add(std::move(piece));
    };
    for (const auto ch : text) {
      if (ch == L' ') {
        flush();
        if (!pieces_.empty() && pieces_.back().term == term) pieces_.back().gap = block_.size * kSpace;
        continue;
      }
      if (!word.empty() && (Wide(ch) || Wide(word.back()))) flush();
      word.push_back(ch);
    }
    flush();
  }

  const Block& block_;
  std::vector<Piece> pieces_;
};

double Left(const Block& block, int line) {
  return block.rows[std::min(static_cast<size_t>(line), block.rows.size() - 1)].rect.x;
}

bool Arrange(const Block& block, double right, double scale, std::vector<Piece>& pieces) {
  bool fits = true;
  int line = 0;
  double x = Left(block, 0);
  size_t start = 0;
  for (size_t index = 0; index < pieces.size(); ++index) {
    if (index > start && x + pieces[index].width > right + 0.5) {
      size_t from = index;
      while (from > start && !pieces[from].breakable) --from;
      if (from == start) from = index;
      start = from;
      x = Left(block, ++line);
      for (size_t moved = from; moved < index; ++moved) {
        pieces[moved].line = line;
        pieces[moved].x = x;
        x += pieces[moved].width + pieces[moved].gap * scale;
      }
    }
    fits = fits && x + pieces[index].width <= right + 0.5;
    pieces[index].line = line;
    pieces[index].x = x;
    x += pieces[index].width + pieces[index].gap * scale;
  }
  return fits;
}

}

bool Reflows(const Block& block, const Translation& translation) {
  return !translation.terms.empty() && !block.segments.empty() &&
      block.rows.back().last == static_cast<int>(block.segments.size()) &&
      std::none_of(block.text.begin(), block.text.end(), RightToLeft);
}

Flow Reflow(const Block& block, const Translation& translation, const Measure& measure) {
  const auto source = Builder(block, translation).Take();
  const double floor = std::max(block.box.y + block.box.height, block.cover.y + block.cover.height);
  const double limit = block.box.x + block.box.width;
  const double preferred = block.pitch > 0 ? block.pitch : block.size * kSinglePitch;

  auto attempt = [&](double right, double scale, bool compress) -> std::pair<Flow, bool> {
    Flow flow{scale, source};
    const double size = block.size * scale;
    for (auto& piece : flow.pieces) {
      piece.width = piece.term < 0 ? piece.source.width * scale : measure(piece.text, size);
    }
    const bool whole = Arrange(block, right, scale, flow.pieces);
    const int last = flow.pieces.empty() ? 0 : flow.pieces.back().line;
    const double end = block.rows.front().center + size * kHalfLine;
    double pitch = preferred;
    if (compress && last > 0) {
      pitch = std::min(preferred, std::max(std::min(preferred, size * kLeastPitch), (floor - end) / last));
    }
    const double overflow = end + pitch * last - floor;
    const double raised = compress ? std::clamp(overflow, 0.0, block.headroom) : 0;
    for (auto& piece : flow.pieces) {
      const bool original = scale == 1 && pitch == preferred && piece.line < static_cast<int>(block.rows.size());
      piece.center = (original ? block.rows[piece.line].center : block.rows.front().center + pitch * piece.line) -
          raised;
    }
    return {std::move(flow), overflow - raised <= 0.5 && (whole || (compress && scale < kBreakWords))};
  };

  if (block.rows.size() > 1) {
    auto [flow, fits] = attempt(std::min(block.rect.x + block.rect.width + block.size * 0.4, limit), 1, false);
    if (fits) return std::move(flow);
  }
  for (double scale = 1;; scale *= kShrink) {
    auto [flow, fits] = attempt(limit, scale, true);
    if (fits || scale < kSmallest) return std::move(flow);
  }
}

std::vector<Stroke> TermStrokes(const Block& block, const Term& term) {
  std::vector<Stroke> strokes;
  for (size_t index = 0; index < block.segments.size(); ++index) {
    const auto& segment = block.segments[index];
    if (segment.start >= term.source_end || segment.end <= term.source_start) continue;
    if (block.strokes[index].empty()) return {};
    if (strokes.empty()) strokes = block.strokes[index];
  }
  return strokes;
}

}
