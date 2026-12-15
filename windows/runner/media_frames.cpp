#include "media_frames.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <stdexcept>

namespace media_frames {
namespace {

constexpr std::array<uint8_t, 8> kSignature{137, 80, 78, 71, 13, 10, 26, 10};

uint32_t Read(const uint8_t* bytes) {
  return (static_cast<uint32_t>(bytes[0]) << 24) | (static_cast<uint32_t>(bytes[1]) << 16) |
         (static_cast<uint32_t>(bytes[2]) << 8) | bytes[3];
}

void Put(uint8_t* target, uint32_t value) {
  for (int index = 3; index >= 0; --index) {
    target[index] = static_cast<uint8_t>(value);
    value >>= 8;
  }
}

uint32_t Update(uint32_t crc, const uint8_t* data, size_t size) {
  static constexpr auto table = [] {
    std::array<uint32_t, 256> result{};
    for (uint32_t value = 0; value < 256; ++value) {
      auto n = value;
      for (int bit = 0; bit < 8; ++bit) n = (n >> 1) ^ ((n & 1) ? 0xEDB88320u : 0u);
      result[value] = n;
    }
    return result;
  }();
  for (size_t i = 0; i < size; ++i) crc = table[(crc ^ data[i]) & 255] ^ (crc >> 8);
  return crc;
}

}

int64_t Timestamp(int64_t frame) {
  return frame * kTicks / kRate;
}

int FrameAt(int64_t ticks) {
  return static_cast<int>((ticks * kRate + kTicks / 2) / kTicks);
}

Animation::Animation(Range selection, int rate, int source_width, int source_height, int max_width)
    : range(selection), fps(rate), width(max_width > 0 ? std::min(max_width, source_width) : source_width) {
  if (rate < 1 || rate > kRate || max_width < 0 || width < 1 || source_height < 1 ||
      range.start < 0 || range.end <= range.start) {
    throw std::invalid_argument("GIF/APNG 帧率须为 1–30，最大宽度须为正整数或不限制。");
  }
  const auto total = static_cast<int64_t>(range.Count()) * fps;
  if (total > 1800 * kRate) {
    throw std::invalid_argument("GIF/APNG最多1800帧，请在截图设置中降低帧率、缩短录制时长或裁剪。");
  }
  count = static_cast<int>((total + kRate - 1) / kRate);
  height = std::max(1, static_cast<int>(std::lround(static_cast<double>(source_height) * width / source_width)));
}

int Animation::Source(int index) const {
  return range.start + index * kRate / fps;
}

int Animation::Delay(int index, int units) const {
  const auto start = std::lround(static_cast<double>(index) * units / fps);
  const auto end = std::lround(std::min(range.Duration(), static_cast<double>(index + 1) / fps) * units);
  return static_cast<int>(std::max(1L, end - start));
}

Apng::Apng(std::ostream& output, int count) : output_(output), remaining_(count) {}

void Apng::Chunk(const char* type, const uint8_t* data, size_t size) {
  uint8_t value[4];
  Put(value, static_cast<uint32_t>(size));
  output_.write(reinterpret_cast<const char*>(value), 4);
  output_.write(type, 4);
  if (size) output_.write(reinterpret_cast<const char*>(data), static_cast<std::streamsize>(size));
  auto crc = Update(0xFFFFFFFF, reinterpret_cast<const uint8_t*>(type), 4);
  Put(value, ~Update(crc, data, size));
  output_.write(reinterpret_cast<const char*>(value), 4);
  if (!output_) throw std::runtime_error("写入 APNG 失败。");
}

void Apng::Add(const std::vector<uint8_t>& png, int milliseconds) {
  if (remaining_ <= 0 || png.size() < 33 || !std::equal(kSignature.begin(), kSignature.end(), png.begin()) ||
      Read(png.data() + 8) != 13 || std::memcmp(png.data() + 12, "IHDR", 4) != 0 ||
      (png[25] != 6 && png[25] != 2)) {
    throw std::runtime_error("无法读取 APNG 源帧。");
  }
  const bool first = header_.empty();
  if (first) {
    output_.write(reinterpret_cast<const char*>(kSignature.data()), 8);
    header_.assign(png.begin() + 16, png.begin() + 29);
    Chunk("IHDR", header_.data(), header_.size());
    uint8_t animation[8]{};
    Put(animation, static_cast<uint32_t>(remaining_));
    Chunk("acTL", animation, sizeof(animation));
  } else if (!std::equal(header_.begin(), header_.end(), png.begin() + 16)) {
    throw std::runtime_error("APNG 帧尺寸或颜色格式发生变化。");
  }
  uint8_t frame[26]{};
  Put(frame, sequence_++);
  std::memcpy(frame + 4, header_.data(), 8);
  Put(frame + 20, (static_cast<uint32_t>(milliseconds) << 16) | 1000);
  Chunk("fcTL", frame, sizeof(frame));
  bool written = false;
  for (size_t pos = 33; pos + 12 <= png.size();) {
    const size_t length = Read(png.data() + pos);
    if (length > png.size() - pos - 12) throw std::runtime_error("PNG 数据不完整。");
    if (std::memcmp(png.data() + pos + 4, "IDAT", 4) == 0) {
      const auto* data = png.data() + pos + 8;
      if (first) {
        Chunk("IDAT", data, length);
      } else {
        std::vector<uint8_t> payload(4 + length);
        Put(payload.data(), sequence_++);
        std::memcpy(payload.data() + 4, data, length);
        Chunk("fdAT", payload.data(), payload.size());
      }
      written = true;
    }
    pos += length + 12;
  }
  if (!written) throw std::runtime_error("PNG 没有有效图像。");
  --remaining_;
}

void Apng::Finish() {
  if (remaining_ || header_.empty()) throw std::runtime_error("APNG 源帧不完整。");
  Chunk("IEND", nullptr, 0);
}

}
