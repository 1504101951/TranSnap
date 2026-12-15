#include "video_io.h"

#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propvarutil.h>
#include <winrt/base.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <utility>

#include "animation_export.h"
#include "channel_work.h"
#include "image_io.h"
#include "protocol.h"

namespace video_io {
namespace {

namespace fs = std::filesystem;
using winrt::check_hresult;
using winrt::com_ptr;
using media_frames::kRate;
using media_frames::Timestamp;
constexpr DWORD kVideoStream = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);

struct Foundation {
  Foundation() { check_hresult(::MFStartup(MF_VERSION)); }
  ~Foundation() { ::MFShutdown(); }
};

com_ptr<IMFMediaType> VideoType(const GUID& subtype, int width, int height) {
  com_ptr<IMFMediaType> type;
  check_hresult(::MFCreateMediaType(type.put()));
  check_hresult(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video));
  check_hresult(type->SetGUID(MF_MT_SUBTYPE, subtype));
  check_hresult(type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive));
  check_hresult(::MFSetAttributeSize(type.get(), MF_MT_FRAME_SIZE, static_cast<UINT32>(width),
                                   static_cast<UINT32>(height)));
  check_hresult(::MFSetAttributeRatio(type.get(), MF_MT_FRAME_RATE, kRate, 1));
  check_hresult(::MFSetAttributeRatio(type.get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1));
  return type;
}

struct LockedBuffer {
  IMFMediaBuffer* buffer;
  BYTE* pixels = nullptr;
  DWORD length = 0;
  explicit LockedBuffer(IMFMediaBuffer* source) : buffer(source) {
    check_hresult(buffer->Lock(&pixels, nullptr, &length));
  }
  ~LockedBuffer() { buffer->Unlock(); }
};

void CopyRows(uint8_t* dest, const uint8_t* top, long stride, int width, int height) {
  for (int y = 0; y < height; ++y) {
    std::memcpy(dest + y * width * 4, top + static_cast<ptrdiff_t>(y) * stride,
                static_cast<size_t>(width) * 4);
  }
}

std::wstring RecordingName() {
  SYSTEMTIME time{};
  ::GetLocalTime(&time);
  wchar_t name[64]{};
  swprintf_s(name, L"录屏-%04u%02u%02u-%02u%02u%02u", static_cast<unsigned>(time.wYear),
             static_cast<unsigned>(time.wMonth), static_cast<unsigned>(time.wDay),
             static_cast<unsigned>(time.wHour), static_cast<unsigned>(time.wMinute),
             static_cast<unsigned>(time.wSecond));
  return name;
}

}

Recording::Recording(fs::path file) : path(std::move(file)) {}

Recording::~Recording() {
  std::error_code error;
  fs::remove(path, error);
}

struct Writer::Encoder {
  Foundation foundation;
  com_ptr<IMFSinkWriter> writer;
  com_ptr<IMFMediaBuffer> pixels;
  DWORD stream = 0;
  int width;
  int height;

  Encoder(const fs::path& path, int w, int h) : width(w), height(h) {
    if (w < 2 || h < 2 || w % 2 || h % 2) throw std::invalid_argument("录制尺寸必须为正偶数。");
    com_ptr<IMFAttributes> config;
    check_hresult(::MFCreateAttributes(config.put(), 1));
    check_hresult(config->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE));
    check_hresult(::MFCreateSinkWriterFromURL(path.c_str(), nullptr, config.get(), writer.put()));
    auto encoded = VideoType(MFVideoFormat_H264, w, h);
    const auto bitrate = std::clamp<int64_t>(static_cast<int64_t>(w) * h * 5, 1500000, 80000000);
    check_hresult(encoded->SetUINT32(MF_MT_AVG_BITRATE, static_cast<UINT32>(bitrate)));
    check_hresult(writer->AddStream(encoded.get(), &stream));
    auto input = VideoType(MFVideoFormat_RGB32, w, h);
    check_hresult(input->SetUINT32(MF_MT_DEFAULT_STRIDE, static_cast<UINT32>(-w * 4)));
    check_hresult(writer->SetInputMediaType(stream, input.get(), nullptr));
    check_hresult(writer->BeginWriting());
  }
};

