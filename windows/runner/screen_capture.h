#ifndef RUNNER_SCREEN_CAPTURE_H_
#define RUNNER_SCREEN_CAPTURE_H_

#include <windows.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "image_pixels.h"

struct Display {
  HMONITOR handle;
  RECT bounds;
  RECT work;
  double scale;
  std::wstring name;
};

std::vector<Display> Displays();
void RequireScreenCaptureSupport();

class ScrollExclusion {
 public:
  ScrollExclusion();
  ~ScrollExclusion();
  ScrollExclusion(const ScrollExclusion&) = delete;
  ScrollExclusion& operator=(const ScrollExclusion&) = delete;
};

class ScreenCapture {
 public:
  explicit ScreenCapture(HMONITOR monitor, bool cursor);
  explicit ScreenCapture(HWND window, bool cursor);
  ~ScreenCapture();

  std::optional<PixelImage> Read(DWORD timeout, std::optional<RECT> region = std::nullopt);
  bool Closed() const;
  static void Exclude(HWND window, bool excluded = true);
  static bool Excluded(HWND window);

 private:
  struct Stream;
  std::unique_ptr<Stream> stream_;
};

#endif
