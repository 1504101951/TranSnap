#ifndef RUNNER_WIC_IMAGE_H_
#define RUNNER_WIC_IMAGE_H_

#include <windows.h>
#include <wincodec.h>
#include <winrt/base.h>

#include "image_pixels.h"

namespace image_io {

inline winrt::com_ptr<IWICBitmapSource> Scaled(IWICImagingFactory* factory, PixelImage& image,
                                               int width, int height) {
  winrt::com_ptr<IWICBitmap> bitmap;
  winrt::check_hresult(factory->CreateBitmapFromMemory(
      static_cast<UINT>(image.width), static_cast<UINT>(image.height), GUID_WICPixelFormat32bppPBGRA,
      static_cast<UINT>(image.width * 4), static_cast<UINT>(image.bgra.size()), image.bgra.data(), bitmap.put()));
  if (image.width == width && image.height == height) return bitmap.as<IWICBitmapSource>();
  winrt::com_ptr<IWICBitmapScaler> scaled;
  winrt::check_hresult(factory->CreateBitmapScaler(scaled.put()));
  winrt::check_hresult(scaled->Initialize(bitmap.get(), static_cast<UINT>(width),
                                         static_cast<UINT>(height), WICBitmapInterpolationModeFant));
  return scaled.as<IWICBitmapSource>();
}

inline PixelImage Pixels(IWICBitmapSource* source, int width, int height) {
  PixelImage image(width, height);
  winrt::check_hresult(source->CopyPixels(nullptr, static_cast<UINT>(width * 4),
                                         static_cast<UINT>(image.bgra.size()), image.bgra.data()));
  return image;
}

}

#endif
