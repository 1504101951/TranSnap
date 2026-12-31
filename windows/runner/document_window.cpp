#include "document_window.h"

#include <shlwapi.h>
#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <limits>
#include <map>
#include <mutex>
#include <utility>

#include "channel_values.h"
#include "channel_work.h"
#include "document_render.h"
#include "file_dialogs.h"
#include "image_io.h"
#include "message_window.h"
#include "ocr.h"
#include "text_encoding.h"

namespace {

using V = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using namespace winrt::Windows::Data::Pdf;
using namespace winrt::Windows::Storage::Streams;

constexpr int kMaxEdge = 3072;

document_page::Translations TranslationsFrom(const Map& args) {
  document_page::Translations translations;
  for (const auto& [index, text] : channel_values::Get<Map>(args, "texts").value_or(Map{})) {
    translations[std::get<int>(index)].text = Utf16FromUtf8(std::get<std::string>(text));
  }
  for (const auto& [index, list] : channel_values::Get<Map>(args, "terms").value_or(Map{})) {
    const auto found = translations.find(std::get<int>(index));
    if (found == translations.end()) continue;
    for (const auto& entry : std::get<flutter::EncodableList>(list)) {
      const auto& span = std::get<flutter::EncodableList>(entry);
      found->second.terms.push_back({std::get<int>(span.at(0)), std::get<int>(span.at(1)),
                                     std::get<int>(span.at(2)), std::get<int>(span.at(3))});
    }
  }
  return translations;
}

V Encoded(const ocr::Box& box) {
  return V(flutter::EncodableList{V(box.x), V(box.y), V(box.width), V(box.height)});
}

V Encoded(const std::vector<ocr::Box>& boxes) {
  flutter::EncodableList list;
  for (const auto& box : boxes) list.push_back(Encoded(box));
  return V(std::move(list));
}

image_io::Bytes Render(const PdfDocument& pdf, uint32_t index, double scale, int longest_edge) {
  const auto page = pdf.GetPage(index);
  const auto size = page.Size();
  if (size.Width <= 0 || size.Height <= 0) throw std::runtime_error("PDF 页面尺寸无效。");
  const double edge = std::max(size.Width, size.Height);
  const auto ratio = longest_edge > 0
      ? longest_edge / edge
      : std::min(scale, winrt::Windows::Media::Ocr::OcrEngine::MaxImageDimension() / edge);
  PdfPageRenderOptions options;
  options.BitmapEncoderId(winrt::Windows::Graphics::Imaging::BitmapEncoder::PngEncoderId());
  options.DestinationWidth(static_cast<uint32_t>(std::max(1L, std::lround(size.Width * ratio))));
  options.DestinationHeight(static_cast<uint32_t>(std::max(1L, std::lround(size.Height * ratio))));
  InMemoryRandomAccessStream stream;
  page.RenderToStreamAsync(stream, options).get();
  page.Close();
  if (!stream.Size() || stream.Size() > std::numeric_limits<uint32_t>::max()) {
    throw std::runtime_error("PDF 页面渲染失败。");
  }
  const auto length = static_cast<uint32_t>(stream.Size());
  DataReader reader(stream.GetInputStreamAt(0));
  if (reader.LoadAsync(length).get() != length) throw std::runtime_error("无法读取 PDF 页面。");
  image_io::Bytes bytes(length);
  reader.ReadBytes(bytes);
  return bytes;
}

}

struct DocumentWindow::Pages {
  std::string id;
  std::vector<std::filesystem::path> files;
  PdfDocument pdf{nullptr};
  std::mutex render_mutex;
  std::mutex layout_mutex;
  std::map<int, document_page::Layout> layouts;
  int count = 0;
  double scale = 1;
  std::atomic_bool closed = false;

  void Open(bool is_pdf) {
    if (is_pdf) {
      const auto file = winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(
          files.front().wstring()).get();
      pdf = PdfDocument::LoadFromFileAsync(file).get();
      count = static_cast<int>(pdf.PageCount());
    } else {
      std::sort(files.begin(), files.end(), [](const auto& left, const auto& right) {
        return ::StrCmpLogicalW(left.filename().c_str(), right.filename().c_str()) < 0;
      });
      count = static_cast<int>(files.size());
    }
    if (count <= 0) throw std::runtime_error("文档没有可读取的页面。");
  }

  image_io::Bytes Load(int number, int longest_edge) {
    if (closed || number <= 0 || number > count) throw std::invalid_argument("无效的文档或页码。");
    const auto index = static_cast<uint32_t>(number - 1);
    if (!pdf) return image_io::Load(files[index]);
    std::lock_guard lock(render_mutex);
    return Render(pdf, index, scale, longest_edge);
  }

