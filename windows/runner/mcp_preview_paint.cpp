#include "mcp_preview_paint.h"

#include <dwrite.h>

#include <algorithm>
#include <cmath>

#include "app_fonts.h"

namespace mcp {

void PreviewContent::Paint(LayerCanvas& canvas, float width, float height, uint64_t now) const {
  auto* target = canvas.Begin();
  const float unit = static_cast<float>(scale);
  const float inset = static_cast<float>(kPreviewPadding) * unit;
  const float right = inset + width;
  const float bottom = inset + height;
  const auto image = D2D1::RectF(inset, inset, right, bottom);
  const uint32_t label = dark ? 0xffffff : 0x1c1c1e;
  winrt::com_ptr<ID2D1SolidColorBrush> brush;
  winrt::check_hresult(target->CreateSolidColorBrush(D2D1::ColorF(label), brush.put()));
  auto color = [&](uint32_t rgb, float alpha = 1.0f) { brush->SetColor(D2D1::ColorF(rgb, alpha)); };
  auto text = [&](const std::wstring& string, float x, float y, float w, float h, double size, int weight,
                  app_fonts::Align align) {
    if (w <= 0 || string.empty()) return;
    auto layout = app_fonts::SingleLine(string, {app_fonts::Role::kUi, size, weight}, scale, w, h, align);
    if (layout) target->DrawTextLayout(D2D1::Point2F(x, y), layout.Get(), brush.get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
  };
  auto shape = [&](float expansion) {
    return D2D1::RoundedRect(D2D1::RectF(inset - expansion, inset - expansion, right + expansion, bottom + expansion),
                             20 * unit + expansion, 20 * unit + expansion);
  };
  for (int i = 24; i > 0; --i) {
    const auto distance = static_cast<float>(i);
    color(kControlOrange, 0.50f * std::exp(-distance * distance / 72.0f));
    target->DrawRoundedRectangle(shape(distance * unit), brush.get(), unit);
  }
  color(dark ? 0x2a2b2f : 0xf2f2f4);
  const auto card = shape(0);
  target->FillRoundedRectangle(card, brush.get());
  winrt::com_ptr<ID2D1Factory> factory;
  target->GetFactory(factory.put());
  winrt::com_ptr<ID2D1RoundedRectangleGeometry> clip;
  winrt::com_ptr<ID2D1Layer> layer;
  winrt::check_hresult(factory->CreateRoundedRectangleGeometry(card, clip.put()));
  winrt::check_hresult(target->CreateLayer(layer.put()));
  target->PushLayer(D2D1::LayerParameters(image, clip.get()), layer.get());
  if (pixels && placeholder.empty()) {
    canvas.Draw(*pixels, image);
    const auto elapsed = now - marked;
    if (elapsed < 620 && !marks.empty() && !::IsRectEmpty(&source)) {
      const float phase = reduced_motion ? 0 : static_cast<float>(elapsed) / 620;
      auto project = [&](POINT position) {
        return D2D1::Point2F(inset + width * static_cast<float>(position.x - source.left) /
                                         static_cast<float>(source.right - source.left),
                             inset + height * static_cast<float>(position.y - source.top) /
                                          static_cast<float>(source.bottom - source.top));
      };
      color(accent, 1 - phase);
      for (const auto& stroke : marks) {
        if (stroke.empty()) continue;
        if (stroke.size() == 1) {
          const auto radius = (8 + 28 * phase) * unit;
          target->DrawEllipse(D2D1::Ellipse(project(stroke.front()), radius, radius), brush.get(), 2 * unit);
        }
        for (size_t i = 1; i < stroke.size(); ++i) {
          target->DrawLine(project(stroke[i - 1]), project(stroke[i]), brush.get(), 2 * unit);
        }
      }
    }
  } else {
    color(label, 0.75f);
    text(placeholder, inset, inset, width, height, 12, 400, app_fonts::Align::kCenter);
  }
  if (!full && hover) {
    const float x = right - 8 * unit;
    const float y = bottom - 8 * unit;
    for (float offset : {6.0f, 11.0f, 14.0f}) {
      color(0x000000, 0.60f);
      target->DrawLine(D2D1::Point2F(x - offset * unit, y), D2D1::Point2F(x, y - offset * unit), brush.get(), 3 * unit);
      color(0xffffff);
      target->DrawLine(D2D1::Point2F(x - offset * unit, y), D2D1::Point2F(x, y - offset * unit), brush.get(), 1.5f * unit);
    }
  }
  target->PopLayer();
  color(kControlOrange);
  target->DrawRoundedRectangle(shape(0.75f * unit), brush.get(), 1.5f * unit);

  const auto mid = bottom + 26 * unit;
  const auto bar = D2D1::RoundedRect(D2D1::RectF(inset, mid - 18 * unit, right, mid + 18 * unit), 18 * unit, 18 * unit);
  color(dark ? 0x2a2b2f : 0xf2f2f4, opaque ? 1 : 0.87f);
  target->FillRoundedRectangle(bar, brush.get());
  if (!opaque) {
    color(0xffffff, dark ? 0.23f : 0.56f);
    target->DrawRoundedRectangle(bar, brush.get(), unit);
  }
  const auto center = D2D1::Point2F(inset + 15.5f * unit, mid);
  const auto pulse = reduced_motion ? 0.0f : 1 - std::cos(static_cast<float>(now % 1600) * 6.2831853f / 1600);
  const float halo = (6.5f + pulse) * unit;
  color(kControlOrange, 0.30f);
  target->FillEllipse(D2D1::Ellipse(center, halo, halo), brush.get());
  color(kControlOrange);
  target->FillEllipse(D2D1::Ellipse(center, 3.5f * unit, 3.5f * unit), brush.get());
  const auto title_width = width - 141 * unit;
  color(label);
  text(title, inset + 27 * unit, mid - 14 * unit, title_width, 15 * unit, 12, 500, app_fonts::Align::kLeading);
  color(label, 0.70f);
  text(hit == HitPart::kFull ? (full ? L"退出全屏" : L"全屏") : status,
       inset + 27 * unit, mid + unit, title_width, 13 * unit, 10, 400, app_fonts::Align::kLeading);
  const auto zoom = right - 90 * unit;
  color(label, hit == HitPart::kFull ? 0.15f : 0.07f);
  target->FillEllipse(D2D1::Ellipse(D2D1::Point2F(zoom, mid), 14 * unit, 14 * unit), brush.get());
  color(label);
  for (float direction : {-1.0f, 1.0f}) {
    const auto u = direction * unit;
    const auto a = D2D1::Point2F(zoom + 6 * u, mid - 6 * u);
    const auto b = D2D1::Point2F(zoom + 1.5f * u, mid - 1.5f * u);
    const auto tip = full ? b : a;
    const auto offset = (full ? 1 : -1) * 4.5f * u;
    target->DrawLine(a, b, brush.get(), 1.5f * unit);
    target->DrawLine(tip, D2D1::Point2F(tip.x + offset, tip.y), brush.get(), 1.5f * unit);
    target->DrawLine(tip, D2D1::Point2F(tip.x, tip.y - offset), brush.get(), 1.5f * unit);
  }
  const auto stop = right - 68 * unit;
  color(0xff3b30, hit == HitPart::kStop ? 1 : 0.85f);
  target->FillRoundedRectangle(D2D1::RoundedRect(
      D2D1::RectF(stop, mid - 14 * unit, right - 4 * unit, mid + 14 * unit), 14 * unit, 14 * unit), brush.get());
  color(0xffffff);
  target->FillRoundedRectangle(D2D1::RoundedRect(
      D2D1::RectF(stop + 12 * unit, mid - 4 * unit, stop + 20 * unit, mid + 4 * unit), 2 * unit, 2 * unit), brush.get());
  text(L"停止", stop + 28 * unit, mid - 14 * unit, 26 * unit, 28 * unit, 12, 400, app_fonts::Align::kCenter);
  canvas.Finish();
}

}
