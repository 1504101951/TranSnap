#include "capture_effects.h"

#include <algorithm>
#include <cmath>

#include "app_fonts.h"
#include "protocol.h"
#include "text_encoding.h"

namespace {

using Brush = winrt::com_ptr<ID2D1SolidColorBrush>;

Brush Solid(ID2D1RenderTarget* target, UINT32 color, float opacity = 1) {
  Brush brush;
  winrt::check_hresult(target->CreateSolidColorBrush(D2D1::ColorF(color, opacity), brush.put()));
  return brush;
}

}

CaptureDecorations::CaptureDecorations(const CaptureTarget& spec, UINT32 accent)
    : display_(spec.display), region_(spec.region), accent_(accent & 0xFFFFFFu) {
  if (!spec.application.empty()) return;
  const RECT& screen = display_.bounds;
  const int width = screen.right - screen.left;
  const int height = screen.bottom - screen.top;
  const RECT desktop{0, 0, width, height};
  if (::EqualRect(&region_, &desktop)) return;
  shade_ = std::make_unique<PopupLayer>();
  LayerCanvas canvas(width, height);
  auto* target = canvas.Begin();
  auto dim = Solid(target, 0, 0.6f);
  const float w = static_cast<float>(width);
  const float h = static_cast<float>(height);
  const auto hole = D2D1::RectF(static_cast<float>(region_.left), static_cast<float>(region_.top),
                                static_cast<float>(region_.right), static_cast<float>(region_.bottom));
  for (auto rect : {D2D1::RectF(0, 0, w, hole.top), D2D1::RectF(0, hole.bottom, w, h),
                    D2D1::RectF(0, hole.top, hole.left, hole.bottom),
                    D2D1::RectF(hole.right, hole.top, w, hole.bottom)}) {
    target->FillRectangle(rect, dim.get());
  }
  auto outline = Solid(target, accent_);
  target->DrawRectangle(hole, outline.get(), static_cast<float>(display_.scale));
  canvas.Finish();
  shade_->Show(canvas, {screen.left, screen.top});
  if (spec.scrolling || !spec.recording) return;
  const int padding = static_cast<int>(std::lround(9 * display_.scale));
  for (size_t i = 0; i < edges_.size(); ++i) {
    auto& edge = edges_[i] = std::make_unique<Edge>();
    const int length = i % 2 ? region_.bottom - region_.top : region_.right - region_.left;
    edge->canvas = std::make_unique<LayerCanvas>(i % 2 ? padding * 2 : length,
                                                 i % 2 ? length : padding * 2);
  }
}

void CaptureDecorations::Flow(double elapsed) {
  if (!edges_[0]) return;
  const float width = static_cast<float>(region_.right - region_.left);
  const float height = static_cast<float>(region_.bottom - region_.top);
  const float scale = static_cast<float>(display_.scale);
  const float perimeter = 2 * (width + height);
  const float arc = perimeter * 0.22f;
  const float head = static_cast<float>(std::fmod(elapsed, 2.4) / 2.4) * perimeter;
  const long inset = std::lround(9 * scale);
  const POINT origin{display_.bounds.left + region_.left, display_.bounds.top + region_.top};
  const POINT corners[] = {{origin.x, origin.y - inset}, {display_.bounds.left + region_.right - inset, origin.y},
                           {origin.x, display_.bounds.top + region_.bottom - inset}, {origin.x - inset, origin.y}};
  float base = 0;
  for (size_t i = 0; i < edges_.size(); ++i) {
    auto& edge = *edges_[i];
    auto* target = edge.canvas->Begin();
    auto brush = Solid(target, accent_);
    const float length = i % 2 ? height : width;
    const auto at = [i, length, pad = static_cast<float>(inset)](float position) {
      if (i > 1) position = length - position;
      return i % 2 ? D2D1::Point2F(pad, position) : D2D1::Point2F(position, pad);
    };
    for (int part = 0; part < 32; ++part) {
      const float alpha = 1 - static_cast<float>(part) / 32;
      const float end = head - arc * (1 - alpha);
      for (float delta : {0.0f, perimeter}) {
        const float b = std::min(length, end + delta - base);
        const float a = std::max(0.0f, end + delta - base - arc / 32);
        if (b <= a) continue;
        for (int glow = 4; glow >= 0; --glow) {
          brush->SetColor(D2D1::ColorF(accent_, alpha * (glow ? 0.085f : 1.0f)));
          target->DrawLine(at(a), at(b), brush.get(), static_cast<float>(2 + 4 * glow) * scale);
        }
      }
    }
    edge.canvas->Finish();
    edge.window.Show(*edge.canvas, corners[i]);
    base += length;
  }
}

