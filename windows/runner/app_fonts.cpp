#include "app_fonts.h"

#include <windows.h>
#include <d2d1.h>
#include <dwrite_3.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <map>
#include <optional>
#include <vector>

#include "text_encoding.h"

namespace app_fonts {
namespace {

using Microsoft::WRL::ComPtr;

constexpr char kAssetPrefix[] = "asset:";
constexpr wchar_t kSystemFamily[] = L"Segoe UI";
constexpr wchar_t kLocale[] = L"zh-cn";
constexpr float kUnbounded = 100000.0f;

struct Family {
  ComPtr<IDWriteFontCollection1> collection;
  std::wstring name;
};

struct Pair {
  Family latin;
  Family cjk;
};

std::map<Role, Pair>& Families() {
  static std::map<Role, Pair> families;
  return families;
}

IDWriteFactory5* Factory() {
  static ComPtr<IDWriteFactory5> factory = []() {
    ComPtr<IDWriteFactory5> created;
    ::DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory5),
                          reinterpret_cast<IUnknown**>(created.GetAddressOf()));
    return created;
  }();
  return factory.Get();
}

IDWriteInMemoryFontFileLoader* MemoryLoader() {
  static ComPtr<IDWriteInMemoryFontFileLoader> loader = []() {
    ComPtr<IDWriteInMemoryFontFileLoader> created;
    if (SUCCEEDED(Factory()->CreateInMemoryFontFileLoader(created.GetAddressOf()))) {
      Factory()->RegisterFontFileLoader(created.Get());
    }
    return created;
  }();
  return loader.Get();
}

ComPtr<IDWriteFontFile> OpenAsset(const std::string& asset) {
  wchar_t executable[MAX_PATH * 4] = {};
  ::GetModuleFileNameW(nullptr, executable, static_cast<DWORD>(std::size(executable)));
  std::filesystem::path path = std::filesystem::path(executable).parent_path() / L"data" /
                               L"flutter_assets" / Utf16FromUtf8(asset);
  ComPtr<IDWriteFontFile> file;
  Factory()->CreateFontFileReference(path.c_str(), nullptr, file.GetAddressOf());
  return file;
}

ComPtr<IDWriteFontFile> OpenDownloaded(const std::string& source) {
  std::ifstream stream(std::filesystem::path(Utf16FromUtf8(source)), std::ios::binary);
  std::vector<char> bytes((std::istreambuf_iterator<char>(stream)), std::istreambuf_iterator<char>());
  ComPtr<IDWriteFontFile> file;
  if (!bytes.empty() && MemoryLoader()) {
    MemoryLoader()->CreateInMemoryFontFileReference(Factory(), bytes.data(),
                                                    static_cast<UINT32>(bytes.size()), nullptr,
                                                    file.GetAddressOf());
  }
  return file;
}

std::optional<Family> Load(const std::string& source) {
  std::string prefix(kAssetPrefix);
  ComPtr<IDWriteFontFile> file = source.rfind(prefix, 0) == 0
                                     ? OpenAsset(source.substr(prefix.size()))
                                     : OpenDownloaded(source);
  ComPtr<IDWriteFontSetBuilder1> builder;
  ComPtr<IDWriteFontSet> set;
  Family family;
  ComPtr<IDWriteFontFamily1> first;
  ComPtr<IDWriteLocalizedStrings> names;
  if (!file || FAILED(Factory()->CreateFontSetBuilder(builder.GetAddressOf())) ||
      FAILED(builder->AddFontFile(file.Get())) ||
      FAILED(builder->CreateFontSet(set.GetAddressOf())) ||
      FAILED(Factory()->CreateFontCollectionFromFontSet(set.Get(),
                                                        family.collection.GetAddressOf())) ||
      family.collection->GetFontFamilyCount() == 0 ||
      FAILED(family.collection->GetFontFamily(0, first.GetAddressOf())) ||
      FAILED(first->GetFamilyNames(names.GetAddressOf()))) {
    return std::nullopt;
  }
  UINT32 length = 0;
  names->GetStringLength(0, &length);
  std::wstring name(static_cast<size_t>(length) + 1, L'\0');
  names->GetString(0, name.data(), length + 1);
  name.resize(length);
  family.name = name;
  return family;
}

const flutter::EncodableValue* Find(const flutter::EncodableMap& map, const char* key) {
  auto entry = map.find(flutter::EncodableValue(key));
  return entry == map.end() ? nullptr : &entry->second;
}

std::optional<std::string> Source(const flutter::EncodableMap& pair, const char* key) {
  const auto* value = Find(pair, key);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text ? std::optional<std::string>(*text) : std::nullopt;
}

