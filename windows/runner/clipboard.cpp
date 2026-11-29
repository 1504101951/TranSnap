#include "clipboard.h"

#include <windows.h>

#include <chrono>
#include <cstring>
#include <cwchar>
#include <memory>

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

bool Write(const Snapshot& snapshot, const OpenedClipboard&) {
  if (!::EmptyClipboard()) {
    return false;
  }
  for (const auto& [format, bytes] : snapshot) {
    HGLOBAL memory = ::GlobalAlloc(GMEM_MOVEABLE, bytes.size());
    void* locked = memory ? ::GlobalLock(memory) : nullptr;
    if (!locked) {
      continue;
    }
    std::memcpy(locked, bytes.data(), bytes.size());
    ::GlobalUnlock(memory);
    if (!::SetClipboardData(format, memory)) {
      ::GlobalFree(memory);
    }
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

bool SetText(const std::string& text) {
  std::wstring wide = Utf16FromUtf8(text);
  OpenedClipboard opened;
  if (!opened || !::EmptyClipboard()) {
    return false;
  }
  size_t bytes = (wide.size() + 1) * sizeof(wchar_t);
  HGLOBAL memory = ::GlobalAlloc(GMEM_MOVEABLE, bytes);
  void* locked = memory ? ::GlobalLock(memory) : nullptr;
  if (!locked) {
    if (memory) {
      ::GlobalFree(memory);
    }
    return false;
  }
  std::memcpy(locked, wide.c_str(), bytes);
  ::GlobalUnlock(memory);
  if (!::SetClipboardData(CF_UNICODETEXT, memory)) {
    ::GlobalFree(memory);
    return false;
  }
  return true;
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
