#include "image_commands.h"

#include <algorithm>
#include <stdexcept>
#include <utility>

#include "channel_values.h"
#include "channel_work.h"
#include "clipboard.h"
#include "file_dialogs.h"
#include "image_io.h"
#include "protocol.h"
#include "text_file.h"

namespace {

using V = flutter::EncodableValue;
using List = flutter::EncodableList;
using Map = flutter::EncodableMap;
using channel_values::Require;
namespace fs = std::filesystem;

fs::path Path(const Map& args, const char* key) {
  return fs::path(Utf16FromUtf8(Require<std::string>(args, key)));
}

V Compose(const std::string& method, const Map& args) {
  if (method == protocol::kStitchScreenshots) {
    std::vector<PixelImage> images;
    for (const auto& entry : Require<List>(args, "paths")) {
      images.push_back(image_io::Decode(image_io::Load(Utf16FromUtf8(std::get<std::string>(entry)))));
    }
    return V(image_io::Encode(image_pixels::Stitch(images, Require<bool>(args, "vertical"))));
  }
  if (method == protocol::kSplitScreenshot) {
    auto image = image_io::Decode(image_io::Load(Path(args, "path")));
    List output;
    for (const auto& part : image_pixels::Split(image, Require<int32_t>(args, "parts"))) {
      output.emplace_back(image_io::Encode(part));
    }
    return V(std::move(output));
  }
  const auto diff = image_pixels::Compare(image_io::Decode(image_io::Load(Path(args, "first"))),
                                          image_io::Decode(image_io::Load(Path(args, "second"))));
  return V(Map{{V("mask"), V(image_io::Encode(diff.mask))}, {V("different"), V(diff.different)},
               {V("total"), V(diff.mask.width * diff.mask.height)}});
}

}

bool HandleImageCommand(const PlatformBridge::Call& call, PlatformBridge::Result& result,
                        const fs::path& stickers) {
  const auto& method = call.method_name();
  const auto& args = channel_values::Arguments(call.arguments());
  try {
    if (method == protocol::kRevealFile) {
      image_io::Reveal(Path(args, "path"));
      result->Success();
    } else if (method == protocol::kCopyImageFile) {
      const auto path = Path(args, "path");
      channel_work::Run(std::move(result), protocol::kCopyFailedError, [path]() {
        const auto png = image_io::Load(path);
        if (!clipboard::SetImage(png, image_io::Decode(png))) throw std::runtime_error("无法复制图片。");
        return V(true);
      }, channel_work::Success);
    } else if (method == protocol::kStitchScreenshots || method == protocol::kSplitScreenshot ||
               method == protocol::kCompareScreenshots) {
      channel_work::Run(std::move(result), protocol::kCaptureFailedError,
                        [method, args]() { return Compose(method, args); }, channel_work::Success);
    } else if (method == protocol::kChooseScreenshotDirectory || method == protocol::kImportStickerImage) {
      std::string error;
      const bool directory = method == protocol::kChooseScreenshotDirectory;
      auto path = directory ? file_dialogs::ChooseDirectory(error) : file_dialogs::ChooseImage(error);
      if (!error.empty()) throw std::runtime_error(error);
      if (!path) {
        result->Success();
      } else if (directory) {
        result->Success(V(Utf8FromUtf16(path->c_str())));
      } else {
        channel_work::Run(std::move(result), protocol::kCaptureFailedError, [path]() {
          const auto bitmap = image_io::Decode(image_io::Load(*path), 1024);
          return V(Map{{V("width"), V(bitmap.width)}, {V("height"), V(bitmap.height)},
                       {V("bytes"), V(image_io::Encode(bitmap))}});
        }, channel_work::Success);
      }
    } else if (method == protocol::kStickerDirectory) {
      result->Success(V(Utf8FromUtf16(stickers.c_str())));
    } else if (method == protocol::kSaveSticker || method == protocol::kDeleteSticker) {
      const auto& id = Require<std::string>(args, "id");
      if (id.empty() || id.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
                            != std::string::npos) {
        throw std::invalid_argument("贴纸标识无效。");
      }
      const auto file = stickers / (Utf16FromUtf8(id) + L".png");
      if (method == protocol::kDeleteSticker) {
        fs::remove(file);
        result->Success();
      } else {
        const auto& bytes = Require<image_io::Bytes>(args, "bytes");
        channel_work::Run(std::move(result), protocol::kSaveFailedError, [file, bytes]() {
          fs::create_directories(file.parent_path());
          if (!text_file::WriteAtomically(file, std::string(bytes.begin(), bytes.end()))) {
            throw std::runtime_error("无法保存贴纸。");
          }
          return V(Utf8FromUtf16(file.c_str()));
        }, channel_work::Success);
      }
    } else if (method == protocol::kCopyText) {
      if (!clipboard::SetText(Require<std::string>(args, "text"))) {
        result->Error(protocol::kCopyFailedError, "无法复制文字。");
      } else {
        result->Success();
      }
    } else {
      return false;
    }
  } catch (...) {
    result->Error(protocol::kCaptureFailedError, channel_work::Error());
  }
  return true;
}
