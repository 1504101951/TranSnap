#include "document_render.h"

#include <d3d11.h>
#include <dwrite.h>
#include <dxgi.h>
#include <ocidl.h>
#include <shlwapi.h>
#include <wincodec.h>

#include <algorithm>
#include <stdexcept>
#include <utility>

#include "document_flow.h"
#include "wic_image.h"

namespace winrt {

template <>
bool is_guid_of<IPrintDocumentPackageStatusEvent>(const guid& id) noexcept {
  return is_guid_of<IPrintDocumentPackageStatusEvent, IDispatch>(id);
}

}

namespace document_page {
namespace {

constexpr wchar_t kFamily[] = L"Segoe UI";
constexpr wchar_t kLocale[] = L"zh-cn";
constexpr wchar_t kPrinter[] = L"Microsoft Print to PDF";
constexpr float kUnbounded = 100000;
constexpr double kLineHeight = 1.2;
constexpr DWORD kPollInterval = 100;
constexpr ULONGLONG kPrintTimeout = 120000;

using Completion = std::atomic<PrintDocumentPackageCompletion>;

struct Status : winrt::implements<Status, IPrintDocumentPackageStatusEvent> {
  explicit Status(std::shared_ptr<Completion> completion) : completion_(std::move(completion)) {}

  IFACEMETHODIMP PackageStatusUpdated(PrintDocumentPackageStatus* status) noexcept override {
    if (status) *completion_ = status->Completion;
    return S_OK;
  }
  IFACEMETHODIMP GetTypeInfoCount(UINT*) noexcept override { return E_NOTIMPL; }
  IFACEMETHODIMP GetTypeInfo(UINT, LCID, ITypeInfo**) noexcept override { return E_NOTIMPL; }
  IFACEMETHODIMP GetIDsOfNames(REFIID, LPOLESTR*, UINT, LCID, DISPID*) noexcept override { return E_NOTIMPL; }
  IFACEMETHODIMP Invoke(DISPID, REFIID, LCID, WORD, DISPPARAMS*, VARIANT*, EXCEPINFO*, UINT*) noexcept override {
    return E_NOTIMPL;
  }

 private:
  std::shared_ptr<Completion> completion_;
};

struct Fitted {
  winrt::com_ptr<IDWriteTextLayout> text;
  float y;
  double slack;
};

D2D1_COLOR_F Fill(const Color& color) {
  return D2D1::ColorF(color.red / 255.0f, color.green / 255.0f, color.blue / 255.0f);
}

D2D1_RECT_F Rect(const ocr::Box& box) {
  return D2D1::RectF(static_cast<float>(box.x), static_cast<float>(box.y),
                     static_cast<float>(box.x + box.width), static_cast<float>(box.y + box.height));
}

winrt::com_ptr<IDWriteTextLayout> TextLayout(IDWriteFactory* factory, const std::wstring& text, double size,
                                             float width) {
  winrt::com_ptr<IDWriteTextFormat> format;
  winrt::check_hresult(factory->CreateTextFormat(
      kFamily, nullptr, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
      static_cast<float>(size), kLocale, format.put()));
  winrt::com_ptr<IDWriteTextLayout> layout;
  winrt::check_hresult(factory->CreateTextLayout(
      text.c_str(), static_cast<UINT32>(text.size()), format.get(), width, kUnbounded, layout.put()));
  return layout;
}

DWRITE_LINE_METRICS FirstLine(IDWriteTextLayout* layout) {
  UINT32 count = 0;
  const auto sized = layout->GetLineMetrics(nullptr, 0, &count);
  if (sized != E_NOT_SUFFICIENT_BUFFER) winrt::check_hresult(sized);
  std::vector<DWRITE_LINE_METRICS> lines(std::max(1u, count));
  winrt::check_hresult(layout->GetLineMetrics(lines.data(), static_cast<UINT32>(lines.size()), &count));
  return lines.front();
}

Flow Arranged(IDWriteFactory* factory, const Block& block, const Translation& translation) {
  return Reflow(block, translation, [factory](const std::wstring& text, double size) {
    DWRITE_TEXT_METRICS metrics{};
    winrt::check_hresult(TextLayout(factory, text, size, kUnbounded)->GetMetrics(&metrics));
    return static_cast<double>(metrics.widthIncludingTrailingWhitespace);
  });
}

ocr::Box Bounds(const Piece& piece, double size) {
  const double height = size * kLineHeight;
  return {piece.x, piece.center - height / 2, piece.width, height};
}

Fitted Fit(IDWriteFactory* factory, const std::wstring& text, const Block& block) {
  const double bottom = std::max(block.box.y + block.box.height, block.cover.y + block.cover.height);
  const auto width = static_cast<float>(block.box.width);
  for (double size = block.size;; size *= 0.95) {
    const auto layout = TextLayout(factory, text, size, width);
    DWRITE_TEXT_METRICS metrics{};
    winrt::check_hresult(layout->GetMetrics(&metrics));
    float word = 0;
    winrt::check_hresult(layout->DetermineMinWidth(&word));
    const double ratio = size / block.size;
    const double line = static_cast<double>(metrics.height) / std::max(1u, metrics.lineCount);
    const auto& first = block.rows.front().rect;
    const double y = first.y + (first.height * ratio - line) / 2;
    const int rest = static_cast<int>(metrics.lineCount) - 1;
    const double pitch = rest > 0
        ? std::max(line, std::min(block.pitch * ratio, (bottom - y - line) / rest)) : line;
    const double overflow = y + line + rest * pitch - bottom;
    const bool fits = overflow <= block.headroom + 0.5 && (word <= width || ratio < 0.7);
    if (fits || ratio < 0.2) {
      if (pitch > line) {
        winrt::check_hresult(layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, static_cast<float>(pitch),
                                                    FirstLine(layout.get()).baseline));
      }
      return {layout, static_cast<float>(y - std::clamp(overflow, 0.0, block.headroom)), pitch - line};
    }
  }
}

winrt::com_ptr<IDWriteFactory> TextFactory() {
  winrt::com_ptr<IDWriteFactory> factory;
  winrt::check_hresult(::DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown**>(factory.put())));
  return factory;
}

