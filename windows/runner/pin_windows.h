#ifndef RUNNER_PIN_WINDOWS_H_
#define RUNNER_PIN_WINDOWS_H_

#include <windows.h>

#include <map>
#include <memory>
#include <string>

#include "image_pixels.h"

class PinWindows {
 public:
  PinWindows();
  ~PinWindows();

  void Show(PixelImage image, std::vector<uint8_t> png, POINT origin);
  void SelectAt(POINT point);
  bool CloseSelected();

 private:
  struct Pin;
  static LRESULT CALLBACK Process(HWND window, UINT message, WPARAM wparam, LPARAM lparam);
  std::map<HWND, std::unique_ptr<Pin>> pins_;
  HWND selected_ = nullptr;
};

#endif
