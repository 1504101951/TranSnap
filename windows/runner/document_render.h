#ifndef RUNNER_DOCUMENT_RENDER_H_
#define RUNNER_DOCUMENT_RENDER_H_

#include <windows.h>
#include <d2d1_1.h>
#include <documenttarget.h>
#include <winrt/base.h>

#include <atomic>
#include <filesystem>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "document_page.h"

namespace document_page {

struct Layout {
  int width = 0;
  int height = 0;
  std::vector<Block> blocks;
};

using Texts = std::map<int, std::wstring>;

PixelImage Paint(const PixelImage& page, const Layout& layout, const Texts& texts);

class PdfWriter {
 public:
  explicit PdfWriter(const std::filesystem::path& file);
  void Add(const PixelImage& page, D2D1_SIZE_F size, const Layout& layout, const Texts& texts);
  bool Finish(const std::atomic_bool& cancelled);

 private:
  winrt::com_ptr<ID2D1DeviceContext> context_;
  winrt::com_ptr<IPrintDocumentPackageTarget> target_;
  std::shared_ptr<std::atomic<PrintDocumentPackageCompletion>> completion_;
  winrt::com_ptr<ID2D1PrintControl> control_;
};

}

#endif