Writer::Writer(const fs::path& path, int width, int height)
    try : encoder_(std::make_unique<Encoder>(path, width, height)) {
} catch (const winrt::hresult_error& error) {
  throw std::runtime_error("无法启动 " + std::to_string(width) + "×" + std::to_string(height) +
                           " H.264 录制。请检查编码器和保存目录。" + channel_work::Error(error));
}

Writer::~Writer() = default;

void Writer::Write(const PixelImage& image, int frame) {
  auto& data = *encoder_;
  if (data.width != image.width || data.height != image.height) {
    throw std::runtime_error("录制画布尺寸已发生变化。");
  }
  const auto length = static_cast<DWORD>(image.bgra.size());
  data.pixels = nullptr;
  check_hresult(::MFCreateMemoryBuffer(length, data.pixels.put()));
  {
    LockedBuffer lock(data.pixels.get());
    CopyRows(lock.pixels, image.bgra.data() + (image.height - 1) * image.width * 4,
             -image.width * 4, image.width, image.height);
  }
  check_hresult(data.pixels->SetCurrentLength(length));
  Repeat(frame);
}

void Writer::Repeat(int frame) {
  auto& data = *encoder_;
  com_ptr<IMFSample> sample;
  check_hresult(::MFCreateSample(sample.put()));
  check_hresult(sample->AddBuffer(data.pixels.get()));
  check_hresult(sample->SetSampleTime(Timestamp(frame)));
  check_hresult(sample->SetSampleDuration(Timestamp(frame + 1) - Timestamp(frame)));
  check_hresult(data.writer->WriteSample(data.stream, sample.get()));
}

void Writer::Finish() {
  check_hresult(encoder_->writer->Finalize());
  encoder_.reset();
}

struct Reader::Decoder {
  Foundation foundation;
  std::shared_ptr<Recording> source;
  com_ptr<IMFSourceReader> reader;
  int previous = -1;
  LONG stride = 0;

  explicit Decoder(std::shared_ptr<Recording> recording) : source(std::move(recording)) {
    com_ptr<IMFAttributes> attributes;
    check_hresult(::MFCreateAttributes(attributes.put(), 1));
    check_hresult(attributes->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE));
    check_hresult(::MFCreateSourceReaderFromURL(source->path.c_str(), attributes.get(), reader.put()));
    com_ptr<IMFMediaType> output;
    check_hresult(::MFCreateMediaType(output.put()));
    check_hresult(output->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video));
    check_hresult(output->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32));
    check_hresult(reader->SetCurrentMediaType(kVideoStream, nullptr, output.get()));
    com_ptr<IMFMediaType> actual;
    check_hresult(reader->GetCurrentMediaType(kVideoStream, actual.put()));
    UINT32 w = 0;
    UINT32 h = 0;
    check_hresult(::MFGetAttributeSize(actual.get(), MF_MT_FRAME_SIZE, &w, &h));
    if (w != static_cast<UINT32>(source->width) || h != static_cast<UINT32>(source->height)) {
      throw std::runtime_error("视频解码尺寸无效。");
    }
    UINT32 value = 0;
    stride = SUCCEEDED(actual->GetUINT32(MF_MT_DEFAULT_STRIDE, &value))
                 ? static_cast<LONG>(value) : -source->width * 4;
  }
};

Reader::Reader(std::shared_ptr<Recording> source) : decoder_(std::make_unique<Decoder>(std::move(source))) {}

Reader::~Reader() = default;

