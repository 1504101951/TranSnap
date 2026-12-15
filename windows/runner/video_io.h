#ifndef RUNNER_VIDEO_IO_H_
#define RUNNER_VIDEO_IO_H_

#include <atomic>
#include <filesystem>
#include <functional>
#include <memory>
#include <string>

#include "image_pixels.h"
#include "media_frames.h"

namespace video_io {

struct Recording {
  explicit Recording(std::filesystem::path file);
  ~Recording();
  const std::filesystem::path path;
  int width = 0;
  int height = 0;
  int frames = 0;
};

class Writer {
 public:
  Writer(const std::filesystem::path& path, int width, int height);
  ~Writer();
  void Write(const PixelImage& image, int frame);
  void Repeat(int frame);
  void Finish();

 private:
  struct Encoder;
  std::unique_ptr<Encoder> encoder_;
};

class Reader {
 public:
  explicit Reader(std::shared_ptr<Recording> source);
  ~Reader();
  PixelImage Read(int index);

 private:
  struct Decoder;
  std::unique_ptr<Decoder> decoder_;
};

struct Export {
  std::shared_ptr<Recording> source;
  media_frames::Range range;
  std::string format;
  std::string root;
  int fps;
  int max_width;
  std::filesystem::path clipboard_directory;
  std::atomic_bool cancel = false;
  std::atomic<double> progress = 0;

  ~Export();
  std::filesystem::path Run();
  void Copied() { pending_copy_.clear(); }

 private:
  std::filesystem::path pending_copy_;
};

void ClearClipboardDirectory(const std::filesystem::path& folder);

}

#endif
