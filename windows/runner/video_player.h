#ifndef RUNNER_VIDEO_PLAYER_H_
#define RUNNER_VIDEO_PLAYER_H_

#include <flutter/flutter_engine.h>
#include <flutter_plugin_registrar.h>

#include <memory>
#include <thread>

#include "video_io.h"

class VideoPlayer {
 public:
  VideoPlayer(flutter::FlutterEngine& engine, std::shared_ptr<video_io::Recording> source);
  ~VideoPlayer();

  int64_t Texture() const { return texture_; }
  media_frames::Range Range() const { return range_; }
  bool Playing() const { return playing_; }
  double Position() const;
  void Toggle();
  void Pause();
  void Seek(int frame);
  void Trim(int start, int end);
  std::string Update();

 private:
  struct Buffer;
  void Decode();

  std::shared_ptr<video_io::Recording> source_;
  FlutterDesktopTextureRegistrarRef registrar_;
  std::unique_ptr<Buffer> buffer_;
  int64_t texture_;
  media_frames::Range range_;
  bool playing_ = false;
  int position_ = 0;
  int base_ = 0;
  uint64_t started_ = 0;
  std::thread decoder_;
};

#endif
