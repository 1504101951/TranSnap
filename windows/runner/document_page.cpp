#include "document_page.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <map>
#include <optional>
#include <tuple>
#include <utility>

namespace document_page {
namespace {

using ocr::Box;

constexpr int kTolerance = 24;
constexpr double kSolid = 0.98;

double Right(const Box& box) { return box.x + box.width; }
double Bottom(const Box& box) { return box.y + box.height; }

void Append(std::wstring& text, const std::wstring& next) {
  if (!text.empty() && !(Wide(text.back()) && Wide(next.front()))) text.push_back(L' ');
  text += next;
}

int Distance(const Color& a, const Color& b) {
  return std::max({std::abs(a.red - b.red), std::abs(a.green - b.green), std::abs(a.blue - b.blue)});
}

struct Range {
  int first;
  int last;
};

class Raster {
 public:
  explicit Raster(const PixelImage& image) : image_(image) {}

  Range Columns(double left, double right) const { return Clamped(left, right, image_.width); }
  Range Rows(double top, double bottom) const { return Clamped(top, bottom, image_.height); }

  Color At(int x, int y) const {
    const auto* pixel = image_.bgra.data() +
        (static_cast<size_t>(std::clamp(y, 0, image_.height - 1)) * image_.width +
         std::clamp(x, 0, image_.width - 1)) * 4;
    return {pixel[0], pixel[1], pixel[2]};
  }

  double RowInk(int y, Range columns, const Color& background) const {
    int count = 0;
    for (int x = columns.first; x <= columns.last; ++x) count += Distance(At(x, y), background) > kTolerance;
    return static_cast<double>(count) / (columns.last - columns.first + 1);
  }

  double ColumnInk(int x, Range rows, const Color& background) const {
    int count = 0;
    for (int y = rows.first; y <= rows.last; ++y) count += Distance(At(x, y), background) > kTolerance;
    return static_cast<double>(count) / (rows.last - rows.first + 1);
  }

  Color Background(const Box& box) const {
    std::map<std::tuple<int, int, int>, int> counts;
    const auto columns = Columns(box.x - 2, Right(box) + 2);
    const auto rows = Rows(box.y - 2, Bottom(box) + 2);
    auto add = [&](int x, int y) {
      const auto color = At(x, y);
      ++counts[{color.blue, color.green, color.red}];
    };
    for (int x = columns.first; x <= columns.last; ++x) {
      add(x, rows.first);
      add(x, rows.last);
    }
    for (int y = rows.first; y <= rows.last; ++y) {
      add(columns.first, y);
      add(columns.last, y);
    }
    const auto [blue, green, red] = std::max_element(counts.begin(), counts.end(),
        [](const auto& a, const auto& b) { return a.second < b.second; })->first;
    return {static_cast<uint8_t>(blue), static_cast<uint8_t>(green), static_cast<uint8_t>(red)};
  }

  Color Foreground(const Box& box, const Color& background) const {
    Color best = background;
    const auto columns = Columns(box.x, Right(box));
    const auto rows = Rows(box.y, Bottom(box));
    for (int y = rows.first; y <= rows.last; ++y) {
      for (int x = columns.first; x <= columns.last; ++x) {
        const auto color = At(x, y);
        if (Distance(color, background) > Distance(best, background)) best = color;
      }
    }
    return best;
  }

  std::vector<Stroke> Strokes(const Box& box, double center, double size, const Color& background) const {
    const auto columns = Columns(box.x - 1, Right(box) + 1);
    const auto rows = Rows(center - size * 0.3, center + size * 0.7);
    std::vector<Stroke> strokes;
    for (int y = rows.first; y <= rows.last; ++y) {
      if (RowInk(y, columns, background) < kSolid) continue;
      if (!strokes.empty() && strokes.back().bottom == y - center) {
        strokes.back().bottom = y + 1 - center;
      } else {
        strokes.push_back({y - center, y + 1 - center});
      }
    }
    std::erase_if(strokes, [&](const Stroke& stroke) {
      return stroke.bottom - stroke.top > std::max(2.0, size * 0.2);
    });
    return strokes;
  }

  bool Ruled(const Box& first, const Box& second) const {
    const auto background = Background(second);
    if (second.x >= Right(first)) {
      const auto columns = Columns(Right(first), second.x);
      const auto rows = Rows(second.y, Bottom(second));
      for (int x = columns.first; x <= columns.last; ++x) {
        if (ColumnInk(x, rows, background) >= kSolid) return true;
      }
      return false;
    }
    const auto columns = Columns(second.x, second.x + std::min(second.width, second.height * 3));
    const auto rows = Rows(Bottom(first), std::max(Bottom(first), second.y));
    for (int y = rows.first; y <= rows.last; ++y) {
      if (RowInk(y, columns, background) >= kSolid) return true;
    }
    return false;
  }

