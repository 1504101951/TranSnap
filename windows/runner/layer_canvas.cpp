#include "layer_canvas.h"

#include <algorithm>
#include <cstring>

#include "app_fonts.h"
#include "screen_capture.h"

LayerCanvas::LayerCanvas(int width, int height)
    : width_(width), height_(height), dc_(::CreateCompatibleDC(nullptr), ::DeleteDC),
      bitmap_(nullptr, ::DeleteObject) {
  winrt::check_pointer(dc_.get());
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  bitmap_.reset(winrt::check_pointer(::CreateDIBSection(
      dc_.get(), &info, DIB_RGB_COLORS, &bits_, nullptr, 0)));
  winrt::com_ptr<ID2D1Factory> factory;
  winrt::check_hresult(::D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, factory.put()));
  const auto properties = D2D1::RenderTargetProperties(
      D2D1_RENDER_TARGET_TYPE_SOFTWARE,
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
  winrt::check_hresult(factory->CreateDCRenderTarget(&properties, target_.put()));
  previous_ = ::SelectObject(dc_.get(), bitmap_.get());
}

LayerCanvas::~LayerCanvas() {
  ::SelectObject(dc_.get(), previous_);
}

ID2D1RenderTarget* LayerCanvas::Begin() {
  const RECT bounds{0, 0, width_, height_};
  winrt::check_hresult(target_->BindDC(dc_.get(), &bounds));
  target_->BeginDraw();
  target_->Clear(D2D1::ColorF(0, 0.0f));
  return target_.get();
}

void LayerCanvas::Draw(const PixelImage& image, const D2D1_RECT_F& destination) {
  winrt::com_ptr<ID2D1Bitmap> bitmap;
  winrt::check_hresult(target_->CreateBitmap(
      D2D1::SizeU(static_cast<UINT32>(image.width), static_cast<UINT32>(image.height)),
      image.bgra.data(), static_cast<UINT32>(image.width * 4),
      D2D1::BitmapProperties(target_->GetPixelFormat()), bitmap.put()));
  target_->DrawBitmap(bitmap.get(), destination);
}

void LayerCanvas::Finish() {
  winrt::check_hresult(target_->EndDraw());
}

void LayerCanvas::Present(HWND window, POINT origin, BYTE alpha) const {
  SIZE size{width_, height_};
  POINT source{};
  BLENDFUNCTION blend{AC_SRC_OVER, 0, alpha, AC_SRC_ALPHA};
  winrt::check_bool(::UpdateLayeredWindow(window, nullptr, &origin, &size, dc_.get(), &source,
                                          0, &blend, ULW_ALPHA));
}

HICON LayerCanvas::Icon(bool cursor) const {
  std::unique_ptr<std::remove_pointer_t<HBITMAP>, decltype(&::DeleteObject)> mask(
      winrt::check_pointer(::CreateBitmap(width_, height_, 1, 1, nullptr)), ::DeleteObject);
  ICONINFO info{};
  info.fIcon = !cursor;
  info.xHotspot = static_cast<DWORD>(width_ / 2);
  info.yHotspot = static_cast<DWORD>(height_ / 2);
  info.hbmMask = mask.get();
  info.hbmColor = bitmap_.get();
  ::SelectObject(dc_.get(), previous_);
  const auto result = ::CreateIconIndirect(&info);
  ::SelectObject(dc_.get(), bitmap_.get());
  return winrt::check_pointer(result);
}

void LayerCanvas::DrawCursor(PixelImage& image, HCURSOR cursor, int x, int y) {
  const int left = std::max(0, -x);
  const int right = std::min(width_, image.width - x);
  const int top = std::max(0, -y);
  const int bottom = std::min(height_, image.height - y);
  if (right <= left || bottom <= top) return;
  const auto count = static_cast<size_t>(right - left) * 4;
  auto copy = [&](bool read) {
    for (int row = top; row < bottom; ++row) {
      auto* data = static_cast<uint8_t*>(bits_) + (row * width_ + left) * 4;
      auto* frame = image.bgra.data() + ((y + row) * image.width + x + left) * 4;
      if (read) std::memcpy(data, frame, count);
      else std::memcpy(frame, data, count);
    }
  };
  copy(true);
  ::DrawIconEx(dc_.get(), 0, 0, cursor, width_, height_, 0, nullptr, DI_NORMAL);
  ::GdiFlush();
  copy(false);
}

void LayerCanvas::CopyTo(PixelImage& image) const {
  if (width_ != image.width || height_ != image.height) throw winrt::hresult_invalid_argument();
  std::memcpy(image.bgra.data(), bits_, image.bgra.size());
}

void LayerCanvas::Composite(PixelImage& image, int x, int y) const {
  image.Composite(static_cast<const uint8_t*>(bits_), width_, height_, x, y);
}

void LayerCanvas::Label(const std::wstring& text, RECT bounds, double scale, COLORREF color, bool wrap) {
  app_fonts::Draw(dc_.get(), bounds, text, {app_fonts::Role::kUi, 12, 400}, scale, color,
                  app_fonts::Align::kCenter, wrap);
  ::GdiFlush();
  auto* data = static_cast<uint8_t*>(bits_);
  for (long y = std::max(0L, bounds.top); y < std::min(static_cast<LONG>(height_), bounds.bottom); ++y) {
    for (long x = std::max(0L, bounds.left); x < std::min(static_cast<LONG>(width_), bounds.right); ++x) {
      data[(y * width_ + x) * 4 + 3] = 255;
    }
  }
}

PopupLayer::PopupLayer()
    : window_(winrt::check_pointer(::CreateWindowExW(
          WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_TRANSPARENT,
          L"STATIC", L"", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, ::GetModuleHandleW(nullptr), nullptr)),
          ::DestroyWindow) {
  ScreenCapture::Exclude(window_.get());
}

void PopupLayer::Show(const LayerCanvas& canvas, POINT origin) {
  canvas.Present(window_.get(), origin);
  if (!::IsWindowVisible(window_.get())) ::ShowWindow(window_.get(), SW_SHOWNOACTIVATE);
}

void PopupLayer::Hide() {
  ::ShowWindow(window_.get(), SW_HIDE);
}
