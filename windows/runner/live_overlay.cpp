#include "live_overlay.h"

#include <dwrite.h>

#include <algorithm>
#include <cmath>
#include <utility>

#include "app_fonts.h"
#include "channel_values.h"
#include "text_encoding.h"

namespace {

using channel_values::Require;

winrt::com_ptr<ID2D1SolidColorBrush> Brush(ID2D1RenderTarget* target, UINT32 rgb, float opacity = 1) {
  winrt::com_ptr<ID2D1SolidColorBrush> brush;
  winrt::check_hresult(target->CreateSolidColorBrush(D2D1::ColorF(rgb, opacity), brush.put()));
  return brush;
}

bool Animate() {
  BOOL enabled = TRUE;
  ::SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0);
  return enabled != FALSE;
}

}

struct LiveOverlay::Screen {
  explicit Screen(CaptureSurface surface) : area(surface) {}
  CaptureSurface area;
  PopupLayer panel;
  std::unique_ptr<LayerCanvas> canvas;
  SIZE size{};
  POINT origin{};

  void Present(const std::vector<LivePlate>& plates) {
    const auto& desktop = area.desktop;
    const auto& pixels = area.pixels;
    RECT visible{};
    for (const auto& item : plates) {
      const RECT bounds{item.x, item.y, item.x + item.pixels->width, item.y + item.pixels->height};
      RECT part{};
      if (::IntersectRect(&part, &bounds, &pixels)) ::UnionRect(&visible, &visible, &part);
    }
    if (::IsRectEmpty(&visible)) {
      panel.Hide();
      canvas.reset();
      return;
    }
    const double sx = static_cast<double>(desktop.right - desktop.left) / (pixels.right - pixels.left);
    const double sy = static_cast<double>(desktop.bottom - desktop.top) / (pixels.bottom - pixels.top);
    origin = {desktop.left + std::lround((visible.left - pixels.left) * sx),
              desktop.top + std::lround((visible.top - pixels.top) * sy)};
    const long width = std::max(1L, std::lround((visible.right - visible.left) * sx));
    const long height = std::max(1L, std::lround((visible.bottom - visible.top) * sy));
    if (!canvas || size.cx != width || size.cy != height) {
      canvas = std::make_unique<LayerCanvas>(width, height);
      size = {width, height};
    }
    canvas->Begin();
    for (const auto& item : plates) {
      const RECT bounds{item.x, item.y, item.x + item.pixels->width, item.y + item.pixels->height};
      RECT part{};
      if (!::IntersectRect(&part, &bounds, &pixels)) continue;
      canvas->Draw(*item.pixels, D2D1::RectF(static_cast<float>((bounds.left - visible.left) * sx),
                                            static_cast<float>((bounds.top - visible.top) * sy),
                                            static_cast<float>((bounds.right - visible.left) * sx),
                                            static_cast<float>((bounds.bottom - visible.top) * sy)));
    }
    canvas->Finish();
    panel.Show(*canvas, origin);
  }
};

struct LiveOverlay::Chip {
  std::wstring text;
  RECT bounds;
  double scale;
  PixelImage base;
  PixelImage letters;
  std::vector<RECT> clusters;
  size_t prefix = 0;
  ULONGLONG start = 0;
  std::shared_ptr<PixelImage> rendered;