 private:
  static Range Clamped(double first, double last, int limit) {
    const int start = std::clamp(static_cast<int>(std::floor(first)), 0, limit - 1);
    return {start, std::clamp(static_cast<int>(std::floor(last)), start, limit - 1)};
  }

  const PixelImage& image_;
};

Paragraph Run(const std::vector<ocr::Word>& words) {
  Paragraph run;
  Box box = words.front().box;
  for (const auto& word : words) {
    Append(run.text, word.text);
    box = ocr::Union(box, word.box);
  }
  run.lines = {box};
  run.segments = ocr::Line(run.text, words).segments;
  run.size = box.height;
  run.first_word = words.front().box.width;
  return run;
}

bool Continues(const Paragraph& paragraph, const Paragraph& line, const Raster& raster) {
  const auto& last = paragraph.lines.back();
  const auto& next = line.lines.front();
  const double gap = next.y - Bottom(last);
  const size_t count = paragraph.lines.size();
  if (std::min(paragraph.size, line.size) < std::max(paragraph.size, line.size) * 0.65 ||
      gap < -next.height * 0.3 || gap > next.height * 1.4 || ocr::Marker(line.text) > 0) return false;
  if (count > 1 && gap > last.y - Bottom(paragraph.lines[count - 2]) + next.height * 0.5) return false;
  double right = Right(next);
  for (const auto& box : paragraph.lines) right = std::max(right, Right(box));
  if (right - Right(last) > line.first_word + paragraph.size * 1.5) return false;
  const double offset = next.x - paragraph.lines[std::min<size_t>(1, count - 1)].x;
  const bool indented = count == 1 && offset < 0 && offset >= -paragraph.size * 2.5;
  const bool hanging = count == 1 && offset > 0 && offset <= paragraph.size * 3 &&
      ocr::Marker(paragraph.text) > 0;
  return (std::abs(offset) < paragraph.size || indented || hanging) && !raster.Ruled(last, next);
}

template <typename Ink>
double Edge(double start, int direction, int inside, int reach, Ink ink) {
  const int origin = static_cast<int>(start);
  for (int offset = -inside; offset <= reach; ++offset) {
    const double value = ink(origin + offset * direction);
    if (value >= kSolid || (offset >= 0 && value == 0)) return origin + offset * direction;
  }
  return origin + reach * direction;
}

void AddRows(Block& block, const Paragraph& paragraph, const Raster& raster) {
  size_t next = 0;
  for (const auto& line : paragraph.lines) {
    std::vector<double> centers;
    for (; next < block.segments.size(); ++next) {
      const auto& segment = block.segments[next];
      const double center = segment.box.y + segment.box.height / 2;
      if (center < line.y || center > Bottom(line)) break;
      if (ocr::IsCjk(block.text[segment.start])) centers.push_back(center);
    }
    std::sort(centers.begin(), centers.end());
    block.rows.push_back({line, centers.empty() ? line.y + line.height / 2 : centers[centers.size() / 2],
                          static_cast<int>(next)});
    while (block.strokes.size() < next) {
      block.strokes.push_back(raster.Strokes(block.segments[block.strokes.size()].box,
                                             block.rows.back().center, block.size, block.background));
    }
  }
  block.strokes.resize(block.segments.size());
  if (block.rows.size() > 1) {
    block.pitch = (block.rows.back().center - block.rows.front().center) / static_cast<double>(block.rows.size() - 1);
  }
}

Block Make(const Paragraph& paragraph, const PixelImage& image, const Raster& raster, double page_right) {
  Block block;
  block.text = paragraph.text;
  block.segments = paragraph.segments;
  block.rect = paragraph.lines.front();
  for (const auto& line : paragraph.lines) block.rect = ocr::Union(block.rect, line);
  block.size = paragraph.size;
  block.background = raster.Background(block.rect);
  block.color = raster.Foreground(block.rect, block.background);
  AddRows(block, paragraph, raster);

  const auto& rect = block.rect;
  const int step = static_cast<int>(std::ceil(block.size / 4));
  const auto columns = raster.Columns(rect.x, Right(rect));
  auto row = [&](int y) { return raster.RowInk(y, columns, block.background); };
  const double top = std::max(0.0, Edge(rect.y, -1, step, step * 2, row) + 1);
  const double bottom = std::min<double>(image.height, Edge(Bottom(rect), 1, step, step * 2, row));
  const auto rows = raster.Rows(top, bottom - 1);
  auto column = [&](int x) { return raster.ColumnInk(x, rows, block.background); };
  const double left = std::max(0.0, Edge(rect.x, -1, step, step, column) + 1);
  const double trailing = std::min<double>(image.width, Edge(Right(rect), 1, step, step, column));
  block.cover = {left, top, trailing - left, bottom - top};

  double right = std::max(page_right, Right(rect));
  for (int x = static_cast<int>(trailing); x < right; ++x) {
    if (column(x) == 0) continue;
    right = std::max(Right(rect), x - block.size * 0.4);
    break;
  }
  const auto span = raster.Columns(left, right);
  double floor = std::max(image.height * 0.96, bottom);
  for (int y = static_cast<int>(bottom); y < floor; ++y) {
    if (raster.RowInk(y, span, block.background) == 0) continue;
    floor = std::max(bottom, y - block.size * 0.3);
    break;
  }
  const double ceiling = std::max(0.0, top - block.size * 3);
  for (int y = static_cast<int>(top) - 2; y >= ceiling; --y) {
    const auto ink = raster.RowInk(y, span, block.background);
    if (ink == 0) continue;
    if (ink >= kSolid) block.headroom = std::max(0.0, top - (y + 1) - block.size * 0.3);
    break;
  }
  block.box = {rect.x, top, right - rect.x, floor - top};
  return block;
}

}

bool Wide(wchar_t ch) {
  return ocr::IsCjk(ch) || (ch >= 0x3000 && ch <= 0x303F) || (ch >= 0xFF00 && ch <= 0xFFEF);
}

std::vector<Paragraph> Paragraphs(const std::vector<ocr::TextLine>& lines, const PixelImage& image) {
  const Raster raster(image);
  std::vector<Paragraph> runs;
  for (const auto& line : lines) {
    std::vector<ocr::Word> words;
    for (const auto& word : line.words) {
      if (word.text.empty() || word.box.width <= 0 || word.box.height <= 0) continue;
      if (!words.empty()) {
        const auto& previous = words.back().box;
        const double gap = word.box.x - Right(previous);
        if (gap > std::max(previous.height, word.box.height) * 1.5 || raster.Ruled(previous, word.box)) {
          runs.push_back(Run(words));
          words.clear();
        }
      }
      words.push_back(word);
    }
    if (!words.empty()) runs.push_back(Run(words));
  }
  std::stable_sort(runs.begin(), runs.end(), [](const Paragraph& a, const Paragraph& b) {
    return std::pair(a.lines.front().y, a.lines.front().x) < std::pair(b.lines.front().y, b.lines.front().x);
  });
  std::vector<Paragraph> result;
  for (auto& run : runs) {
    const auto found = std::find_if(result.rbegin(), result.rend(), [&](const Paragraph& paragraph) {
      return Continues(paragraph, run, raster);
    });
    if (found == result.rend()) {
      result.push_back(std::move(run));
      continue;
    }
    Append(found->text, run.text);
    const int offset = static_cast<int>(found->text.size() - run.text.size());
    for (const auto& segment : run.segments) {
      found->segments.push_back({segment.start + offset, segment.end + offset, segment.box});
    }
    found->lines.push_back(run.lines.front());
    found->size = std::max(found->size, run.size);
  }
  return result;
}

std::vector<Block> Blocks(const std::vector<Paragraph>& paragraphs, const PixelImage& image) {
  const Raster raster(image);
  double left = image.width;
  double right = 0;
  for (const auto& paragraph : paragraphs) {
    for (const auto& line : paragraph.lines) {
      left = std::min(left, line.x);
      right = std::max(right, Right(line));
    }
  }
  right = std::min<double>(image.width, std::max(right, image.width - left));
  std::vector<Block> blocks;
  for (const auto& paragraph : paragraphs) blocks.push_back(Make(paragraph, image, raster, right));
  for (auto& block : blocks) {
    std::optional<double> limit;
    for (const auto& other : blocks) {
      if (&other == &block || other.box.x >= Right(block.box) || Right(other.box) <= block.box.x ||
          other.cover.y < Bottom(block.cover)) continue;
      limit = std::min(limit.value_or(other.cover.y), other.cover.y);
    }
    if (!limit) continue;
    block.box.height = std::max(block.cover.height,
                                std::min(block.box.height, *limit - block.size * 0.3 - block.box.y));
  }
  return blocks;
}

}