  document_page::Layout Find(int number) {
    std::lock_guard lock(layout_mutex);
    const auto found = layouts.find(number);
    if (found == layouts.end()) throw std::invalid_argument("无效的文档或页码。");
    return found->second;
  }

  V Read(int number) {
    auto image = image_io::Decode(Load(number, 0));
    if (closed) return V();
    document_page::Layout layout{image.width, image.height, document_page::Blocks(
        document_page::Paragraphs(ocr::Recognizer().Lines(image), image), image)};
    std::vector<ocr::Block> blocks;
    for (const auto& block : layout.blocks) blocks.push_back({block.text, block.rect, {}});
    {
      std::lock_guard lock(layout_mutex);
      layouts.insert_or_assign(number, std::move(layout));
    }
    return V(Map{{V("width"), V(image.width)}, {V("height"), V(image.height)},
                 {V("blocks"), V(ocr::Encode(blocks))}});
  }

  V Locate(int number, const document_page::Translations& translations) {
    Map result;
    for (const auto& [index, region] : document_page::Locate(Find(number), translations)) {
      result.emplace(V(index), V(Map{{V("bounds"), Encoded(region.bounds)},
                                     {V("source"), Encoded(region.source)},
                                     {V("target"), Encoded(region.target)}}));
    }
    return V(std::move(result));
  }

  V Picture(int number, int longest_edge, const document_page::Translations& translations) {
    auto bytes = Load(number, longest_edge);
    if (closed) return V();
    if (pdf && translations.empty()) return V(std::move(bytes));
    auto image = image_io::Decode(bytes, longest_edge);
    if (closed) return V();
    return V(image_io::Encode(translations.empty() ? image : document_page::Paint(image, Find(number), translations)));
  }

  V Export(const std::vector<std::pair<int, document_page::Translations>>& translated,
           const std::filesystem::path& file) {
    auto partial = file;
    partial += L".partial";
    try {
      if (!Write(translated, partial)) {
        std::error_code ignored;
        std::filesystem::remove(partial, ignored);
        return V();
      }
      std::filesystem::rename(partial, file);
    } catch (...) {
      std::error_code ignored;
      std::filesystem::remove(partial, ignored);
      throw;
    }
    return V(Utf8FromUtf16(file.c_str()));
  }

  bool Write(const std::vector<std::pair<int, document_page::Translations>>& translated,
             const std::filesystem::path& file) {
    document_page::PdfWriter writer(file);
    for (const auto& [number, translations] : translated) {
      if (closed) return false;
      const auto layout = Find(number);
      const auto image = image_io::Decode(Load(number, kMaxEdge));
      auto size = D2D1::SizeF(static_cast<float>(layout.width), static_cast<float>(layout.height));
      if (pdf) {
        const auto page = pdf.GetPage(static_cast<uint32_t>(number - 1));
        size = D2D1::SizeF(page.Size().Width, page.Size().Height);
        page.Close();
      }
      writer.Add(image, size, layout, translations);
    }
    return writer.Finish(closed);
  }
};

DocumentWindow::DocumentWindow(PlatformBridge& bridge)
    : bridge_(bridge),
      window_(bridge, {protocol::kDocumentEntrypoint, L"翻译文档", 1120, 760, {},
                       protocol::kSettingsChannel,
                       [this](const auto& call, auto& result) { return Handle(call, result); },
                       {}, [this]() { Close(); }, 760, 480}) {}

DocumentWindow::~DocumentWindow() {
  opening_.reset();
  Close();
}

void DocumentWindow::Report(const std::string& error) {
  message_window::Show(L"翻译文档", Utf16FromUtf8(error), protocol::kAcknowledgeButton, bridge_.PrefersDark());
}

