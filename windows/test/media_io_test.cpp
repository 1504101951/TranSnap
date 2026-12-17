#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wincodec.h>
#include <winrt/base.h>

#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <numbers>
#include <fstream>
#include <memory>
#include <stdexcept>

#include "capture_target.h"
#include "image_io.h"
#include "meeting_audio.h"
#include "protocol.h"
#include "text_encoding.h"
#include "video_io.h"

namespace {

namespace fs = std::filesystem;
using winrt::check_hresult;
using winrt::com_ptr;

TEST(ApplicationScene, StaticFramesReuseTheCanvasUntilPixelsOrderOrBoundsChange) {
  ApplicationScene scene;
  ApplicationScene::Layer first{HWND_TOPMOST, {-1080, 10, 320, 640}};
  ApplicationScene::Layer second{HWND_NOTOPMOST, {0, 0, 500, 300}};
  EXPECT_TRUE(scene.Update({first, second}, true));
  for (int i = 0; i < 300; ++i) EXPECT_FALSE(scene.Update({first, second}, false));
  EXPECT_EQ(scene.revision, 1u);
  EXPECT_TRUE(scene.Update({first, second}, true));
  EXPECT_TRUE(scene.Update({second, first}, false));
  ::OffsetRect(&first.bounds, 1, 0);
  EXPECT_TRUE(scene.Update({second, first}, false));
  ++first.bounds.bottom;
  EXPECT_TRUE(scene.Update({second, first}, false));
  EXPECT_TRUE(scene.Update({first}, false));
  EXPECT_FALSE(scene.Update({first}, false));
  EXPECT_EQ(scene.revision, 6u);
  EXPECT_EQ(scene.layers.front().window, first.window);
}

class MediaFiles : public testing::Test {
 protected:
  fs::path directory;
  std::string root;

  void SetUp() override {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    GUID id{};
    check_hresult(::CoCreateGuid(&id));
    directory = fs::temp_directory_path() / (L"TranSnap 采集 " + std::wstring(winrt::to_hstring(winrt::guid(id))));
    fs::create_directories(directory);
    root = Utf8FromUtf16(directory.c_str());
  }

  void TearDown() override {
    if (!directory.empty()) fs::remove_all(directory);
    winrt::uninit_apartment();
  }