PixelImage Reader::Read(int index) {
  auto& data = *decoder_;
  const auto& movie = *data.source;
  if (index < 0 || index >= movie.frames) throw std::invalid_argument("播放位置超出录制范围。");
  if (index <= data.previous || index > data.previous + kRate) {
    PROPVARIANT position{};
    position.vt = VT_I8;
    position.hVal.QuadPart = Timestamp(index);
    check_hresult(data.reader->SetCurrentPosition(GUID_NULL, position));
  }
  for (;;) {
    com_ptr<IMFSample> sample;
    DWORD flags = 0;
    LONGLONG timestamp = 0;
    check_hresult(data.reader->ReadSample(kVideoStream, 0, nullptr,
                                         &flags, &timestamp, sample.put()));
    if (flags & MF_SOURCE_READERF_ERROR) throw std::runtime_error("无法解码录屏视频。");
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) throw std::runtime_error("录屏视频无可读帧。");
    if (!sample || timestamp + Timestamp(1) / 2 < Timestamp(index)) continue;
    data.previous = index;
    PixelImage image(movie.width, movie.height);
    com_ptr<IMFMediaBuffer> buffer;
    check_hresult(sample->ConvertToContiguousBuffer(buffer.put()));
    if (const auto plane = buffer.try_as<IMF2DBuffer>()) {
      BYTE* top = nullptr;
      LONG stride = 0;
      check_hresult(plane->Lock2D(&top, &stride));
      CopyRows(image.bgra.data(), top, stride, movie.width, movie.height);
      plane->Unlock2D();
    } else {
      LockedBuffer lock(buffer.get());
      const size_t pitch = static_cast<size_t>(std::abs(data.stride));
      if (pitch < static_cast<size_t>(movie.width) * 4 || pitch * movie.height > lock.length) {
        throw std::runtime_error("视频帧数据不完整。");
      }
      const BYTE* top = lock.pixels + (data.stride < 0 ? pitch * (movie.height - 1) : 0);
      CopyRows(image.bgra.data(), top, data.stride, movie.width, movie.height);
    }
    for (size_t alpha = 3; alpha < image.bgra.size(); alpha += 4) image.bgra[alpha] = 255;
    return image;
  }
}

void ClearClipboardDirectory(const fs::path& folder) {
  std::error_code error;
  if (folder.filename() != protocol::kRecordingClipboardDirectoryName ||
      !fs::is_directory(fs::symlink_status(folder, error))) return;
  for (fs::directory_iterator it(folder, error); !error && it != fs::directory_iterator(); it.increment(error)) {
    const auto& path = it->path();
    if (path.extension() != L".mp4" || !path.filename().native().starts_with(L"录屏-")) continue;
    std::error_code ignored;
    if (fs::is_regular_file(it->symlink_status(ignored))) fs::remove(path, ignored);
  }
}

Export::~Export() {
  if (pending_copy_.empty()) return;
  std::error_code error;
  fs::remove(pending_copy_, error);
}

std::filesystem::path Export::Run() {
  const bool mp4 = format == protocol::kExportMP4;
  const bool gif = format == protocol::kExportGIF;
  const bool copying = !clipboard_directory.empty();
  const auto folder = copying ? clipboard_directory :
      image_io::Directory(root, mp4 ? L"视频" : gif ? L"gif" : L"apng");
  if (copying) {
    fs::create_directories(folder);
    if (!fs::is_directory(fs::symlink_status(folder))) {
      throw std::runtime_error("视频剪贴板目录不可用。");
    }
  }
  const std::wstring extension = mp4 ? L".mp4" : gif ? L".gif" : L".png";
  const auto file = folder / (RecordingName() + extension);
  GUID id{};
  check_hresult(::CoCreateGuid(&id));
  const auto staging = folder / (std::wstring(winrt::to_hstring(winrt::guid(id))) + extension);
  Recording cleanup(staging);
  if (mp4 && range.Complete(source->frames)) {
    std::ifstream input(source->path, std::ios::binary);
    std::ofstream output(staging, std::ios::binary);
    std::vector<char> bytes(1024 * 1024);
    while (input && !cancel) {
      input.read(bytes.data(), static_cast<std::streamsize>(bytes.size()));
      output.write(bytes.data(), input.gcount());
    }
    output.close();
    if (cancel) return {};
    if (!input.eof() || !output || fs::file_size(staging) != fs::file_size(source->path)) {
      throw std::runtime_error("保存录屏失败，请检查磁盘空间与目录权限。");
    }
  } else if (mp4) {
    Reader reader(source);
    Writer writer(staging, source->width, source->height);
    for (int index = 0; index < range.Count(); ++index) {
      if (cancel) return {};
      writer.Write(reader.Read(range.start + index), index);
      progress = static_cast<double>(index + 1) / range.Count();
    }
    writer.Finish();
  } else {
    ExportAnimation(*this, staging, gif);
  }
  if (cancel) return {};
  const auto published = image_io::Publish(staging, file);
  if (copying) pending_copy_ = published;
  return published;
}

}