  Chip(std::wstring label, RECT rect, double dpi, bool dark, size_t previous)
      : text(std::move(label)), bounds(rect), scale(dpi),
        base(rect.right - rect.left, rect.bottom - rect.top), letters(base.width, base.height) {
    const float width = static_cast<float>(base.width);
    const float height = static_cast<float>(base.height);
    const float radius = std::min({static_cast<float>(6 * scale), width / 2, height / 2});
    LayerCanvas canvas(base.width, base.height);
    auto* target = canvas.Begin();
    target->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(0, 0, width, height), radius, radius),
                                 Brush(target, dark ? 0x1C1C1E : 0xF9F9FB).get());
    const float stroke = static_cast<float>(scale);
    if (width > stroke * 4 && height > stroke * 4) {
      const float inset = stroke / 2;
      target->DrawRoundedRectangle(D2D1::RoundedRect(
          D2D1::RectF(inset, inset, width - inset, height - inset), radius - inset, radius - inset),
          Brush(target, dark ? 0xFFFFFF : 0, dark ? 0.14f : 0.10f).get(), stroke);
    }
    canvas.Finish();
    canvas.CopyTo(base);
    const float x = std::min(static_cast<float>(scale * 6), width * 0.12f);
    const float y = std::min(static_cast<float>(scale * 6), height * 0.12f);
    auto layout = app_fonts::FittedBody(text, scale, width - 2 * x, height - 2 * y);
    if (!layout) throw std::runtime_error("无法排版实时译文。");
    target = canvas.Begin();
    target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    target->DrawTextLayout(D2D1::Point2F(x, y), layout.Get(), Brush(target, dark ? 0xF5F5F7 : 0x14141A).get(),
                           D2D1_DRAW_TEXT_OPTIONS_CLIP);
    canvas.Finish();
    canvas.CopyTo(letters);
    std::vector<DWRITE_CLUSTER_METRICS> metrics(text.size());
    UINT32 count = 0;
    winrt::check_hresult(layout->GetClusterMetrics(metrics.data(), static_cast<UINT32>(metrics.size()), &count));
    UINT32 offset = 0;
    for (UINT32 i = 0; i < count; ++i) {
      float left = 0;
      float top = 0;
      DWRITE_HIT_TEST_METRICS hit{};
      winrt::check_hresult(layout->HitTestTextPosition(offset, FALSE, &left, &top, &hit));
      clusters.push_back({std::max(0L, std::lround(x + hit.left)), std::max(0L, std::lround(y + hit.top)),
                          std::min<long>(base.width, std::lround(x + hit.left + hit.width)),
                          std::min<long>(base.height, std::lround(y + hit.top + hit.height))});
      offset += metrics[i].length;
      if (offset <= previous) prefix = clusters.size();
    }
    start = ::GetTickCount64();
  }

  bool Render(ULONGLONG now, bool animate) {
    if (rendered && prefix == clusters.size()) return false;
    const auto count = clusters.size() - prefix;
    const double step = count ? std::min(12.0, 600.0 / static_cast<double>(count)) : 0;
    const double elapsed = static_cast<double>(now - start);
    const bool running = animate && count && elapsed < 180 + step * (count - 1);
    if (!running) prefix = clusters.size();
    auto layer = std::make_shared<PixelImage>(letters);
    for (size_t i = prefix; i < clusters.size(); ++i) {
      const auto progress = std::clamp((elapsed - (i - prefix) * step) / 180, 0.0, 1.0);
      if (progress >= 1) continue;
      const int radius = static_cast<int>(std::lround(3 * scale * (1 - progress)));
      const auto& rect = clusters[i];
      for (int y = rect.top; y < rect.bottom; ++y) {
        for (int x = rect.left; x < rect.right; ++x) {
          auto* pixel = layer->bgra.data() + (y * letters.width + x) * 4;
          if (progress == 0) {
            std::fill_n(pixel, 4, uint8_t{0});
            continue;
          }
          int sum[4]{};
          int samples = 0;
          for (int row = std::max<long>(y - radius, rect.top); row <= std::min<long>(rect.bottom - 1, y + radius); ++row) {
            for (int col = std::max<long>(x - radius, rect.left); col <= std::min<long>(rect.right - 1, x + radius); ++col) {
              const auto* sample = letters.bgra.data() + (row * letters.width + col) * 4;
              for (int c = 0; c < 4; ++c) sum[c] += sample[c];
              ++samples;
            }
          }
          for (int c = 0; c < 4; ++c) pixel[c] = static_cast<uint8_t>(sum[c] * progress / samples);
        }
      }
    }
    rendered = std::make_shared<PixelImage>(base);
    LiveFrames::Composite(*rendered, {{0, 0, std::move(layer)}});
    return running;
  }
};

