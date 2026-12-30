#include "clipboard.h"

#include <windows.h>
#include <shlobj.h>

#include <chrono>
#include <cstring>
#include <cwchar>
#include <memory>
#include <stdexcept>

#include "image_io.h"

#include "main_thread.h"
#include "text_encoding.h"

namespace clipboard {
namespace {

constexpr unsigned kPollMilliseconds = 20;
constexpr auto kCopyTimeout = std::chrono::milliseconds(250);
constexpr int kRestoreAttempts = 25;

class OpenedClipboard {
 public:
  OpenedClipboard() : opened_(::OpenClipboard(main_thread::Window()) != FALSE) {}
  ~OpenedClipboard() {
    if (opened_) {
      ::CloseClipboard();
    }
  }
  explicit operator bool() const { return opened_; }

 private:
  bool opened_;
};

bool IsMemoryFormat(UINT format) {
  switch (format) {
    case CF_BITMAP:
    case CF_PALETTE:
    case CF_METAFILEPICT:
    case CF_ENHMETAFILE:
    case CF_OWNERDISPLAY:
    case CF_DSPBITMAP:
    case CF_DSPMETAFILEPICT:
    case CF_DSPENHMETAFILE:
      return false;
  }
  return !(format >= CF_PRIVATEFIRST && format <= CF_PRIVATELAST) &&
         !(format >= CF_GDIOBJFIRST && format <= CF_GDIOBJLAST);
}

std::optional<std::vector<uint8_t>> Bytes(UINT format) {
  HANDLE data = ::GetClipboardData(format);
  SIZE_T size = data ? ::GlobalSize(data) : 0;
  const void* locked = size ? ::GlobalLock(data) : nullptr;
  if (!locked) {
    return std::nullopt;
  }
  std::vector<uint8_t> bytes(size);
  std::memcpy(bytes.data(), locked, size);
  ::GlobalUnlock(data);
  return bytes;
}

std::optional<std::string> TextFrom(const OpenedClipboard&) {
  auto bytes = Bytes(CF_UNICODETEXT);
  if (!bytes) {
    return std::nullopt;
  }
  std::wstring text(reinterpret_cast<const wchar_t*>(bytes->data()), bytes->size() / sizeof(wchar_t));
  text.resize(std::wcslen(text.c_str()));
  return Utf8FromUtf16(text.c_str());
}

template <typename Fill>
bool Publish(UINT format, size_t size, Fill fill) {
  std::unique_ptr<std::remove_pointer_t<HGLOBAL>, decltype(&::GlobalFree)> memory(
      ::GlobalAlloc(GMEM_MOVEABLE, size), ::GlobalFree);
  if (!memory) return false;
  void* locked = ::GlobalLock(memory.get());
  if (!locked) return false;
  fill(static_cast<uint8_t*>(locked));
  ::GlobalUnlock(memory.get());
  if (!::SetClipboardData(format, memory.get())) return false;
  memory.release();
  return true;
}

bool Put(UINT format, const void* data, size_t size) {
  return Publish(format, size, [=](uint8_t* buffer) { std::memcpy(buffer, data, size); });
}

bool Write(const Snapshot& snapshot, const OpenedClipboard&) {
  if (!::EmptyClipboard()) {
    return false;
  }
  for (const auto& [format, bytes] : snapshot) {
    Put(format, bytes.data(), bytes.size());
  }
  return true;
}

void RestoreAttempt(std::shared_ptr<const Snapshot> snapshot, unsigned long expected_sequence,
                    int attempts) {
  {
    OpenedClipboard opened;
    if (Sequence() != expected_sequence || (opened && Write(*snapshot, opened))) {
      return;
    }
  }
  if (attempts > 1) {
    main_thread::After(kPollMilliseconds, [snapshot, expected_sequence, attempts]() {
      RestoreAttempt(snapshot, expected_sequence, attempts - 1);
    });
  }
}

void Poll(unsigned long sequence, std::chrono::steady_clock::time_point deadline,
          std::shared_ptr<const Snapshot> snapshot,
          std::function<void(std::optional<std::string>)> done) {
  bool changed = Sequence() != sequence;
  std::optional<std::string> text;
  unsigned long copied = 0;
  {
    std::optional<OpenedClipboard> opened;
    if (changed) {
      opened.emplace();
    }
    if (opened && *opened) {
      copied = Sequence();
      text = TextFrom(*opened);
    }
  }
  if (copied) {
    Restore(snapshot, copied);
    done(text);
    return;
  }
  if (std::chrono::steady_clock::now() >= deadline) {
    if (changed) {
      Restore(snapshot, Sequence());
    }
    done(std::nullopt);
    return;
  }
  main_thread::After(kPollMilliseconds, [sequence, deadline, snapshot, done]() {
    Poll(sequence, deadline, snapshot, done);
  });
}

}

std::optional<Snapshot> Capture() {
  OpenedClipboard opened;
  if (!opened) {
    return std::nullopt;
  }
  Snapshot snapshot;
  for (UINT format = ::EnumClipboardFormats(0); format; format = ::EnumClipboardFormats(format)) {
    auto bytes = IsMemoryFormat(format) ? Bytes(format) : std::nullopt;
    if (bytes) {
      snapshot.emplace_back(format, std::move(*bytes));
    }
  }
  return snapshot;
}

void Restore(std::shared_ptr<const Snapshot> snapshot, unsigned long expected_sequence) {
  RestoreAttempt(std::move(snapshot), expected_sequence, kRestoreAttempts);
}

unsigned long Sequence() {
  return ::GetClipboardSequenceNumber();
}

PixelImage ReadImage() {
  std::optional<std::vector<uint8_t>> png;
  {
    OpenedClipboard opened;
    if (!opened) throw std::runtime_error("无法读取剪贴板。");
    png = Bytes(::RegisterClipboardFormatW(L"PNG"));
    if (!png) {
      auto bitmap = static_cast<HBITMAP>(::GetClipboardData(CF_BITMAP));
      BITMAP info{};
      if (!bitmap || !::GetObjectW(bitmap, sizeof(info), &info)) {
        throw std::runtime_error("剪贴板中没有可读的图片。");
      }
      PixelImage image(info.bmWidth, info.bmHeight);
      BITMAPINFO format{};
      format.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
      format.bmiHeader.biWidth = image.width;
      format.bmiHeader.biHeight = -image.height;
      format.bmiHeader.biPlanes = 1;
      format.bmiHeader.biBitCount = 32;
      std::unique_ptr<std::remove_pointer_t<HDC>, decltype(&::DeleteDC)> dc(
          ::CreateCompatibleDC(nullptr), ::DeleteDC);
      if (!dc || ::GetDIBits(dc.get(), bitmap, 0, static_cast<UINT>(image.height),
                             image.bgra.data(), &format, DIB_RGB_COLORS) != image.height) {
        throw std::runtime_error("读取剪贴板位图失败。");
      }
      for (size_t i = 3; i < image.bgra.size(); i += 4) image.bgra[i] = 255;
      return image;
    }
  }
  return image_io::Decode(*png);
}

bool SetImage(const std::vector<uint8_t>& png, const PixelImage& image) {
  BITMAPINFOHEADER header{};
  header.biSize = sizeof(header);
  header.biWidth = image.width;
  header.biHeight = -image.height;
  header.biBitCount = 32;
  header.biPlanes = 1;
  header.biSizeImage = static_cast<DWORD>(image.bgra.size());
  const UINT format = ::RegisterClipboardFormatW(L"PNG");
  OpenedClipboard opened;
  if (!opened || !format || !::EmptyClipboard() || !Put(format, png.data(), png.size())) return false;
  return Publish(CF_DIB, sizeof(header) + image.bgra.size(), [&](uint8_t* buffer) {
    std::memcpy(buffer, &header, sizeof(header));
    std::memcpy(buffer + sizeof(header), image.bgra.data(), image.bgra.size());
  });
}

bool SetFile(const std::wstring& path) {
  DROPFILES header{};
  header.pFiles = sizeof(header);
  header.fWide = TRUE;
  std::vector<uint8_t> data(sizeof(header) + (path.size() + 2) * sizeof(wchar_t));
  std::memcpy(data.data(), &header, sizeof(header));
  std::memcpy(data.data() + sizeof(header), path.data(), path.size() * sizeof(wchar_t));
  OpenedClipboard opened;
  return opened && ::EmptyClipboard() && Put(CF_HDROP, data.data(), data.size());
}

std::optional<std::string> ReadText() {
  OpenedClipboard opened;
  return opened ? TextFrom(opened) : std::nullopt;
}

bool SetText(const std::string& text) {
  std::wstring wide = Utf16FromUtf8(text);
  OpenedClipboard opened;
  if (!opened || !::EmptyClipboard()) {
    return false;
  }
  return Put(CF_UNICODETEXT, wide.c_str(), (wide.size() + 1) * sizeof(wchar_t));
}

void ReadCopiedText(std::function<void()> copy,
                    std::function<void(std::optional<std::string> text)> done) {
  auto captured = Capture();
  if (!captured) {
    done(std::nullopt);
    return;
  }
  auto snapshot = std::make_shared<const Snapshot>(std::move(*captured));
  unsigned long sequence = Sequence();
  copy();
  Poll(sequence, std::chrono::steady_clock::now() + kCopyTimeout, snapshot, std::move(done));
}

}
