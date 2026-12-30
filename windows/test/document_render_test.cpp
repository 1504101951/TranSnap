#include "document_render.h"

#include <gtest/gtest.h>
#include <roapi.h>
#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>

namespace {

document_page::Layout Cell() {
  document_page::Block block;
  block.text = L"原文";
  block.rect = block.first_line = {20, 20, 40, 20};
  block.size = 20;
  block.background = {255, 255, 255};
  block.cover = {18, 18, 44, 24};
  block.box = {20, 18, 100, 40};
  return {400, 200, {block}};
}

PixelImage Page() {
  PixelImage image(400, 200);
  std::fill(image.bgra.begin(), image.bgra.end(), static_cast<uint8_t>(255));
  for (int y = 20; y < 40; ++y) {
    for (int x = 20; x < 60; ++x) {
      auto* pixel = image.bgra.data() + (y * image.width + x) * 4;
      pixel[0] = 255;
      pixel[1] = pixel[2] = 0;
    }
  }
  return image;
}

}

TEST(DocumentRender, CoversOriginalAndKeepsLongTranslationInsideBox) {
  const auto result = ::RoInitialize(RO_INIT_MULTITHREADED);
  const auto image = document_page::Paint(Page(), Cell(),
      {{0, L"A translation that is much longer than the original cell text and must shrink"}});
  bool drawn = false;
  for (int y = 0; y < image.height; ++y) {
    for (int x = 0; x < image.width; ++x) {
      const auto* pixel = image.bgra.data() + (y * image.width + x) * 4;
      EXPECT_FALSE(pixel[0] == 255 && pixel[1] == 0 && pixel[2] == 0) << x << "," << y;
      if (pixel[1] > 200) continue;
      drawn = true;
      EXPECT_TRUE(x >= 19 && x <= 121 && y >= 17 && y <= 59) << x << "," << y;
    }
  }
  EXPECT_TRUE(drawn);
  if (SUCCEEDED(result)) ::RoUninitialize();
}

TEST(DocumentRender, ExportsEveryPageAtOriginalSize) {
  const auto result = ::RoInitialize(RO_INIT_MULTITHREADED);
  const auto file = std::filesystem::temp_directory_path() / L"transnap-document-render.pdf";
  const std::atomic_bool cancelled = false;
  {
    document_page::PdfWriter writer(file);
    writer.Add(Page(), D2D1::SizeF(600, 300), Cell(), {{0, L"译文"}});
    writer.Add(Page(), D2D1::SizeF(600, 300), Cell(), {{0, L"第二页"}});
    ASSERT_TRUE(writer.Finish(cancelled));
  }
  {
    const auto stored = winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(file.wstring()).get();
    const auto pdf = winrt::Windows::Data::Pdf::PdfDocument::LoadFromFileAsync(stored).get();
    ASSERT_EQ(pdf.PageCount(), 2u);
    const auto size = pdf.GetPage(0).Size();
    EXPECT_NEAR(size.Width, 600, 2);
    EXPECT_NEAR(size.Height, 300, 2);
  }
  std::error_code ignored;
  std::filesystem::remove(file, ignored);
  if (SUCCEEDED(result)) ::RoUninitialize();
}