void CaptureDecorations::Preview(const ScrollUpdate& update) {
  if (!update.preview) return;
  if (!preview_) preview_ = std::make_unique<PopupLayer>();
  const auto& image = *update.preview;
  const int inset = static_cast<int>(std::lround(4 * display_.scale));
  const int width = image.width + inset * 2;
  const int height = image.height + inset * 2;
  LayerCanvas canvas(width, height);
  auto* target = canvas.Begin();
  const auto rect = D2D1::RectF(0, 0, static_cast<float>(width), static_cast<float>(height));
  auto brush = Solid(target, 0, 0.72f);
  const float pad = static_cast<float>(inset);
  target->FillRoundedRectangle(D2D1::RoundedRect(rect, 2 * pad, 2 * pad), brush.get());
  canvas.Draw(image, D2D1::RectF(pad, pad, rect.right - pad, rect.bottom - pad));
  if (update.marked_height > 0) {
    brush->SetColor(D2D1::ColorF(0xFF3B30, 1.0f));
    const float y = pad + static_cast<float>(update.marked_top);
    target->DrawRectangle(D2D1::RectF(pad, y, rect.right - pad, y + static_cast<float>(update.marked_height)),
                          brush.get(), static_cast<float>(2 * display_.scale));
  }
  canvas.Finish();
  const auto work = display_.work;
  const POINT point{work.right - width - inset * 2, work.bottom - height - 16 * inset};
  preview_->Show(canvas, point);
}

void CaptureDecorations::Hint(const std::string& text, RECT anchor, bool error, bool dark) {
  if (!hint_) hint_ = std::make_unique<PopupLayer>();
  const double scale = display_.scale;
  const auto label = Utf16FromUtf8(text);
  const auto size = app_fonts::Measure(label, {app_fonts::Role::kUi, 12, 400}, scale,
                                       static_cast<int>(std::lround(216 * scale)));
  const long dx = std::lround(12 * scale);
  const long dy = std::lround(5 * scale);
  const long width = size.width + 2 * dx;
  const long height = size.height + 2 * dy;
  LayerCanvas canvas(width, height);
  auto* target = canvas.Begin();
  auto brush = Solid(target, dark ? 0xE5E5EA : 0x2C2C2E);
  const float radius = static_cast<float>(8 * scale);
  target->FillRoundedRectangle(D2D1::RoundedRect(
      D2D1::RectF(0, 0, static_cast<float>(width), static_cast<float>(height)), radius, radius), brush.get());
  canvas.Finish();
  const auto color = error ? dark ? RGB(190, 20, 20) : RGB(255, 117, 108)
                           : dark ? RGB(28, 28, 30) : RGB(255, 255, 255);
  canvas.Label(label, {dx, dy, width - dx, height - dy}, scale, color, true);
  const auto screen = display_.work;
  const auto x = std::clamp((anchor.left + anchor.right - width) / 2, screen.left,
                            std::max(screen.left, screen.right - width));
  const auto above = anchor.top - height - dy;
  hint_->Show(canvas, {x, above >= screen.top ? above : anchor.bottom + dy});
}

void CaptureDecorations::HideHint() {
  if (hint_) hint_->Hide();
}

void CapturedCursor::Paint(PixelImage& frame, RECT bounds) {
  CURSORINFO cursor{};
  cursor.cbSize = sizeof(cursor);
  if (!::GetCursorInfo(&cursor) || !(cursor.flags & CURSOR_SHOWING) ||
      !::PtInRect(&bounds, cursor.ptScreenPos)) return;
  if (cursor.hCursor != cursor_) {
    ICONINFO info{};
    if (!::GetIconInfo(cursor.hCursor, &info)) return;
    BITMAP data{};
    const bool color = info.hbmColor != nullptr;
    const int size = ::GetObjectW(color ? info.hbmColor : info.hbmMask, sizeof(data), &data);
    if (color) ::DeleteObject(info.hbmColor);
    if (info.hbmMask) ::DeleteObject(info.hbmMask);
    if (!size) return;
    canvas_ = std::make_unique<LayerCanvas>(data.bmWidth, color ? data.bmHeight : data.bmHeight / 2);
    hotspot_ = {static_cast<LONG>(info.xHotspot), static_cast<LONG>(info.yHotspot)};
    cursor_ = cursor.hCursor;
  }
  if (canvas_) canvas_->DrawCursor(frame, cursor_, cursor.ptScreenPos.x - bounds.left - hotspot_.x,
                                 cursor.ptScreenPos.y - bounds.top - hotspot_.y);
}

