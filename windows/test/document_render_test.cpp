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
  block.rect = {20, 20, 40, 20};
  block.rows = {{block.rect, 30, 0}};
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
      {{0, {L"A translation that is much longer than the original cell text and must shrink"}}});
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

TEST(DocumentRender, UsesSpaceAboveBeforeShrinking) {
  auto layout = Cell();
  layout.blocks[0].box = {20, 18, 100, 24};
  const document_page::Translations translations{{0, {L"two short lines here"}}};
  const auto tight = document_page::Locate(layout, translations).at(0).bounds;
  layout.blocks[0].headroom = 16;
  const auto roomy = document_page::Locate(layout, translations).at(0).bounds;
  EXPECT_GT(roomy.height, tight.height);
  EXPECT_GE(roomy.y, 1);
  EXPECT_LE(roomy.y + roomy.height, 42.5);
}

TEST(DocumentRender, LocatesWholeTranslationAndOnlyReplacedTerm) {
  auto layout = Cell();
  layout.blocks[0].segments = {{0, 1, {20, 20, 20, 20}}, {1, 2, {40, 20, 20, 20}}};
  layout.blocks[0].strokes.resize(2);
  layout.blocks[0].rows[0].last = 2;
  const auto regions = document_page::Locate(layout, {{0, {L"原right", {{1, 2, 1, 6}}}}});
  ASSERT_EQ(regions.size(), 1u);
  const auto& region = regions.at(0);
  ASSERT_EQ(region.source.size(), 1u);
  EXPECT_EQ(region.source[0].x, 40);
  EXPECT_EQ(region.source[0].width, 20);
  ASSERT_EQ(region.target.size(), 1u);
  EXPECT_EQ(region.target[0].x, 40);
  EXPECT_NEAR(region.target[0].x + region.target[0].width, region.bounds.x + region.bounds.width, 0.5);
}

TEST(DocumentRender, CopiesUnchangedOriginalAndReplacesOnlyTerm) {
  const auto result = ::RoInitialize(RO_INIT_MULTITHREADED);
  auto layout = Cell();
  layout.blocks[0].segments = {{0, 1, {20, 20, 20, 20}}, {1, 2, {40, 20, 20, 20}}};
  layout.blocks[0].strokes.resize(2);
  layout.blocks[0].rows[0].last = 2;
  const auto image = document_page::Paint(Page(), layout, {{0, {L"原b", {{1, 2, 1, 2}}}}});
  const auto pixel = [&](int x, int y) { return image.bgra.data() + (y * image.width + x) * 4; };
  for (int x = 22; x < 38; ++x) {
    EXPECT_EQ(pixel(x, 30)[0], 255) << x;
    EXPECT_EQ(pixel(x, 30)[1], 0) << x;
  }
  bool drawn = false;
  for (int y = 20; y < 40; ++y) {
    for (int x = 42; x < 60; ++x) {
      EXPECT_FALSE(pixel(x, y)[0] == 255 && pixel(x, y)[1] == 0) << x << "," << y;
      drawn = drawn || pixel(x, y)[0] < 128;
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
    writer.Add(Page(), D2D1::SizeF(600, 300), Cell(), {{0, {L"译文"}}});
    writer.Add(Page(), D2D1::SizeF(600, 300), Cell(), {{0, {L"第二页"}}});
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
