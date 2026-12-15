#ifndef RUNNER_LAYER_CANVAS_H_
#define RUNNER_LAYER_CANVAS_H_

#include <windows.h>
#include <d2d1.h>
#include <winrt/base.h>

#include <memory>

#include "image_pixels.h"

class LayerCanvas {
 public:
  LayerCanvas(int width, int height);
  ~LayerCanvas();
  LayerCanvas(const LayerCanvas&) = delete;
  LayerCanvas& operator=(const LayerCanvas&) = delete;

  ID2D1RenderTarget* Begin();
  void Draw(const PixelImage& image, const D2D1_RECT_F& destination);
  void Finish();
  void Present(HWND window, POINT origin, BYTE alpha = 255) const;
  HICON Icon(bool cursor) const;
  void DrawCursor(PixelImage& image, HCURSOR cursor, int x, int y);
  void CopyTo(PixelImage& image) const;
  void Composite(PixelImage& image, int x, int y) const;
  void Label(const std::wstring& text, RECT bounds, double scale, COLORREF color, bool wrap);

 private:
  int width_;
  int height_;
  std::unique_ptr<std::remove_pointer_t<HDC>, decltype(&::DeleteDC)> dc_;
  std::unique_ptr<std::remove_pointer_t<HBITMAP>, decltype(&::DeleteObject)> bitmap_;
  void* bits_ = nullptr;
  HGDIOBJ previous_ = nullptr;
  winrt::com_ptr<ID2D1DCRenderTarget> target_;
};

class PopupLayer {
 public:
  PopupLayer();
  PopupLayer(const PopupLayer&) = delete;
  PopupLayer& operator=(const PopupLayer&) = delete;
  void Show(const LayerCanvas& canvas, POINT origin);
  void Hide();
  HWND Handle() const { return window_.get(); }

 private:
  std::unique_ptr<std::remove_pointer_t<HWND>, decltype(&::DestroyWindow)> window_;
};

#endif