LiveOverlay::LiveOverlay(const std::vector<CaptureSurface>& surfaces, LiveFrames& frames, bool dark)
    : scale_(surfaces.front().scale), frames_(frames), dark_(dark) {
  for (const auto& area : surfaces) screens_.push_back(std::make_unique<Screen>(area));
}

LiveOverlay::~LiveOverlay() = default;

void LiveOverlay::Apply(const flutter::EncodableList& items) {
  std::vector<std::unique_ptr<Chip>> next;
  for (const auto& item : items) {
    const auto& fields = std::get<flutter::EncodableMap>(item);
    auto text = Utf16FromUtf8(Require<std::string>(fields, "text"));
    const long x = std::lround(Require<double>(fields, "x"));
    const long y = std::lround(Require<double>(fields, "y"));
    const long width = std::lround(Require<double>(fields, "width"));
    const long height = std::lround(Require<double>(fields, "height"));
    if (text.empty() || width <= 1 || height <= 1) continue;
    const RECT rect{x, y, x + width, y + height};
    Chip* best = nullptr;
    double distance = 0;
    for (const auto& chip : chips_) {
      if (!chip || !text.starts_with(chip->text)) continue;
      const auto& old = chip->bounds;
      const double dx = (rect.left + rect.right - old.left - old.right) / 2.0;
      const double dy = (rect.top + rect.bottom - old.top - old.bottom) / 2.0;
      const double gap = std::hypot(dx, dy);
      RECT overlap{};
      if (gap > 0.65 * std::max({width, height, old.right - old.left, old.bottom - old.top}) &&
          !::IntersectRect(&overlap, &rect, &old)) continue;
      if (!best || gap < distance) {
        best = chip.get();
        distance = gap;
      }
    }
    const size_t prefix = best ? best->text.size() : 0;
    if (best) {
      auto& old = *std::find_if(chips_.begin(), chips_.end(), [best](const auto& chip) { return chip.get() == best; });
      if (text == old->text && width == old->base.width && height == old->base.height) {
        old->bounds = rect;
        next.push_back(std::move(old));
        continue;
      }
      old.reset();
    }
    next.push_back(std::make_unique<Chip>(std::move(text), rect, scale_, dark_, prefix));
  }
  chips_ = std::move(next);
  Draw();
}

void LiveOverlay::Refresh(bool dark) {
  dark_ = dark;
  for (auto& chip : chips_) {
    chip = std::make_unique<Chip>(chip->text, chip->bounds, scale_, dark_, chip->text.size());
  }
  Draw();
}

void LiveOverlay::Hide(bool hidden) {
  if (hidden == hidden_) return;
  hidden_ = hidden;
  Draw();
}

void LiveOverlay::Composite(PixelImage& image, RECT display) const {
  if (hidden_) return;
  for (const auto& screen : screens_) {
    RECT intersection{};
    if (screen->canvas && ::IntersectRect(&intersection, &screen->area.desktop, &display)) {
      screen->canvas->Composite(image, screen->origin.x - display.left, screen->origin.y - display.top);
    }
  }
}

void LiveOverlay::Tick() {
  if (animating_) Draw();
}

void LiveOverlay::Draw() {
  animating_ = false;
  std::vector<LivePlate> plates;
  if (!hidden_) {
    const auto now = ::GetTickCount64();
    const bool animate = Animate();
    for (const auto& chip : chips_) {
      if (chip->Render(now, animate)) animating_ = true;
      plates.push_back({chip->bounds.left, chip->bounds.top, chip->rendered});
    }
  }
  for (const auto& screen : screens_) screen->Present(plates);
  frames_.Show(std::move(plates));
}
