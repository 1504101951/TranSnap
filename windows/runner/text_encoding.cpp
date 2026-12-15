#include "text_encoding.h"

#include <windows.h>

#include <algorithm>
#include <cwchar>
#include <system_error>

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  int input_length = static_cast<int>(wcslen(utf16_string));
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, 0, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length == 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, 0, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}

std::wstring Utf16FromUtf8(const std::string& utf8_string) {
  if (utf8_string.empty()) {
    return std::wstring();
  }
  int input_length = static_cast<int>(utf8_string.size());
  int target_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(), input_length, nullptr, 0);
  std::wstring utf16_string(static_cast<size_t>(target_length), L'\0');
  if (target_length == 0 ||
      ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(),
                            input_length, utf16_string.data(), target_length) == 0) {
    return std::wstring();
  }
  return utf16_string;
}

std::wstring FoldWindowsName(const std::wstring& text) {
  if (text.empty()) return {};
  const auto map = [&](wchar_t* buffer, int length) {
    return ::LCMapStringEx(LOCALE_NAME_INVARIANT, LCMAP_LOWERCASE, text.data(),
                           static_cast<int>(text.size()), buffer, length, nullptr, nullptr, 0);
  };
  const int length = map(nullptr, 0);
  std::wstring folded(static_cast<size_t>(length), L'\0');
  if (!length || map(folded.data(), length) != length) {
    throw std::system_error(static_cast<int>(::GetLastError()), std::system_category());
  }
  std::replace(folded.begin(), folded.end(), L'/', L'\\');
  return folded;
}
