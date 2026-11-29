#ifndef RUNNER_APP_FONTS_H_
#define RUNNER_APP_FONTS_H_

#include <flutter/encodable_value.h>

#include <string>

struct HDC__;
struct tagRECT;

namespace app_fonts {

enum class Role { kUi, kBody, kTitle };

enum class Align { kLeading, kCenter };

struct Style {
  Role role = Role::kUi;
  double size = 13;
  int weight = 400;
};

struct Extent {
  int width = 0;
  int height = 0;
};

void Update(const flutter::EncodableMap& state);

Extent Measure(const std::wstring& text, const Style& style, double scale, int max_width);

void Draw(HDC__* context, const tagRECT& bounds, const std::wstring& text, const Style& style,
          double scale, unsigned long color, Align align, bool wrap);

}

#endif