ClickEffects::ClickEffects(const CaptureTarget& target)
    : style_(target.click_effect), bounds_(target.region), scale_(target.display.scale) {
  ::OffsetRect(&bounds_, target.display.bounds.left, target.display.bounds.top);
}

void ClickEffects::Mouse(UINT message, POINT point) {
  std::lock_guard lock(mutex_);
  if (message == WM_LBUTTONUP || message == WM_RBUTTONUP) {
    held_.reset();
    return;
  }
  if (!::PtInRect(&bounds_, point)) return;
  const bool drag = message == WM_MOUSEMOVE;
  if (drag && (!held_ || std::hypot(point.x - held_->point.x, point.y - held_->point.y) < 5 * scale_)) return;
  if (!drag && message != WM_LBUTTONDOWN && message != WM_RBUTTONDOWN) return;
  held_ = Pulse{point, ::GetTickCount64(), drag ? held_->right : message == WM_RBUTTONDOWN, drag};
  events_.push_back(*held_);
}

void ClickEffects::Clear() {
  std::lock_guard lock(mutex_);
  events_.clear();
  held_.reset();
}

void ClickEffects::Paint(PixelImage& frame) {
  const auto now = ::GetTickCount64();
  std::deque<Pulse> pulses;
  {
    std::lock_guard lock(mutex_);
    while (!events_.empty() && now > events_.front().start + 620) events_.pop_front();
    pulses = events_;
    if (held_) pulses.push_back({held_->point, now, held_->right, false});
  }
  if (pulses.empty()) return;
  const int radius = static_cast<int>(std::ceil(42 * scale_));
  if (!sprite_) sprite_ = std::make_unique<LayerCanvas>(radius * 2, radius * 2);
  const auto center = D2D1::Point2F(static_cast<float>(radius), static_cast<float>(radius));
  const float scale = static_cast<float>(scale_);
  const bool minimal = style_ == protocol::kEffectMinimal;
  const bool liquid = style_ == protocol::kEffectLiquid;
  const bool prism = style_ == protocol::kEffectPrism;
  const bool spot = style_ == protocol::kEffectSpotlight;
  for (const auto& pulse : pulses) {
    const float duration = pulse.trail ? 360.0f : liquid ? 620.0f : spot ? 420.0f : 520.0f;
    const float t = static_cast<float>(now > pulse.start ? now - pulse.start : 0) / duration;
    if (t >= 1) continue;
    const float alpha = 1 - t;
    auto* target = sprite_->Begin();
    const auto color = pulse.right ? 0xFF9500u : 0x007AFFu;
    auto brush = Solid(target, color, alpha);
    const float r = scale * (pulse.trail ? 3.5f : minimal ? 11 + 19 * t : 8 + 28 * (1 - alpha * alpha));
    const auto ring = D2D1::Ellipse(center, r, r);
    brush->SetColor(D2D1::ColorF(color, alpha * (pulse.trail ? 0.42f : spot ? 0.36f : 0.12f)));
    target->FillEllipse(ring, brush.get());
    brush->SetColor(D2D1::ColorF(0, 0.55f * alpha));
    target->DrawEllipse(ring, brush.get(), scale * 4);
    brush->SetColor(D2D1::ColorF(0xFFFFFF, 0.92f * alpha));
    target->DrawEllipse(ring, brush.get(), scale * 3);
    brush->SetColor(D2D1::ColorF(color, alpha));
    target->DrawEllipse(ring, brush.get(), scale * (minimal ? 1.5f : 2.2f));
    if (liquid || minimal) {
      const float inner = r * (liquid ? 0.66f : 0.82f);
      target->DrawEllipse(D2D1::Ellipse(center, inner, inner), brush.get(), scale * 1.5f);
    }
    if (spot || liquid) target->FillEllipse(D2D1::Ellipse(center, 4 * scale, 4 * scale), brush.get());
    if (prism) {
      for (int i = 0; i < 8; ++i) {
        const auto a = static_cast<float>(i) * 0.78539816f;
        auto at = [center, a](float d) {
          return D2D1::Point2F(center.x + std::cos(a) * d, center.y + std::sin(a) * d);
        };
        target->DrawLine(at(r * 0.75f), at(r + 4 * scale), brush.get(), 1.5f * scale);
      }
    }
    sprite_->Finish();
    sprite_->Composite(frame, pulse.point.x - bounds_.left - radius, pulse.point.y - bounds_.top - radius);
  }
}
