#include "image_io.h"

#include <windows.h>
#include <shlobj.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <cmath>
#include <fstream>
#include <limits>
#include <memory>
#include <stdexcept>

#include "text_encoding.h"

namespace image_io {

using namespace winrt::Windows::Graphics::Imaging;
using namespace winrt::Windows::Storage::Streams;
namespace fs = std::filesystem;

Bytes Load(const fs::path& path) {
  std::ifstream input(path, std::ios::binary | std::ios::ate);
  const std::streamoff length = input.tellg();
  if (length <= 0 || length > std::numeric_limits<int32_t>::max()) {
    throw std::runtime_error("图片文件不可读或过大。");
  }
  Bytes result(static_cast<size_t>(length));
  if (!input.seekg(0).read(reinterpret_cast<char*>(result.data()), length)) {
    throw std::runtime_error("读取图片失败。");
  }
  return result;
}

PixelImage Decode(const Bytes& bytes, int longest_edge) {
  InMemoryRandomAccessStream stream;
  DataWriter writer(stream.GetOutputStreamAt(0));
  writer.WriteBytes(bytes);
  writer.StoreAsync().get();
  writer.DetachStream();
  stream.Seek(0);
  auto decoder = BitmapDecoder::CreateAsync(stream).get();
  const auto width = decoder.PixelWidth();
  const auto height = decoder.PixelHeight();
  const auto longest = std::max(width, height);
  const double scale = longest_edge > 0 && longest > static_cast<uint32_t>(longest_edge)
      ? static_cast<double>(longest_edge) / longest : 1.0;
  BitmapTransform transform;
  const auto w = static_cast<uint32_t>(std::max(1L, std::lround(width * scale)));
  const auto h = static_cast<uint32_t>(std::max(1L, std::lround(height * scale)));
  transform.ScaledWidth(w);
  transform.ScaledHeight(h);
  const bool rotated = decoder.OrientedPixelWidth() != width;
  PixelImage image(static_cast<int>(rotated ? h : w), static_cast<int>(rotated ? w : h));
  auto pixels = decoder.GetPixelDataAsync(
      BitmapPixelFormat::Bgra8, BitmapAlphaMode::Premultiplied, transform,
      ExifOrientationMode::RespectExifOrientation, ColorManagementMode::ColorManageToSRgb)
      .get().DetachPixelData();
  if (pixels.size() != image.bgra.size()) throw std::runtime_error("图片像素尺寸不符。");
  std::copy(pixels.begin(), pixels.end(), image.bgra.begin());
  return image;
}

Bytes Encode(const PixelImage& image) {
  InMemoryRandomAccessStream stream;
  auto encoder = BitmapEncoder::CreateAsync(BitmapEncoder::PngEncoderId(), stream).get();
  encoder.SetPixelData(BitmapPixelFormat::Bgra8, BitmapAlphaMode::Premultiplied,
                       static_cast<uint32_t>(image.width), static_cast<uint32_t>(image.height),
                       96.0, 96.0, image.bgra);
  encoder.FlushAsync().get();
  DataReader reader(stream.GetInputStreamAt(0));
  const auto length = static_cast<uint32_t>(stream.Size());
  if (reader.LoadAsync(length).get() != length) throw std::runtime_error("PNG 编码失败。");
  Bytes bytes(length);
  reader.ReadBytes(bytes);
  return bytes;
}

fs::path Directory(const std::string& root, const std::wstring& category) {
  fs::path folder(Utf16FromUtf8(root));
  if (folder.empty()) {
    PWSTR pictures = nullptr;
    winrt::check_hresult(::SHGetKnownFolderPath(FOLDERID_Pictures, 0, nullptr, &pictures));
    std::unique_ptr<wchar_t, decltype(&::CoTaskMemFree)> release(pictures, ::CoTaskMemFree);
    folder = fs::path(pictures) / L"截图";
  }
  SYSTEMTIME now{};
  ::GetLocalTime(&now);
  wchar_t date[32]{};
  swprintf_s(date, L"%04u-%02u-%02u", static_cast<unsigned>(now.wYear),
             static_cast<unsigned>(now.wMonth), static_cast<unsigned>(now.wDay));
  const auto directory = folder / category / date;
  fs::create_directories(directory);
  return directory;
}

fs::path Publish(const fs::path& staging, const fs::path& target) {
  for (int suffix = 1;; ++suffix) {
    const auto path = suffix == 1 ? target :
        target.parent_path() / (target.stem().wstring() + L"-" + std::to_wstring(suffix) +
                               target.extension().wstring());
    if (::MoveFileW(staging.c_str(), path.c_str())) return path;
    const auto error = ::GetLastError();
    if (error != ERROR_ALREADY_EXISTS && error != ERROR_FILE_EXISTS) {
      winrt::throw_hresult(HRESULT_FROM_WIN32(error));
    }
  }
}

fs::path Save(const std::string& root, const std::string& name, const Bytes& png) {
  const fs::path file(Utf16FromUtf8(name));
  if (file.filename() != file || file.extension() != L".png" ||
      name.find(':') != std::string::npos || png.empty()) {
    throw std::invalid_argument("截图文件名或 PNG 无效。");
  }
  auto folder = Directory(root, L"截图");
  GUID id{};
  winrt::check_hresult(::CoCreateGuid(&id));
  const auto staging = folder / (winrt::to_hstring(winrt::guid(id)) + L".partial").c_str();
  try {
    std::ofstream output(staging, std::ios::binary);
    output.write(reinterpret_cast<const char*>(png.data()), static_cast<std::streamsize>(png.size()));
    output.close();
    if (!output) throw std::runtime_error("无法保存截图。");
    return Publish(staging, folder / file);
  } catch (...) {
    std::error_code error;
    fs::remove(staging, error);
    throw;
  }
}

void Reveal(const fs::path& path) {
  PIDLIST_ABSOLUTE item = ::ILCreateFromPathW(path.c_str());
  if (!item) throw std::runtime_error("文件不存在。");
  std::unique_ptr<std::remove_pointer_t<PIDLIST_ABSOLUTE>, decltype(&::ILFree)> release(item, ::ILFree);
  winrt::check_hresult(::SHOpenFolderAndSelectItems(item, 0, nullptr, 0));
}

}