  std::shared_ptr<video_io::Recording> Record() const {
    auto movie = std::make_shared<video_io::Recording>(directory / L"source.mp4");
    movie->width = 320;
    movie->height = 240;
    movie->frames = 15;
    video_io::Writer writer(movie->path, movie->width, movie->height);
    for (int frame = 0; frame < movie->frames; ++frame) {
      PixelImage pixels(movie->width, movie->height);
      const int top = frame < 3 ? 0 : frame < 9 ? 1 : 2;
      for (int i = 0; i < pixels.width * pixels.height; ++i) {
        const int channel = i < pixels.width * pixels.height / 2 ? top : (top + 1) % 3;
        pixels.bgra[i * 4 + channel] = 255;
        pixels.bgra[i * 4 + 3] = 255;
      }
      writer.Write(pixels, frame);
    }
    writer.Finish();
    return movie;
  }
};

TEST_F(MediaFiles, MeetingAudioPreservesSeparateChannelsAndSeeksToSpeechSamples) {
  const auto path = directory / L"双声道.m4a";
  constexpr int rate = protocol::kMeetingRate;
  voice::MeetingAudio recording(path, 2);
  std::vector<int16_t> chunk(rate / 10 * 2);
  for (int batch = 0; batch < 15; ++batch) {
    for (int frame = 0; frame < rate / 10; ++frame) {
      const auto phase = 2 * std::numbers::pi * frame / rate;
      chunk[2 * frame] = static_cast<int16_t>(12000 * std::sin(400 * phase));
      chunk[2 * frame + 1] = static_cast<int16_t>(12000 * std::sin(800 * phase));
    }
    recording.Write(chunk);
  }
  recording.Finish();
  for (int channel = 0; channel < 2; ++channel) {
    voice::Samples audio;
    voice::MeetingAudio::Read(path, channel, 250, 1250, [&](const auto& samples) {
      audio.insert(audio.end(), samples.begin(), samples.end());
    });
    ASSERT_NEAR(static_cast<int>(audio.size()), protocol::kSpeechRate, protocol::kSpeechRate / 20);
    int crossings = 0;
    for (size_t i = 1; i < audio.size(); ++i) {
      if (audio[i - 1] < 0 && audio[i] >= 0) ++crossings;
    }
    const auto frequency = crossings * static_cast<double>(protocol::kSpeechRate) / static_cast<double>(audio.size());
    EXPECT_NEAR(frequency, channel == 0 ? 400.0 : 800.0, 15.0);
  }
  EXPECT_THROW(voice::MeetingAudio::Read(path, 2, 0, 0, [](const auto&) {}), std::invalid_argument);
}

TEST_F(MediaFiles, MeetingAudioKeepsOneChannelAndSilenceAtSpeechRate) {
  const auto path = directory / L"单声道.m4a";
  voice::MeetingAudio recording(path, 1);
  const std::vector<int16_t> silence(protocol::kMeetingRate, 0);
  recording.Write(silence);
  recording.Finish();
  voice::Samples audio;
  voice::MeetingAudio::Read(path, 0, 0, 0, [&](const auto& samples) {
    audio.insert(audio.end(), samples.begin(), samples.end());
  });
  EXPECT_NEAR(static_cast<int>(audio.size()), protocol::kSpeechRate, protocol::kSpeechRate / 10);
  EXPECT_TRUE(std::all_of(audio.begin(), audio.end(), [](float value) { return std::abs(value) < 0.01f; }));
  EXPECT_THROW(voice::MeetingAudio::Read(path, 1, 0, 0, [](const auto&) {}), std::invalid_argument);
}

TEST_F(MediaFiles, PngRoundTripDoesNotOverwritePreviousImageOrEscapeScreenshotFolder) {
  PixelImage image(2, 2);
  image.bgra = {20, 30, 40, 255, 50, 60, 70, 255, 80, 90, 100, 255, 110, 120, 130, 255};
  const auto bytes = image_io::Encode(image);
  const auto first = image_io::Save(root, "示例.png", bytes);
  const auto second = image_io::Save(root, "示例.png", image_io::Encode(image.Crop(1, 0, 1, 2)));
  EXPECT_EQ(first.parent_path().parent_path(), directory / L"截图");
  EXPECT_EQ(second.filename(), fs::path(L"示例-2.png"));
  EXPECT_EQ(image_io::Decode(image_io::Load(first)).bgra, image.bgra);
  EXPECT_EQ(image_io::Decode(image_io::Load(second)).bgra, image.Crop(1, 0, 1, 2).bgra);
  EXPECT_THROW(image_io::Save(root, "../outside.png", bytes), std::invalid_argument);
  EXPECT_THROW(image_io::Save(root, "example:stream.png", bytes), std::invalid_argument);
}

TEST_F(MediaFiles, ClipboardMoviesSurviveOnlySuccessfulCopiesAndExpireAtNextLaunch) {
  const auto folder = directory / protocol::kRecordingClipboardDirectoryName;
  fs::path failed, copied;
  auto movie = std::make_shared<video_io::Recording>(directory / L"source.mp4");
  movie->frames = 30;
  std::ofstream(movie->path) << "video bytes";
  {
    video_io::Export job{};
    job.source = movie;
    job.range = {0, 30};
    job.format = protocol::kExportMP4;
    job.clipboard_directory = folder;
    failed = job.Run();
    ASSERT_TRUE(fs::is_regular_file(failed));
  }
  EXPECT_FALSE(fs::exists(failed));
  {
    video_io::Export job{};
    job.source = movie;
    job.range = {0, 30};
    job.format = protocol::kExportMP4;
    job.clipboard_directory = folder;
    copied = job.Run();
    job.Copied();
  }
  EXPECT_EQ(image_io::Load(copied), image_io::Load(movie->path));
  std::ofstream(folder / L"unrelated.mp4") << "keep";
  std::ofstream(directory / copied.filename()) << "export";
  video_io::ClearClipboardDirectory(folder);
  EXPECT_FALSE(fs::exists(copied));
  EXPECT_TRUE(fs::exists(folder / L"unrelated.mp4"));
  EXPECT_TRUE(fs::exists(directory / copied.filename()));
  EXPECT_TRUE(fs::exists(movie->path));
}

TEST_F(MediaFiles, SlowSamplesHoldThePreviousImageUntilTheNextCapture) {
  auto movie = std::make_shared<video_io::Recording>(directory / L"slow.mp4");
  movie->width = 320;
  movie->height = 240;
  movie->frames = 5;
  video_io::Writer writer(movie->path, movie->width, movie->height);
  PixelImage pixels(movie->width, movie->height);
  for (size_t i = 0; i < pixels.bgra.size(); i += 4) pixels.bgra[i + 2] = 255;
  writer.Write(pixels, 0);
  writer.Repeat(1);
  writer.Repeat(2);
  for (size_t i = 0; i < pixels.bgra.size(); i += 4) {
    pixels.bgra[i + 2] = 0;
    pixels.bgra[i + 1] = 255;
  }
  writer.Write(pixels, 3);
  writer.Repeat(4);
  writer.Finish();
  video_io::Reader player(movie);
  for (int i = 0; i < movie->frames; ++i) {
    const auto image = player.Read(i);
    EXPECT_GT(image.bgra[i < 3 ? 2 : 1], 180);
  }
}

TEST_F(MediaFiles, TrimReencodesOnlySelectedPicturesInOrderFromTimeZeroWithoutAudio) {
  video_io::Export trim{};
  trim.source = Record();
  trim.root = root;
  trim.range = {3, 12};
  trim.format = protocol::kExportMP4;
  auto output = std::make_shared<video_io::Recording>(trim.Run());
  output->width = trim.source->width;
  output->height = trim.source->height;
  output->frames = trim.range.Count();
  video_io::Reader player(output);
  const auto first = player.Read(0);
  const auto last = player.Read(output->frames - 1);
  EXPECT_GT(first.bgra[(40 * first.width + 120) * 4 + 1], 180);
  EXPECT_GT(first.bgra[(180 * first.width + 120) * 4 + 2], 180);
  EXPECT_GT(last.bgra[(40 * last.width + 120) * 4 + 2], 180);
  EXPECT_GT(last.bgra[(180 * last.width + 120) * 4], 180);
  EXPECT_EQ(player.Read(0).bgra, first.bgra);

  com_ptr<IMFSourceReader> reader;
  check_hresult(::MFCreateSourceReaderFromURL(output->path.c_str(), nullptr, reader.put()));
  com_ptr<IMFMediaType> type;
  check_hresult(reader->GetNativeMediaType(0, 0, type.put()));
  GUID subtype{};
  check_hresult(type->GetGUID(MF_MT_SUBTYPE, &subtype));
  EXPECT_TRUE(subtype == MFVideoFormat_H264);
  type = nullptr;
  EXPECT_EQ(reader->GetNativeMediaType(1, 0, type.put()), MF_E_INVALIDSTREAMNUMBER);
  LONGLONG earliest = media_frames::kTicks;
  int count = 0;
  for (;;) {
    DWORD flags = 0;
    LONGLONG time = 0;
    com_ptr<IMFSample> sample;
    check_hresult(reader->ReadSample(0, 0, nullptr, &flags, &time, sample.put()));
    ASSERT_FALSE(flags & MF_SOURCE_READERF_ERROR);
    if (sample) {
      ++count;
      earliest = std::min(earliest, time);
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
  }
  EXPECT_EQ(count, output->frames);
  EXPECT_EQ(earliest, 0);
}

TEST_F(MediaFiles, GifAndApngHonorTrimAndMaximumWidthAndCancellationLeavesTheMovie) {
  video_io::Export animation{};
  animation.source = Record();
  animation.root = root;
  animation.range = {3, 12};
  animation.fps = 10;
  animation.max_width = 160;
  animation.format = protocol::kExportGIF;
  const auto gif = animation.Run();
  auto factory = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory);
  com_ptr<IWICBitmapDecoder> decoder;
  check_hresult(factory->CreateDecoderFromFilename(gif.c_str(), nullptr, GENERIC_READ,
                                                    WICDecodeMetadataCacheOnLoad, decoder.put()));
  UINT count = 0;
  check_hresult(decoder->GetFrameCount(&count));
  EXPECT_EQ(count, 3u);
  com_ptr<IWICMetadataQueryReader> global;
  check_hresult(decoder->GetMetadataQueryReader(global.put()));
  PROPVARIANT loop{};
  check_hresult(global->GetMetadataByName(L"/appext/Data", &loop));
  ASSERT_EQ(loop.vt, VT_UI1 | VT_VECTOR);
  EXPECT_EQ(std::vector<BYTE>(loop.caub.pElems, loop.caub.pElems + loop.caub.cElems),
            std::vector<BYTE>({3, 1, 0, 0}));
  ::PropVariantClear(&loop);
  com_ptr<IWICBitmapFrameDecode> first;
  check_hresult(decoder->GetFrame(0, first.put()));
  com_ptr<IWICMetadataQueryReader> frame;
  check_hresult(first->GetMetadataQueryReader(frame.put()));
  PROPVARIANT delay{};
  check_hresult(frame->GetMetadataByName(L"/grctlext/Delay", &delay));
  EXPECT_EQ(delay.vt, VT_UI2);
  EXPECT_EQ(delay.uiVal, 10u);
  ::PropVariantClear(&delay);
  UINT width = 0;
  UINT height = 0;
  check_hresult(first->GetSize(&width, &height));
  EXPECT_EQ(width, 160u);
  EXPECT_EQ(height, 120u);
  animation.format = protocol::kExportAPNG;
  const auto apng = animation.Run();
  const auto image = image_io::Decode(image_io::Load(apng));
  EXPECT_EQ(image.width, 160);
  EXPECT_EQ(image.height, 120);
  EXPECT_GT(image.bgra[(20 * image.width + 60) * 4 + 1], 180);
  animation.cancel = true;
  EXPECT_TRUE(animation.Run().empty());
  EXPECT_TRUE(fs::is_regular_file(animation.source->path));
  EXPECT_EQ(std::distance(fs::directory_iterator(apng.parent_path()), fs::directory_iterator()), 1);
}

}
