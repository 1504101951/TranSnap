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
};

D2D1_COLOR_F Fill(const Color& color) {
  return D2D1::ColorF(color.red / 255.0f, color.green / 255.0f, color.blue / 255.0f);
}

D2D1_RECT_F Rect(const ocr::Box& box) {
  return D2D1::RectF(static_cast<float>(box.x), static_cast<float>(box.y),
                     static_cast<float>(box.x + box.width), static_cast<float>(box.y + box.height));
}

Fitted Fit(IDWriteFactory* factory, const std::wstring& text, const Block& block) {
  const double bottom = std::max(block.box.y + block.box.height, block.cover.y + block.cover.height);
  const auto width = static_cast<float>(block.box.width);
  for (double size = block.size;; size *= 0.95) {
    winrt::com_ptr<IDWriteTextFormat> format;
    winrt::check_hresult(factory->CreateTextFormat(
        kFamily, nullptr, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
        static_cast<float>(size), kLocale, format.put()));
    winrt::com_ptr<IDWriteTextLayout> layout;
    winrt::check_hresult(factory->CreateTextLayout(
        text.c_str(), static_cast<UINT32>(text.size()), format.get(), width, kUnbounded, layout.put()));
    DWRITE_TEXT_METRICS metrics{};
    winrt::check_hresult(layout->GetMetrics(&metrics));
    float word = 0;
    winrt::check_hresult(layout->DetermineMinWidth(&word));
    const double ratio = size / block.size;
    const double line = static_cast<double>(metrics.height) / std::max(1u, metrics.lineCount);
    const double y = block.first_line.y + (block.first_line.height * ratio - line) / 2;
    const bool fits = y + metrics.height <= bottom + 0.5 && (word <= width || ratio < 0.7);
    if (fits || ratio < 0.2) return {layout, static_cast<float>(y)};
  }
}

void Draw(ID2D1RenderTarget* target, const PixelImage& page, D2D1_SIZE_F size,
          const Layout& layout, const Texts& texts) {
  winrt::com_ptr<IDWriteFactory> factory;
  winrt::check_hresult(::DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown**>(factory.put())));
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
    for (const auto& [index, text] : texts) {
      if (index >= 0 && static_cast<size_t>(index) < layout.blocks.size()) draw(layout.blocks[index], text);
    }
  };
  translated([&](const Block& block, const std::wstring&) {
    brush->SetColor(Fill(block.background));
    target->FillRectangle(Rect(block.cover), brush.get());
  });
  translated([&](const Block& block, const std::wstring& text) {
    const auto fitted = Fit(factory.get(), text, block);
    brush->SetColor(Fill(block.color));
    target->DrawTextLayout(D2D1::Point2F(static_cast<float>(block.box.x), fitted.y), fitted.text.get(), brush.get());
  });
  target->SetTransform(D2D1::Matrix3x2F::Identity());
}

}

PixelImage Paint(const PixelImage& page, const Layout& layout, const Texts& texts) {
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
       layout, texts);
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

void PdfWriter::Add(const PixelImage& page, D2D1_SIZE_F size, const Layout& layout, const Texts& texts) {
  winrt::com_ptr<ID2D1CommandList> commands;
  winrt::check_hresult(context_->CreateCommandList(commands.put()));
  context_->SetTarget(commands.get());
  context_->BeginDraw();
  Draw(context_.get(), page, size, layout, texts);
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