void AddSource(std::vector<ocr::Box>& boxes, const Block& block, const Term& term) {
  bool started = false;
  for (const auto& segment : block.segments) {
    if (segment.start >= term.source_end || segment.end <= term.source_start) continue;
    const double middle = segment.box.y + segment.box.height / 2;
    if (started && boxes.back().y < middle && middle < boxes.back().y + boxes.back().height) {
      boxes.back() = ocr::Union(boxes.back(), segment.box);
    } else {
      boxes.push_back(segment.box);
      started = true;
    }
  }
}

void AddTarget(std::vector<ocr::Box>& boxes, const Block& block, const Fitted& fitted, const Term& term) {
  const auto start = static_cast<UINT32>(term.target_start);
  const auto length = static_cast<UINT32>(term.target_end - term.target_start);
  const auto x = static_cast<float>(block.box.x);
  UINT32 count = 0;
  const auto sized = fitted.text->HitTestTextRange(start, length, x, fitted.y, nullptr, 0, &count);
  if (sized != E_NOT_SUFFICIENT_BUFFER) winrt::check_hresult(sized);
  std::vector<DWRITE_HIT_TEST_METRICS> parts(count);
  winrt::check_hresult(fitted.text->HitTestTextRange(start, length, x, fitted.y, parts.data(), count, &count));
  for (const auto& part : parts) boxes.push_back({part.left, part.top, part.width, part.height});
}

void DrawTerm(ID2D1RenderTarget* target, IDWriteFactory* factory, ID2D1Brush* brush, const Block& block,
              const Term& term, const Piece& piece, double width, double scale) {
  const double size = block.size * scale;
  const auto text = TextLayout(factory, piece.text, size, kUnbounded);
  const double y = piece.center + size * kGlyphCenter - FirstLine(text.get()).baseline;
  target->DrawTextLayout(D2D1::Point2F(static_cast<float>(piece.x), static_cast<float>(y)), text.get(), brush);
  for (const auto& stroke : TermStrokes(block, term)) {
    target->FillRectangle(Rect({piece.x, piece.center + stroke.top * scale, width,
                                (stroke.bottom - stroke.top) * scale}), brush);
  }
}

