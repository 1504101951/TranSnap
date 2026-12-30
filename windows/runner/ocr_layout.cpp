#include "ocr_layout.h"

#include <algorithm>
#include <cmath>
#include <cwctype>

namespace ocr {

Box Union(Box a, Box b) {
  const double x = std::min(a.x, b.x);
  const double y = std::min(a.y, b.y);
  return {x, y, std::max(a.x + a.width, b.x + b.width) - x,
          std::max(a.y + a.height, b.y + b.height) - y};
}

bool IsCjk(wchar_t ch) {
  return (ch >= 0x3040 && ch <= 0x30FF) || (ch >= 0x3400 && ch <= 0x9FFF) ||
      (ch >= 0xAC00 && ch <= 0xD7AF) || (ch >= 0xF900 && ch <= 0xFAFF);
}

size_t Marker(const std::wstring& text) {
  if (text.empty()) return 0;
  if (text.front() == L'-' && text.size() > 1 && std::iswdigit(text[1])) return 0;
  if (text.front() == L'•' || text.front() == L'-' || text.front() == L'*') return 1;
  const size_t end = text.find_first_not_of(L"0123456789");
  if (end == 0 || end == std::wstring::npos) return 0;
  if (text[end] == L')') return end + 1;
  if (text[end] != L'.' || (end + 1 < text.size() && std::iswdigit(text[end + 1]))) return 0;
  return end + 1;
}

namespace {

enum class Kind { kSpace, kCjk, kWord, kPunctuation };

Kind Category(wchar_t ch) {
  if (std::iswspace(ch)) return Kind::kSpace;
  if (IsCjk(ch)) return Kind::kCjk;
  if (std::iswalnum(ch) || (ch >= 0x00C0 && ch < 0x2000)) return Kind::kWord;
  return Kind::kPunctuation;
}

bool HasColumns(const Block& line) {
  for (size_t i = 1; i < line.segments.size(); ++i) {
    const auto& prev = line.segments[i - 1].box;
    if (line.segments[i].box.x - (prev.x + prev.width) > line.box.height * 2) return true;
  }
  return false;
}

}

Block Line(const std::wstring& text, const std::vector<Word>& words) {
  Block line{text, {}, {}};
  size_t offset = 0;
  bool first = true;
  for (const auto& word : words) {
    line.box = first ? word.box : Union(line.box, word.box);
    first = false;
    const auto start = text.find(word.text, offset);
    if (start == std::wstring::npos) continue;
    offset = start + word.text.size();
    for (size_t pos = start; pos < offset;) {
      const auto kind = Category(text[pos]);
      size_t end = pos + 1;
      while (end < offset && Category(text[end]) == kind) ++end;
      if (kind != Kind::kSpace) {
        const double unit = word.box.width / static_cast<double>(word.text.size());
        line.segments.push_back({
            static_cast<int>(pos), static_cast<int>(end),
            {word.box.x + static_cast<double>(pos - start) * unit, word.box.y,
             static_cast<double>(end - pos) * unit, word.box.height}});
      }
      pos = end;
    }
  }
  return line;
}

void ReadingOrder(std::vector<Block>& blocks, double tolerance) {
  std::stable_sort(blocks.begin(), blocks.end(), [](const Block& a, const Block& b) {
    return a.box.y < b.box.y;
  });
  for (auto first = blocks.begin(); first != blocks.end();) {
    const auto limit = first->box.y + tolerance;
    const auto end = std::find_if(first, blocks.end(), [limit](const Block& block) {
      return block.box.y > limit;
    });
    std::stable_sort(first, end, [](const Block& a, const Block& b) {
      return a.box.x < b.box.x;
    });
    first = end;
  }
}

std::vector<Block> Paragraphs(std::vector<Block> lines) {
  ReadingOrder(lines, 1);
  std::vector<Block> result;
  Box previous{};
  bool previous_columns = false;
  for (size_t i = 0; i < lines.size(); ++i) {
    auto& line = lines[i];
    if (line.text.empty() || line.box.height <= 0) continue;
    const auto& bounds = line.box;
    const auto gap = bounds.y - (previous.y + previous.height);
    const auto height = std::max(bounds.height, previous.height);
    const bool columns = HasColumns(line) ||
        (i + 1 < lines.size() && std::abs(lines[i + 1].box.y - bounds.y) <= 1) ||
        (std::abs(previous.y - bounds.y) <= 1 && previous.height > 0);
    const bool join = !result.empty() && !columns && !previous_columns &&
        Marker(line.text) == 0 && Marker(result.back().text) == 0 &&
        gap >= -height * 0.25 && gap <= height * 0.8 &&
        std::abs(previous.x - bounds.x) <= height &&
        std::min(previous.height, bounds.height) >= height * 0.65;
    previous = bounds;
    previous_columns = columns;
    if (!join) {
      result.push_back(std::move(line));
      continue;
    }
    auto& paragraph = result.back();
    if (Category(paragraph.text.back()) != Kind::kCjk ||
        Category(line.text.front()) != Kind::kCjk) paragraph.text.push_back(L' ');
    const auto offset = static_cast<int>(paragraph.text.size());
    paragraph.text += line.text;
    paragraph.box = Union(paragraph.box, bounds);
    for (auto segment : line.segments) {
      segment.start += offset;
      segment.end += offset;
      paragraph.segments.push_back(segment);
    }
  }
  return result;
}

std::wstring Markdown(const std::vector<Block>& blocks) {
  std::wstring result;
  bool was_list = false;
  for (const auto& block : blocks) {
    const auto marker = Marker(block.text);
    if (!result.empty()) result += (marker && was_list) ? L"\n" : L"\n\n";
    if (marker) {
      const auto start = block.text.find_first_not_of(L" \t", marker);
      result += marker == 1 ? L"- " : block.text.substr(0, marker - 1) + L". ";
      if (start != std::wstring::npos) result += block.text.substr(start);
    } else {
      result += block.text;
    }
    was_list = marker != 0;
  }
  return result;
}

}
