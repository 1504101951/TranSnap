#include "capture_run.h"

#include <chrono>
#include <stdexcept>
#include <thread>
#include <utility>

#include "channel_work.h"
#include "image_io.h"

namespace {

constexpr std::chrono::milliseconds kLiveInterval{200};

}

CaptureRun::CaptureRun(CaptureTarget settings)
    : target(std::move(settings)), live(target.live ? std::make_unique<LiveFrames>() : nullptr),
      automatic_(target.automatic) {
  if (!target.click_effect.empty()) clicks_ = std::make_unique<ClickEffects>(target);
}

double CaptureRun::Elapsed() const {
  if (target.recording) return static_cast<double>(frames.load()) / media_frames::kRate;
  return live ? std::chrono::duration<double>(kLiveInterval * frames.load()).count() : 0;
}

void CaptureRun::Pause(bool value) {
  if (clicks_) clicks_->Clear();
  if (!value) {
    automatic_ = target.automatic;
    resume_ = true;
  }
  paused = value;
}

bool CaptureRun::Mouse(UINT message, POINT point) {
  if (paused || stop || cancel) return false;
  if (clicks_) clicks_->Mouse(message, point);
  if (message != WM_MOUSEWHEEL || !target.scrolling || !automatic_) return false;
  point.x -= target.display.bounds.left;
  point.y -= target.display.bounds.top;
  return ::PtInRect(&target.region, point) && automatic_.exchange(false);
}

CaptureResult CaptureRun::Execute(const std::string& id, const Started& started,
                                  const ScrollCapture::Analyze& analyze,
                                  const std::function<void(ScrollUpdate)>& update) {
  using Clock = std::chrono::steady_clock;
  using namespace std::chrono_literals;
  if (live) recognizer.emplace();
  auto source = std::make_unique<CaptureSource>(target);
  CaptureResult result;
  std::unique_ptr<video_io::Writer> writer;
  std::unique_ptr<ScrollCapture> scroll;
  if (target.scrolling) {
    scroll = std::make_unique<ScrollCapture>(id, source->Bounds(), target.display.scale, target.automatic);
  }
  bool ready = false;
  auto origin = Clock::now();
  auto next_sample = origin;
  CapturedCursor cursor;
  uint64_t written_revision = 0;
  std::vector<LivePlate> written_plates;
  unsigned revision = 0;
  try {
    while (!cancel && !stop) {
      const auto current = scroll_revision.load();
      if (paused || (current & 1)) {
        std::this_thread::sleep_for(10ms);
        continue;
      }
      if (revision != current) {
        source = std::make_unique<CaptureSource>(target);
        revision = current;
      }
      if (resume_.exchange(false)) {
        next_sample = Clock::now();
        origin = next_sample - std::chrono::nanoseconds(media_frames::Timestamp(frames) * 100);
        if (scroll) scroll->Resume();
      }
      const auto before = Clock::now();
      const int generation = live ? live->Generation() : 0;
      const bool sampling = generation && before >= next_sample;
      const auto& image = source->Read();
      if (cancel || stop || paused || revision != scroll_revision) continue;
      if (scroll) {
        if (!automatic_) scroll->TakeOver();
        auto progress = scroll->Read(image, analyze, [this, revision]() {
          return !paused && !stop && !cancel && automatic_ && revision == scroll_revision;
        });
        if (cancel) return {};
        if (progress.bottom) paused = true;
        frames = progress.frames;
        if (!ready) {
          ready = true;
          started({});
        }
        if (progress.preview || !progress.hint.empty()) update(std::move(progress));
        std::this_thread::sleep_until(before + 100ms);
        continue;
      }
      if (sampling) {
        live->Submit(generation, source->ForOcr());
        next_sample = before + kLiveInterval;
      }
      if (!target.recording) {
        if (!ready) {
          ready = true;
          started(source->Surfaces());
        }
        ++frames;
        std::this_thread::sleep_until(before + kLiveInterval);
        continue;
      }
      if (!writer) {
        const auto path = std::filesystem::temp_directory_path() / ("TranSnap-" + id + ".mp4");
        result.movie = std::make_shared<video_io::Recording>(path);
        result.movie->width = (image.width + 1) & ~1;
        result.movie->height = (image.height + 1) & ~1;
        writer = std::make_unique<video_io::Writer>(path, result.movie->width, result.movie->height);
        origin = Clock::now();
      }
      if (frames > 0) {
        const auto ticks = std::chrono::duration_cast<std::chrono::nanoseconds>(before - origin).count() / 100;
        const int due = media_frames::FrameAt(ticks);
        while (frames < due && !cancel && !stop && !paused) {
          writer->Repeat(frames);
          ++frames;
        }
        if (cancel || stop || paused) continue;
      }
      auto plates = live ? live->Visible() : std::vector<LivePlate>{};
      if (written_revision && written_revision == source->Revision() && written_plates == plates) {
        writer->Repeat(frames);
      } else {
        const PixelImage* pixels = &image;
        std::optional<PixelImage> canvas;
        const bool include_pointer = live && target.application.empty();
        if (clicks_ || include_pointer || !plates.empty() ||
            image.width != result.movie->width || image.height != result.movie->height) {
          canvas.emplace(result.movie->width, result.movie->height);
          canvas->Place(image, 0, 0);
          if (!plates.empty()) LiveFrames::Composite(*canvas, plates);
          if (include_pointer) cursor.Paint(*canvas, source->Bounds());
          if (clicks_) clicks_->Paint(*canvas);
          pixels = &*canvas;
        }
        writer->Write(*pixels, frames);
        written_revision = source->Revision();
        if (written_revision) written_plates = std::move(plates);
      }
      ++frames;
      if (!ready) {
        ready = true;
        started(live ? source->Surfaces() : std::vector<CaptureSurface>{});
      }
      const auto next = origin + std::chrono::nanoseconds(media_frames::Timestamp(frames) * 100);
      std::this_thread::sleep_until(next);
    }
  } catch (...) {
    if (!ready) throw;
    result.warning = channel_work::Error();
  }
  source.reset();
  if (cancel) return {};
  if (scroll) {
    if (result.warning.empty()) result.warning = scroll->Warning();
    result.image = std::make_shared<PixelImage>(scroll->Image().Finish());
    result.frames = scroll->Image().Frames();
    scroll.reset();
    result.png = std::make_shared<const image_io::Bytes>(image_io::Encode(*result.image));
    if (result.frames == 1 && result.warning.empty()) {
      result.warning = "未检测到有效滚动，当前结果只有一屏。";
    }
  } else if (target.recording) {
    if (!writer || !frames) throw std::runtime_error("未写入有效的录制画面。");
    writer->Finish();
    result.movie->frames = frames;
  }
  return result;
}
