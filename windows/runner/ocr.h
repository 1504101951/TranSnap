#ifndef RUNNER_OCR_H_
#define RUNNER_OCR_H_

#include <windows.h>
#include <unknwn.h>
#include <flutter/encodable_value.h>
#include <winrt/Windows.Media.Ocr.h>

#include "image_pixels.h"
#include "ocr_layout.h"

namespace ocr {

class Recognizer {
 public:
  Recognizer();
  std::vector<TextLine> Lines(PixelImage& image, double origin_x = 0, double origin_y = 0) const;
  std::vector<Block> Recognize(PixelImage& image, double origin_x = 0, double origin_y = 0) const;

 private:
  winrt::Windows::Media::Ocr::OcrEngine engine_{nullptr};
};

flutter::EncodableList Encode(const std::vector<Block>& blocks);

}

#endif
