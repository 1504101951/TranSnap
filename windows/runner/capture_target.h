#ifndef RUNNER_CAPTURE_TARGET_H_
#define RUNNER_CAPTURE_TARGET_H_

#include <flutter/encodable_value.h>

#include <cstdint>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "screen_capture.h"

struct CaptureTarget {
  Display display;
  RECT region{};
  std::string application;
  bool scrolling = false;
  bool live = false;
  bool recording = true;
  bool automatic = false;
  int delay = 0;
  std::string click_effect;
};

struct ApplicationWindow {
  HWND handle;
  DWORD process;
  std::wstring executable;
  RECT bounds;
};

std::vector<ApplicationWindow> ApplicationWindows(bool include_self = false);
flutter::EncodableList CaptureSources(HWND foreground, const Display& origin);

struct CaptureSurface {
  RECT pixels;
  RECT desktop;
  double scale;
};

struct ApplicationScene {
  struct Layer {
    HWND window;
    RECT bounds;

    bool operator==(const Layer& other) const {
      return window == other.window && ::EqualRect(&bounds, &other.bounds);
    }
  };

  std::vector<Layer> layers;
  uint64_t revision = 0;

  bool Update(std::vector<Layer> next, bool new_pixels) {
    if (!new_pixels && layers == next) return false;
    layers = std::move(next);
    ++revision;
    return true;
  }
};

class CaptureSource {
 public:
  explicit CaptureSource(const CaptureTarget& target);
  ~CaptureSource();
  const PixelImage& Read();
  uint64_t Revision() const;
  const PixelImage& ForOcr();
  RECT Bounds() const;
  std::vector<CaptureSurface> Surfaces() const;

 private:
  struct Source;
  std::unique_ptr<Source> source_;
};

#endif
