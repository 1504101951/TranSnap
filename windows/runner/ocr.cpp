#include "ocr.h"

#include <appmodel.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <cmath>
#include <stdexcept>

#include "channel_work.h"
#include "text_encoding.h"
#include "wic_image.h"

namespace ocr {

using winrt::Windows::Media::Ocr::OcrEngine;

Recognizer::Recognizer() {
  try {
    engine_ = OcrEngine::TryCreateFromUserProfileLanguages();
    if (!engine_) {
      auto languages = OcrEngine::AvailableRecognizerLanguages();
      if (languages.Size()) engine_ = OcrEngine::TryCreateFromLanguage(languages.GetAt(0));
    }
  } catch (const winrt::hresult_error& error) {
    UINT32 length = 0;
    const auto missing = ::GetCurrentPackageFullName(&length, nullptr) == APPMODEL_ERROR_NO_PACKAGE;
    throw std::runtime_error("Windows 文字识别启动失败。" + channel_work::Error(error) +
        (missing ? " 当前应用未注册 Windows 包身份。" : ""));
  }
  if (!engine_) throw std::runtime_error("请先在 Windows 语言设置中安装文字识别语言包。");
}

std::vector<TextLine> Recognizer::Lines(PixelImage& source, double origin_x, double origin_y) const {
  using namespace winrt::Windows::Graphics::Imaging;
  const int limit = static_cast<int>(OcrEngine::MaxImageDimension());
  const double scale = std::min(1.0, static_cast<double>(limit) / std::max(source.width, source.height));
  const int width = std::max(1, static_cast<int>(std::lround(source.width * scale)));
  const int height = std::max(1, static_cast<int>(std::lround(source.height * scale)));
  const double sx = static_cast<double>(source.width) / width;
  const double sy = static_cast<double>(source.height) / height;
  winrt::Windows::Storage::Streams::DataWriter writer;
  if (scale == 1) {
    writer.WriteBytes(source.bgra);
  } else {
    auto factory = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory);
    auto scaled = image_io::Scaled(factory.get(), source, width, height);
    auto reduced = image_io::Pixels(scaled.get(), width, height);
    writer.WriteBytes(reduced.bgra);
  }
  auto input = SoftwareBitmap::CreateCopyFromBuffer(
      writer.DetachBuffer(), BitmapPixelFormat::Bgra8, width, height, BitmapAlphaMode::Premultiplied);
  const auto result = engine_.RecognizeAsync(input).get();
  std::vector<TextLine> lines;
  for (const auto& line : result.Lines()) {
    std::vector<Word> words;
    for (const auto& word : line.Words()) {
      const auto rect = word.BoundingRect();
      words.push_back({std::wstring(word.Text()),
                       {origin_x + rect.X * sx, origin_y + rect.Y * sy, rect.Width * sx, rect.Height * sy}});
    }
    if (!words.empty()) lines.push_back({std::wstring(line.Text()), std::move(words)});
  }
  return lines;
}

std::vector<Block> Recognizer::Recognize(PixelImage& source, double origin_x, double origin_y) const {
  std::vector<Block> lines;
  for (const auto& line : Lines(source, origin_x, origin_y)) lines.push_back(Line(line.text, line.words));
  return Paragraphs(std::move(lines));
}

flutter::EncodableList Encode(const std::vector<Block>& blocks) {
  using V = flutter::EncodableValue;
  auto rectangle = [](Box box) {
    return flutter::EncodableMap{{V("x"), V(box.x)}, {V("y"), V(box.y)},
                                 {V("width"), V(box.width)}, {V("height"), V(box.height)}};
  };
  flutter::EncodableList result;
  for (const auto& block : blocks) {
    auto entry = rectangle(block.box);
    entry.emplace(V("text"), V(Utf8FromUtf16(block.text.c_str())));
    flutter::EncodableList segments;
    for (const auto& segment : block.segments) {
      auto item = rectangle(segment.box);
      item.emplace(V("start"), V(segment.start));
      item.emplace(V("end"), V(segment.end));
      segments.emplace_back(std::move(item));
    }
    entry.emplace(V("segments"), V(std::move(segments)));
    result.emplace_back(std::move(entry));
  }
  return result;
}

}
