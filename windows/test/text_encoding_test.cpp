#include "text_encoding.h"

#include <gtest/gtest.h>

TEST(TextEncoding, LongTextIsNotTruncated) {
  std::wstring text(50000, L'\u6587');
  std::string utf8 = Utf8FromUtf16(text.c_str());
  EXPECT_EQ(utf8.size(), text.size() * 3);
  EXPECT_EQ(Utf16FromUtf8(utf8), text);
}

TEST(TextEncoding, UnpairedSurrogateIsReplacedAndOtherTextKept) {
  const wchar_t text[] = {L'a', static_cast<wchar_t>(0xD83D), L'b', L'\0'};
  EXPECT_EQ(Utf8FromUtf16(text), "a\xEF\xBF\xBD" "b");
}

TEST(TextEncoding, InvalidUtf8BecomesEmpty) {
  EXPECT_TRUE(Utf16FromUtf8("a\xFF").empty());
}