void Draw(ID2D1RenderTarget* target, const PixelImage& page, D2D1_SIZE_F size,
          const Layout& layout, const Translations& translations) {
  const auto factory = TextFactory();
  winrt::com_ptr<ID2D1Bitmap> bitmap;
  winrt::check_hresult(target->CreateBitmap(
      D2D1::SizeU(static_cast<UINT32>(page.width), static_cast<UINT32>(page.height)),
      page.bgra.data(), static_cast<UINT32>(page.width * 4),
      D2D1::BitmapProperties(D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED)),
      bitmap.put()));
  target->DrawBitmap(bitmap.get(), D2D1::RectF(0, 0, size.width, size.height));
  target->SetTransform(D2D1::Matrix3x2F::Scale(size.width / layout.width, size.height / layout.height));
  target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  winrt::com_ptr<ID2D1SolidColorBrush> brush;
  winrt::check_hresult(target->CreateSolidColorBrush(D2D1::ColorF(0), brush.put()));
  auto translated = [&](auto draw) {
    for (const auto& [index, translation] : translations) {
      if (index >= 0 && static_cast<size_t>(index) < layout.blocks.size()) draw(layout.blocks[index], translation);
    }
  };
  translated([&](const Block& block, const Translation&) {
    brush->SetColor(Fill(block.background));
    target->FillRectangle(Rect(block.cover), brush.get());
  });
  const double horizontal = static_cast<double>(page.width) / layout.width;
  const double vertical = static_cast<double>(page.height) / layout.height;
  translated([&](const Block& block, const Translation& translation) {
    brush->SetColor(Fill(block.color));
    if (Reflows(block, translation)) {
      const auto flow = Arranged(factory.get(), block, translation);
      for (size_t index = 0; index < flow.pieces.size(); ++index) {
        const auto& piece = flow.pieces[index];
        const auto* next = index + 1 < flow.pieces.size() ? &flow.pieces[index + 1] : nullptr;
        const bool joined = next && next->line == piece.line && next->term == piece.term && next->row == piece.row;
        const double width = piece.width + (joined ? piece.gap * flow.scale : 0);
        if (piece.term >= 0) {
          DrawTerm(target, factory.get(), brush.get(), block, translation.terms[piece.term], piece, width, flow.scale);
          continue;
        }
        const double center = block.rows[piece.row].center;
        const double reach = (block.pitch > 0 ? block.pitch : block.size * 1.45) / 2;
        const double top = std::max(block.cover.y, center - reach);
        const double bottom = std::min(block.cover.y + block.cover.height, center + reach);
        target->DrawBitmap(bitmap.get(),
            Rect({piece.x, piece.center + (top - center) * flow.scale, width, (bottom - top) * flow.scale}), 1,
            D2D1_BITMAP_INTERPOLATION_MODE_LINEAR,
            Rect({piece.source.x * horizontal, top * vertical, width / flow.scale * horizontal,
                  (bottom - top) * vertical}));
      }
      return;
    }
    const auto fitted = Fit(factory.get(), translation.text, block);
    target->DrawTextLayout(D2D1::Point2F(static_cast<float>(block.box.x), fitted.y), fitted.text.get(), brush.get());
  });
  target->SetTransform(D2D1::Matrix3x2F::Identity());
}

}

std::map<int, Region> Locate(const Layout& layout, const Translations& translations) {
  const auto factory = TextFactory();
  std::map<int, Region> regions;
  for (const auto& [index, translation] : translations) {
    if (index < 0 || static_cast<size_t>(index) >= layout.blocks.size()) continue;
    const auto& block = layout.blocks[index];
    Region region;
    for (const auto& term : translation.terms) AddSource(region.source, block, term);
    if (Reflows(block, translation)) {
      const auto flow = Arranged(factory.get(), block, translation);
      const Piece* previous = nullptr;
      for (const auto& piece : flow.pieces) {
        const auto box = Bounds(piece, block.size * flow.scale);
        region.bounds = previous ? ocr::Union(region.bounds, box) : box;
        if (piece.term >= 0) {
          if (previous && previous->term == piece.term && previous->line == piece.line) {
            region.target.back() = ocr::Union(region.target.back(), box);
          } else {
            region.target.push_back(box);
          }
        }
        previous = &piece;
      }
      regions.emplace(index, std::move(region));
      continue;
    }
    const auto fitted = Fit(factory.get(), translation.text, block);
    DWRITE_TEXT_METRICS metrics{};
    winrt::check_hresult(fitted.text->GetMetrics(&metrics));
    region.bounds = {block.box.x + metrics.left, static_cast<double>(fitted.y) + metrics.top,
                     metrics.width, metrics.height - fitted.slack};
    for (const auto& term : translation.terms) AddTarget(region.target, block, fitted, term);
    regions.emplace(index, std::move(region));
  }
  return regions;
}