ComPtr<IDWriteTextLayout> Layout(const std::wstring& text, const Style& style, double scale,
                                 float max_width, bool wrap) {
  auto found = Families().find(style.role);
  const Pair* pair = found == Families().end() ? nullptr : &found->second;
  ComPtr<IDWriteTextFormat> format;
  ComPtr<IDWriteTextLayout> layout;
  if (!Factory() ||
      FAILED(Factory()->CreateTextFormat(
          pair ? pair->latin.name.c_str() : kSystemFamily,
          pair ? pair->latin.collection.Get() : nullptr,
          static_cast<DWRITE_FONT_WEIGHT>(style.weight), DWRITE_FONT_STYLE_NORMAL,
          DWRITE_FONT_STRETCH_NORMAL, static_cast<float>(style.size * scale), kLocale,
          format.GetAddressOf()))) {
    return layout;
  }
  if (pair) {
    ComPtr<IDWriteFontFallbackBuilder> builder;
    ComPtr<IDWriteFontFallback> system;
    ComPtr<IDWriteFontFallback> fallback;
    ComPtr<IDWriteTextFormat1> extended;
    DWRITE_UNICODE_RANGE range{0, 0x10FFFF};
    const wchar_t* names[] = {pair->cjk.name.c_str()};
    if (SUCCEEDED(Factory()->CreateFontFallbackBuilder(builder.GetAddressOf())) &&
        SUCCEEDED(builder->AddMapping(&range, 1, names, 1, pair->cjk.collection.Get())) &&
        SUCCEEDED(Factory()->GetSystemFontFallback(system.GetAddressOf())) &&
        SUCCEEDED(builder->AddMappings(system.Get())) &&
        SUCCEEDED(builder->CreateFontFallback(fallback.GetAddressOf())) &&
        SUCCEEDED(format.As(&extended))) {
      extended->SetFontFallback(fallback.Get());
    }
  }
  format->SetWordWrapping(wrap ? DWRITE_WORD_WRAPPING_WRAP : DWRITE_WORD_WRAPPING_NO_WRAP);
  Factory()->CreateTextLayout(text.c_str(), static_cast<UINT32>(text.size()), format.Get(),
                              max_width, kUnbounded, layout.GetAddressOf());
  return layout;
}

ComPtr<ID2D1DCRenderTarget>& Target() {
  static ComPtr<ID2D1DCRenderTarget> target;
  return target;
}

ID2D1DCRenderTarget* EnsureTarget() {
  static ComPtr<ID2D1Factory> factory;
  if (!factory) {
    ::D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, IID_PPV_ARGS(factory.GetAddressOf()));
  }
  if (factory && !Target()) {
    D2D1_RENDER_TARGET_PROPERTIES properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE), 96.0f, 96.0f);
    factory->CreateDCRenderTarget(&properties, Target().GetAddressOf());
  }
  return Target().Get();
}

ComPtr<ID2D1Bitmap> Background(ID2D1DCRenderTarget* target, HDC context, const RECT& bounds) {
  ComPtr<ID2D1Bitmap> bitmap;
  int width = bounds.right - bounds.left;
  int height = bounds.bottom - bounds.top;
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* pixels = nullptr;
  HBITMAP section = ::CreateDIBSection(context, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  HDC memory = ::CreateCompatibleDC(context);
  if (section && memory) {
    HGDIOBJ previous = ::SelectObject(memory, section);
    ::BitBlt(memory, 0, 0, width, height, context, bounds.left, bounds.top, SRCCOPY);
    ::GdiFlush();
    target->CreateBitmap(
        D2D1::SizeU(static_cast<UINT32>(width), static_cast<UINT32>(height)), pixels,
        static_cast<UINT32>(width) * 4,
        D2D1::BitmapProperties(
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE), 96.0f, 96.0f),
        bitmap.GetAddressOf());
    ::SelectObject(memory, previous);
  }
  if (memory) {
    ::DeleteDC(memory);
  }
  if (section) {
    ::DeleteObject(section);
  }
  return bitmap;
}

}

