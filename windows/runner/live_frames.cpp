#include "live_frames.h"

#include <utility>

void LiveFrames::Change(int generation) {
  std::lock_guard lock(mutex_);
  generation_ = generation;
  pending_.reset();
  previous_.reset();
  plates_.clear();
}

void LiveFrames::Close() {
  std::lock_guard lock(mutex_);
  closed_ = true;
  pending_.reset();
  previous_.reset();
  plates_.clear();
  ready_.notify_one();
}

int LiveFrames::Generation() const {
  std::lock_guard lock(mutex_);
  return generation_;
}

bool LiveFrames::Submit(int generation, const PixelImage& pixels) {
  std::lock_guard lock(mutex_);
  if (closed_ || !generation || generation != generation_ || pending_ || recognizing_) return false;
  if (previous_ && previous_->width == pixels.width && previous_->height == pixels.height &&
      previous_->bgra == pixels.bgra) return false;
  pending_ = Frame{generation, pixels};
  ready_.notify_one();
  return true;
}

std::optional<LiveFrames::Frame> LiveFrames::Next() {
  std::unique_lock lock(mutex_);
  ready_.wait(lock, [this]() { return closed_ || pending_.has_value(); });
  if (closed_) return std::nullopt;
  recognizing_ = true;
  return std::exchange(pending_, std::nullopt);
}

bool LiveFrames::Complete(Frame frame, bool recognized) {
  std::lock_guard lock(mutex_);
  recognizing_ = false;
  if (closed_ || frame.generation != generation_) return false;
  if (recognized) previous_ = std::move(frame.pixels);
  else previous_.reset();
  return true;
}

void LiveFrames::Show(std::vector<LivePlate> plates) {
  std::lock_guard lock(mutex_);
  if (!closed_ && generation_) plates_ = std::move(plates);
}

std::vector<LivePlate> LiveFrames::Visible() const {
  std::lock_guard lock(mutex_);
  return plates_;
}

void LiveFrames::Composite(PixelImage& canvas, const std::vector<LivePlate>& plates) {
  for (const auto& plate : plates) {
    const auto& image = *plate.pixels;
    canvas.Composite(image.bgra.data(), image.width, image.height, plate.x, plate.y);
  }
}
