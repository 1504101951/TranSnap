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
#include <mutex>
#include <utility>

#include "channel_values.h"
#include "channel_work.h"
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

  V Page(int number, int longest_edge) {
    if (closed || number <= 0 || number > count) throw std::invalid_argument("无效的文档或页码。");
    const auto index = static_cast<uint32_t>(number - 1);
    image_io::Bytes bytes;
    if (pdf) {
      std::lock_guard lock(render_mutex);
      if (closed) return V();
      bytes = Render(pdf, index, scale, longest_edge);
      if (longest_edge > 0) return V(std::move(bytes));
    } else {
      bytes = image_io::Load(files[index]);
    }
    if (closed) return V();
    auto image = image_io::Decode(bytes, longest_edge);
    if (closed) return V();
    if (longest_edge > 0) return V(image_io::Encode(image));
    const auto blocks = ocr::Recognizer().Recognize(image);
    return V(Map{{V("width"), V(image.width)}, {V("height"), V(image.height)},
                 {V("blocks"), V(ocr::Encode(blocks, false))}});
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
        (render && (edge <= 0 || edge > 3072))) {
      result->Error(protocol::kBadArgsError, "无效的文档或页码。");
      return true;
    }
    channel_work::Run(std::move(result), protocol::kOcrFailedError,
                      [pages = pages_, number, edge]() { return pages->Page(*number, edge); },
                      channel_work::Success);
  } else if (method == protocol::kCloseDocument) {
    result->Success();
    ::PostMessageW(window_.GetHandle(), WM_CLOSE, 0, 0);
  } else {
    return false;
  }
  return true;
}