void Update(const flutter::EncodableMap& state) {
  Families().clear();
  const auto* value = Find(state, "roles");
  const auto* roles = value ? std::get_if<flutter::EncodableMap>(value) : nullptr;
  if (!roles || !Factory()) {
    return;
  }
  std::map<std::string, std::optional<Family>> loaded;
  auto load = [&loaded](const std::string& source) {
    auto entry = loaded.find(source);
    return entry == loaded.end() ? loaded.emplace(source, Load(source)).first->second : entry->second;
  };
  constexpr std::pair<const char*, Role> kRoles[] = {
      {"ui", Role::kUi}, {"body", Role::kBody}, {"title", Role::kTitle}};
  for (const auto& [name, role] : kRoles) {
    const auto* entry = Find(*roles, name);
    const auto* sources = entry ? std::get_if<flutter::EncodableMap>(entry) : nullptr;
    auto latin_source = sources ? Source(*sources, "latin") : std::nullopt;
    auto cjk_source = sources ? Source(*sources, "cjk") : std::nullopt;
    auto latin = latin_source ? load(*latin_source) : std::nullopt;
    auto cjk = cjk_source ? load(*cjk_source) : std::nullopt;
    if (latin && cjk) {
      Families()[role] = Pair{*latin, *cjk};
    }
  }
}

ComPtr<IDWriteTextLayout> SingleLine(const std::wstring& text, const Style& style, double scale,
                                    float width, float height, Align align) {
  auto layout = Layout(text, style, scale, width, false);
  if (!layout) return nullptr;
  layout->SetMaxHeight(height);
  layout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
  if (align == Align::kCenter) layout->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
  ComPtr<IDWriteInlineObject> ellipsis;
  if (SUCCEEDED(Factory()->CreateEllipsisTrimmingSign(layout.Get(), &ellipsis))) {
    const DWRITE_TRIMMING trimming{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
    layout->SetTrimming(&trimming, ellipsis.Get());
  }
  return layout;
}

ComPtr<IDWriteTextLayout> FittedBody(const std::wstring& text, double scale, float width, float height) {
  double low = std::min(10.0, std::max(6.0, height * 0.85 / scale));
  double high = std::max(low, height / scale);
  auto best = Layout(text, {Role::kBody, low, 600}, scale, width, true);
  while (high - low > 0.5) {
    const double size = (low + high) / 2;
    auto layout = Layout(text, {Role::kBody, size, 600}, scale, width, true);
    DWRITE_TEXT_METRICS metrics{};
    if (layout && SUCCEEDED(layout->GetMetrics(&metrics)) &&
        metrics.width <= width + 0.5f && metrics.height <= height + 0.5f) {
      best = std::move(layout);
      low = size;
    } else {
      high = size;
    }
  }
  if (best) {
    best->SetMaxHeight(height);
    best->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
    best->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
  }
  return best;
}

Extent Measure(const std::wstring& text, const Style& style, double scale, int max_width) {
  bool wrap = max_width > 0;
  ComPtr<IDWriteTextLayout> layout =
      Layout(text, style, scale, wrap ? static_cast<float>(max_width) : kUnbounded, wrap);
  DWRITE_TEXT_METRICS metrics{};
  if (!layout || FAILED(layout->GetMetrics(&metrics))) {
    return {};
  }
  return {static_cast<int>(std::ceil(metrics.widthIncludingTrailingWhitespace)),
          static_cast<int>(std::ceil(metrics.height))};
}

void Draw(HDC__* context, const tagRECT& bounds, const std::wstring& text, const Style& style,
          double scale, unsigned long color, Align align, bool wrap) {
  auto width = static_cast<float>(bounds.right - bounds.left);
  auto height = static_cast<float>(bounds.bottom - bounds.top);
  ComPtr<IDWriteTextLayout> layout = Layout(text, style, scale, width, wrap);
  ID2D1DCRenderTarget* target = EnsureTarget();
  ComPtr<ID2D1SolidColorBrush> brush;
  if (!layout || !target || FAILED(target->BindDC(context, &bounds)) ||
      FAILED(target->CreateSolidColorBrush(
          D2D1::ColorF(GetRValue(color) / 255.0f, GetGValue(color) / 255.0f,
                       GetBValue(color) / 255.0f),
          brush.GetAddressOf()))) {
    return;
  }
  layout->SetMaxHeight(height);
  layout->SetTextAlignment(align == Align::kCenter ? DWRITE_TEXT_ALIGNMENT_CENTER
                                                   : DWRITE_TEXT_ALIGNMENT_LEADING);
  layout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
  ComPtr<ID2D1Bitmap> background = Background(target, context, bounds);
  target->BeginDraw();
  if (background) {
    target->DrawBitmap(background.Get(), D2D1::RectF(0, 0, width, height));
  }
  target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  target->DrawTextLayout(D2D1::Point2F(0, 0), layout.Get(), brush.Get());
  if (target->EndDraw() == D2DERR_RECREATE_TARGET) {
    Target().Reset();
  }
}

}
