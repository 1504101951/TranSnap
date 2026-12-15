#include "video_player.h"

#include <windows.h>

#include <algorithm>
#include <condition_variable>
#include <mutex>
#include <stdexcept>
#include <utility>

#include "channel_work.h"

struct VideoPlayer::Buffer {
  std::mutex mutex;
  std::condition_variable wake;
  bool stop = false;
  int requested = 0;
  std::string error;
  std::shared_ptr<PixelImage> pixels;

  struct Lease {
    std::shared_ptr<PixelImage> pixels;
    FlutterDesktopPixelBuffer frame{};
  };

  static const FlutterDesktopPixelBuffer* Get(size_t, size_t, void* data) {
    auto* buffer = static_cast<Buffer*>(data);
    std::lock_guard lock(buffer->mutex);
    if (!buffer->pixels) return nullptr;
    auto lease = std::make_unique<Lease>();
    lease->pixels = buffer->pixels;
    const auto& image = *lease->pixels;
    lease->frame = {image.bgra.data(), static_cast<size_t>(image.width), static_cast<size_t>(image.height),
                    [](void* context) { std::unique_ptr<Lease> released(static_cast<Lease*>(context)); }, lease.get()};
    return &lease.release()->frame;
  }
};

VideoPlayer::VideoPlayer(flutter::FlutterEngine& engine, std::shared_ptr<video_io::Recording> source)
    : source_(std::move(source)),
      registrar_(::FlutterDesktopRegistrarGetTextureRegistrar(engine.GetRegistrarForPlugin("CaptureVideoPreview"))),
      buffer_(std::make_unique<Buffer>()),
      range_{0, source_->frames} {
  FlutterDesktopTextureInfo info{};
  info.type = kFlutterDesktopPixelBufferTexture;
  info.pixel_buffer_config = {Buffer::Get, buffer_.get()};
  texture_ = ::FlutterDesktopTextureRegistrarRegisterExternalTexture(registrar_, &info);
  if (texture_ < 0) throw std::runtime_error("无法创建视频预览。");
  decoder_ = std::thread([this]() { Decode(); });
}

VideoPlayer::~VideoPlayer() {
  {
    std::lock_guard lock(buffer_->mutex);
    buffer_->stop = true;
  }
  buffer_->wake.notify_one();
  decoder_.join();
  ::FlutterDesktopTextureRegistrarUnregisterExternalTexture(registrar_, texture_, [](void* context) {
    std::unique_ptr<Buffer> buffer(static_cast<Buffer*>(context));
  }, buffer_.release());
}

void VideoPlayer::Decode() {
  const auto initialized = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  try {
    winrt::check_hresult(initialized);
    video_io::Reader reader(source_);
    for (;;) {
      std::unique_lock lock(buffer_->mutex);
      buffer_->wake.wait(lock, [this]() { return buffer_->stop || buffer_->requested >= 0; });
      if (buffer_->stop) break;
      const int next = std::exchange(buffer_->requested, -1);
      lock.unlock();
      auto image = std::make_shared<PixelImage>(reader.Read(next));
      for (size_t i = 0; i < image->bgra.size(); i += 4) std::swap(image->bgra[i], image->bgra[i + 2]);
      lock.lock();
      buffer_->pixels = std::move(image);
      lock.unlock();
      ::FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(registrar_, texture_);
    }
  } catch (...) {
    std::lock_guard lock(buffer_->mutex);
    buffer_->error = channel_work::Error();
  }
  if (SUCCEEDED(initialized)) ::CoUninitialize();
}

double VideoPlayer::Position() const {
  return static_cast<double>(position_ - range_.start) / media_frames::kRate;
}

void VideoPlayer::Toggle() {
  if (playing_) {
    Pause();
    return;
  }
  if (position_ >= range_.end - 1) Seek(range_.start);
  playing_ = true;
  base_ = position_;
  started_ = ::GetTickCount64();
}

void VideoPlayer::Pause() {
  playing_ = false;
}

void VideoPlayer::Seek(int frame) {
  Pause();
  position_ = std::clamp(frame, 0, source_->frames - 1);
  {
    std::lock_guard lock(buffer_->mutex);
    buffer_->requested = position_;
  }
  buffer_->wake.notify_one();
}

void VideoPlayer::Trim(int start, int end) {
  if (start < 0 || end > source_->frames || end <= start) throw std::invalid_argument("请至少保留一帧视频。");
  range_ = {start, end};
  Seek(start);
}

std::string VideoPlayer::Update() {
  std::lock_guard lock(buffer_->mutex);
  if (!buffer_->error.empty()) {
    playing_ = false;
    return std::exchange(buffer_->error, {});
  }
  if (!playing_) return {};
  const int index = base_ + static_cast<int>((::GetTickCount64() - started_) * media_frames::kRate / 1000);
  const int frame = std::min(index, range_.end - 1);
  if (frame != position_) {
    position_ = frame;
    buffer_->requested = frame;
    buffer_->wake.notify_one();
  }
  if (index >= range_.end) playing_ = false;
  return {};
}