void DocumentWindow::Choose() {
  std::string error;
  auto files = file_dialogs::ChooseDocument(error);
  if (!error.empty()) return Report(error);
  if (files.empty()) return;
  const auto pdf = std::find_if(files.begin(), files.end(), [](const auto& path) {
    return ::_wcsicmp(path.extension().c_str(), L".pdf") == 0;
  });
  const bool is_pdf = pdf != files.end();
  if (is_pdf && files.size() > 1) {
    Report("一次只能翻译一个文档。仅处理第一份 PDF。");
    const auto first = *pdf;
    files = {first};
  } else if (!is_pdf && files.size() == 1) {
    return Report("请选择一份 PDF 或多张图片。");
  }
  const auto pages = std::make_shared<Pages>();
  pages->id = std::to_string(++next_id_);
  pages->files = std::move(files);
  pages->scale = ::GetDpiForSystem() / 96.0;
  opening_ = std::make_shared<char>();
  std::weak_ptr<char> opening = opening_;
  main_thread::Background([this, pages, opening, is_pdf]() {
    try {
      pages->Open(is_pdf);
      main_thread::Post([this, pages, opening]() {
        if (opening.expired()) return;
        Close();
        pages_ = pages;
        if (!window_.Open()) {
          Close();
          Report("无法打开文档翻译窗口。");
        }
      });
    } catch (...) {
      main_thread::Post([this, opening, message = channel_work::Error()]() {
        if (!opening.expired()) Report(message);
      });
    }
  });
}

void DocumentWindow::ApplyTheme() {
  window_.ApplyTheme();
}

void DocumentWindow::Close() {
  if (!pages_) return;
  pages_->closed = true;
  bridge_.platform_->InvokeMethod(protocol::kCancelDocument,
      std::make_unique<V>(Map{{V("id"), V(pages_->id)}}));
  pages_.reset();
  if (window_.GetHandle()) window_.Destroy();
}

bool DocumentWindow::Handle(const PlatformBridge::Call& call, PlatformBridge::Result& result) {
  const auto& method = call.method_name();
  const auto& args = channel_values::Arguments(call.arguments());
  if (method == protocol::kDocumentInfo && pages_) {
    result->Success(V(Map{{V("id"), V(pages_->id)}, {V("count"), V(pages_->count)},
        {V("name"), V(Utf8FromUtf16(pages_->files.front().filename().c_str()))}}));
  } else if (method == protocol::kReadDocumentPage || method == protocol::kRenderDocumentPage) {
    const auto number = channel_values::Get<int>(args, "number");
    const bool render = method == protocol::kRenderDocumentPage;
    const int edge = render ? channel_values::Get<int>(args, "longestEdge").value_or(0) : 0;
    if (!number || !pages_ || channel_values::Get<std::string>(args, "id") != pages_->id ||
        (render && (edge <= 0 || edge > kMaxEdge))) {
      result->Error(protocol::kBadArgsError, "无效的文档或页码。");
      return true;
    }
    channel_work::Run(std::move(result), protocol::kOcrFailedError,
                      [pages = pages_, number, edge, render,
                       translations = TranslationsFrom(args)]() {
                        return render ? pages->Picture(*number, edge, translations) : pages->Read(*number);
                      },
                      channel_work::Success);
  } else if (method == protocol::kLocateDocumentText) {
    const auto number = channel_values::Get<int>(args, "number");
    if (!number || !pages_ || channel_values::Get<std::string>(args, "id") != pages_->id) {
      result->Error(protocol::kBadArgsError, "无效的文档或页码。");
      return true;
    }
    channel_work::Run(std::move(result), protocol::kOcrFailedError,
                      [pages = pages_, number, translations = TranslationsFrom(args)]() {
                        return pages->Locate(*number, translations);
                      },
                      channel_work::Success);
  } else if (method == protocol::kExportDocument) {
    const auto name = channel_values::Get<std::string>(args, "suggestedName");
    const auto* list = channel_values::Find(args, "pages");
    const auto* entries = list ? std::get_if<flutter::EncodableList>(list) : nullptr;
    if (!pages_ || !name || !entries || channel_values::Get<std::string>(args, "id") != pages_->id) {
      result->Error(protocol::kBadArgsError, "无效的文档或页码。");
      return true;
    }
    std::vector<std::pair<int, document_page::Translations>> translated;
    for (const auto& entry : *entries) {
      const auto& page = std::get<Map>(entry);
      translated.emplace_back(channel_values::Require<int>(page, "number"), TranslationsFrom(page));
    }
    std::string error;
    const auto file = file_dialogs::ChooseSaveLocation(*name, error);
    if (!error.empty()) {
      result->Error(protocol::kSaveFailedError, error);
      return true;
    }
    if (!file || !pages_) {
      result->Success();
      return true;
    }
    channel_work::Run(std::move(result), protocol::kSaveFailedError,
                      [pages = pages_, translated = std::move(translated), file = *file]() {
                        return pages->Export(translated, file);
                      },
                      channel_work::Success);
  } else if (method == protocol::kCloseDocument) {
    result->Success();
    ::PostMessageW(window_.GetHandle(), WM_CLOSE, 0, 0);
  } else {
    return false;
  }
  return true;
}
