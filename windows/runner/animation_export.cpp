#include "animation_export.h"

#include <windows.h>
#include <wincodec.h>
#include <winrt/base.h>

#include <fstream>
#include <stdexcept>

#include "image_io.h"
#include "video_io.h"
#include "wic_image.h"

namespace video_io {
namespace {

using winrt::check_hresult;
using winrt::com_ptr;

class Gif {
 public:
  Gif(IWICImagingFactory* factory, const std::filesystem::path& path) : factory_(factory) {
    check_hresult(factory_->CreateStream(stream_.put()));
    check_hresult(stream_->InitializeFromFilename(path.c_str(), GENERIC_WRITE));
    check_hresult(factory_->CreateEncoder(GUID_ContainerFormatGif, nullptr, encoder_.put()));
    check_hresult(encoder_->Initialize(stream_.get(), WICBitmapEncoderNoCache));
    com_ptr<IWICMetadataQueryWriter> meta;
    check_hresult(encoder_->GetMetadataQueryWriter(meta.put()));
    BYTE app[] = "NETSCAPE2.0";
    BYTE repeat[] = {3, 1, 0, 0};
    PROPVARIANT value{};
    value.vt = VT_VECTOR | VT_UI1;
    value.caub = {11, app};
    check_hresult(meta->SetMetadataByName(L"/appext/Application", &value));
    value.caub = {4, repeat};
    check_hresult(meta->SetMetadataByName(L"/appext/Data", &value));
  }

  void Add(IWICBitmapSource* source, UINT width, UINT height, int delay) {
    com_ptr<IWICBitmapFrameEncode> frame;
    check_hresult(encoder_->CreateNewFrame(frame.put(), nullptr));
    check_hresult(frame->Initialize(nullptr));
    check_hresult(frame->SetSize(width, height));
    WICPixelFormatGUID format = GUID_WICPixelFormat8bppIndexed;
    check_hresult(frame->SetPixelFormat(&format));
    com_ptr<IWICPalette> palette;
    check_hresult(factory_->CreatePalette(palette.put()));
    check_hresult(palette->InitializeFromBitmap(source, 256, FALSE));
    check_hresult(frame->SetPalette(palette.get()));
    com_ptr<IWICFormatConverter> converter;
    check_hresult(factory_->CreateFormatConverter(converter.put()));
    check_hresult(converter->Initialize(source, format, WICBitmapDitherTypeErrorDiffusion, palette.get(),
                                        0, WICBitmapPaletteTypeCustom));
    com_ptr<IWICMetadataQueryWriter> meta;
    check_hresult(frame->GetMetadataQueryWriter(meta.put()));
    PROPVARIANT value{};
    value.vt = VT_UI2;
    value.uiVal = static_cast<USHORT>(delay);
    check_hresult(meta->SetMetadataByName(L"/grctlext/Delay", &value));
    check_hresult(frame->WriteSource(converter.get(), nullptr));
    check_hresult(frame->Commit());
  }

  void Finish() {
    check_hresult(encoder_->Commit());
    check_hresult(stream_->Commit(STGC_DEFAULT));
  }

 private:
  IWICImagingFactory* factory_;
  com_ptr<IWICStream> stream_;
  com_ptr<IWICBitmapEncoder> encoder_;
};

}

void ExportAnimation(Export& job, const std::filesystem::path& path, bool gif) {
  const auto& source = *job.source;
  const media_frames::Animation plan(job.range, job.fps, source.width, source.height, job.max_width);
  const auto width = static_cast<UINT>(plan.width);
  const auto height = static_cast<UINT>(plan.height);
  Reader reader(job.source);
  auto factory = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory);
  std::ofstream output;
  std::unique_ptr<Gif> indexed;
  std::unique_ptr<media_frames::Apng> animated;
  if (gif) {
    indexed = std::make_unique<Gif>(factory.get(), path);
  } else {
    output.open(path, std::ios::binary);
    if (!output) throw std::runtime_error("无法创建 APNG 文件。");
    animated = std::make_unique<media_frames::Apng>(output, plan.count);
  }
  for (int index = 0; index < plan.count; ++index) {
    if (job.cancel) return;
    auto image = reader.Read(plan.Source(index));
    auto pixels = image_io::Scaled(factory.get(), image, plan.width, plan.height);
    if (gif) {
      indexed->Add(pixels.get(), width, height, plan.Delay(index, 100));
    } else {
      if (image.width != plan.width || image.height != plan.height) {
        image = image_io::Pixels(pixels.get(), plan.width, plan.height);
      }
      animated->Add(image_io::Encode(image), plan.Delay(index, 1000));
    }
    job.progress = static_cast<double>(index + 1) / plan.count;
  }
  if (gif) {
    indexed->Finish();
  } else {
    animated->Finish();
    output.close();
    if (!output) throw std::runtime_error("写入 APNG 失败，请检查磁盘空间。");
  }
}

}