PixelImage Paint(const PixelImage& page, const Layout& layout, const Translations& translations) {
  const auto images = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory);
  winrt::com_ptr<IWICBitmap> bitmap;
  winrt::check_hresult(images->CreateBitmap(static_cast<UINT>(page.width), static_cast<UINT>(page.height),
      GUID_WICPixelFormat32bppPBGRA, WICBitmapCacheOnLoad, bitmap.put()));
  winrt::com_ptr<ID2D1Factory> factory;
  winrt::check_hresult(::D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, factory.put()));
  winrt::com_ptr<ID2D1RenderTarget> target;
  winrt::check_hresult(factory->CreateWicBitmapRenderTarget(bitmap.get(), D2D1::RenderTargetProperties(
      D2D1_RENDER_TARGET_TYPE_DEFAULT,
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96), target.put()));
  target->BeginDraw();
  Draw(target.get(), page, D2D1::SizeF(static_cast<float>(page.width), static_cast<float>(page.height)),
       layout, translations);
  winrt::check_hresult(target->EndDraw());
  return image_io::Pixels(bitmap.get(), page.width, page.height);
}

PdfWriter::PdfWriter(const std::filesystem::path& file) {
  winrt::com_ptr<ID3D11Device> device;
  winrt::check_hresult(::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr,
      D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION, device.put(), nullptr, nullptr));
  winrt::com_ptr<ID2D1Factory1> factory;
  winrt::check_hresult(::D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, factory.put()));
  winrt::com_ptr<ID2D1Device> drawing;
  winrt::check_hresult(factory->CreateDevice(device.as<IDXGIDevice>().get(), drawing.put()));
  winrt::check_hresult(drawing->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, context_.put()));

  winrt::com_ptr<IStream> stream;
  winrt::check_hresult(::SHCreateStreamOnFileEx(file.c_str(), STGM_CREATE | STGM_READWRITE | STGM_SHARE_EXCLUSIVE,
      FILE_ATTRIBUTE_NORMAL, TRUE, nullptr, stream.put()));
  const auto targets = winrt::create_instance<IPrintDocumentPackageTargetFactory>(
      __uuidof(PrintDocumentPackageTargetFactory));
  winrt::check_hresult(targets->CreateDocumentPackageTargetForPrintJob(
      kPrinter, file.stem().c_str(), stream.get(), nullptr, target_.put()));
  completion_ = std::make_shared<Completion>(PrintDocumentPackageCompletion_InProgress);
  const auto status = winrt::make<Status>(completion_);
  winrt::com_ptr<IConnectionPoint> point;
  winrt::check_hresult(target_.as<IConnectionPointContainer>()->FindConnectionPoint(
      __uuidof(IPrintDocumentPackageStatusEvent), point.put()));
  DWORD cookie = 0;
  winrt::check_hresult(point->Advise(status.get(), &cookie));
  const auto images = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory);
  winrt::check_hresult(drawing->CreatePrintControl(images.get(), target_.get(), nullptr, control_.put()));
}

void PdfWriter::Add(const PixelImage& page, D2D1_SIZE_F size, const Layout& layout, const Translations& translations) {
  winrt::com_ptr<ID2D1CommandList> commands;
  winrt::check_hresult(context_->CreateCommandList(commands.put()));
  context_->SetTarget(commands.get());
  context_->BeginDraw();
  Draw(context_.get(), page, size, layout, translations);
  winrt::check_hresult(context_->EndDraw());
  context_->SetTarget(nullptr);
  winrt::check_hresult(commands->Close());
  winrt::check_hresult(control_->AddPage(commands.get(), size, nullptr));
}

bool PdfWriter::Finish(const std::atomic_bool& cancelled) {
  winrt::check_hresult(control_->Close());
  const auto deadline = ::GetTickCount64() + kPrintTimeout;
  while (*completion_ == PrintDocumentPackageCompletion_InProgress) {
    if (cancelled) {
      target_->Cancel();
      return false;
    }
    if (::GetTickCount64() > deadline) {
      target_->Cancel();
      throw std::runtime_error("导出译文 PDF 超时。");
    }
    ::Sleep(kPollInterval);
  }
  if (*completion_ != PrintDocumentPackageCompletion_Completed) {
    throw std::runtime_error("系统打印机「Microsoft Print to PDF」未能生成译文 PDF。");
  }
  return true;
}

}
