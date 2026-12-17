#include "meeting_audio.h"

#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <winrt/base.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <numbers>
#include <numeric>
#include <stdexcept>

#include "protocol.h"

namespace voice {
namespace {

using winrt::check_hresult;
using winrt::com_ptr;
constexpr int kRate = protocol::kMeetingRate;
constexpr int kDecimation = kRate / protocol::kSpeechRate;
constexpr int64_t kTicks = 10000000;
constexpr DWORD kAudioStream = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);

struct Foundation {
  Foundation() { check_hresult(::MFStartup(MF_VERSION)); }
  ~Foundation() { ::MFShutdown(); }
};

struct Locked {
  IMFMediaBuffer* buffer;
  BYTE* bytes = nullptr;
  DWORD length = 0;
  explicit Locked(IMFMediaBuffer* value) : buffer(value) {
    check_hresult(buffer->Lock(&bytes, nullptr, &length));
  }
  ~Locked() { buffer->Unlock(); }
};

int64_t Timestamp(int64_t frame) {
  return frame * kTicks / kRate;
}

com_ptr<IMFMediaType> AudioType(uint32_t channels, bool aac) {
  com_ptr<IMFMediaType> type;
  check_hresult(::MFCreateMediaType(type.put()));
  check_hresult(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio));
  check_hresult(type->SetGUID(MF_MT_SUBTYPE, aac ? MFAudioFormat_AAC : MFAudioFormat_PCM));
  check_hresult(type->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, channels));
  check_hresult(type->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, kRate));
  check_hresult(type->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16));
  if (aac) {
    check_hresult(type->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 16000));
    check_hresult(type->SetUINT32(MF_MT_AAC_PAYLOAD_TYPE, 0));
    check_hresult(type->SetUINT32(MF_MT_AAC_AUDIO_PROFILE_LEVEL_INDICATION, 0x29));
  } else {
    check_hresult(type->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, channels * 2));
    check_hresult(type->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, kRate * channels * 2));
    check_hresult(type->SetUINT32(MF_MT_ALL_SAMPLES_INDEPENDENT, TRUE));
  }
  return type;
}

}

Samples SpeechRate::Convert(std::span<const int16_t> input, size_t stride) {
  static const auto coefficients = [] {
    std::array<double, kTaps> taps{};
    constexpr auto pi = std::numbers::pi;
    constexpr double cutoff = 0.45 / kDecimation;
    for (size_t i = 0; i < kTaps; ++i) {
      const auto t = static_cast<double>(i) - (kTaps - 1) / 2.0;
      const auto sinc = t == 0 ? 2 * cutoff : std::sin(2 * pi * cutoff * t) / (pi * t);
      taps[i] = sinc * (0.54 - 0.46 * std::cos(2 * pi * static_cast<double>(i) / (kTaps - 1)));
    }
    const auto sum = std::accumulate(taps.begin(), taps.end(), 0.0);
    for (auto& tap : taps) tap /= sum;
    return taps;
  }();
  Samples output;
  output.reserve(input.size() / stride / kDecimation + 1);
  for (size_t sample = 0; sample < input.size(); sample += stride) {
    delay_[index_] = input[sample] / 32768.0f;
    index_ = (index_ + 1) % kTaps;
    if (++phase_ < kDecimation) continue;
    phase_ = 0;
    double value = 0;
    for (size_t i = 0; i < kTaps; ++i) value += delay_[(index_ + i) % kTaps] * coefficients[i];
    output.push_back(static_cast<float>(value));
  }
  return output;
}

struct MeetingAudio::Encoder {
  Foundation foundation;
  com_ptr<IMFSinkWriter> writer;
  DWORD stream = 0;
  uint32_t channels;
  int64_t position = 0;

  Encoder(const std::filesystem::path& path, uint32_t count) : channels(count) {
    com_ptr<IMFAttributes> config;
    check_hresult(::MFCreateAttributes(config.put(), 1));
    check_hresult(config->SetGUID(MF_TRANSCODE_CONTAINERTYPE, MFTranscodeContainerType_MPEG4));
    check_hresult(::MFCreateSinkWriterFromURL(path.c_str(), nullptr, config.get(), writer.put()));
    const auto encoded = AudioType(channels, true);
    const auto input = AudioType(channels, false);
    check_hresult(writer->AddStream(encoded.get(), &stream));
    check_hresult(writer->SetInputMediaType(stream, input.get(), nullptr));
    check_hresult(writer->BeginWriting());
  }
};

MeetingAudio::MeetingAudio(const std::filesystem::path& path, uint32_t channels)
    : encoder_(std::make_unique<Encoder>(path, channels)) {}

MeetingAudio::~MeetingAudio() = default;

void MeetingAudio::Write(std::span<const int16_t> frames) {
  auto& data = *encoder_;
  const auto length = static_cast<DWORD>(frames.size_bytes());
  const auto count = static_cast<int64_t>(frames.size() / data.channels);
  com_ptr<IMFMediaBuffer> buffer;
  check_hresult(::MFCreateMemoryBuffer(length, buffer.put()));
  {
    Locked writable(buffer.get());
    std::memcpy(writable.bytes, frames.data(), length);
  }
  check_hresult(buffer->SetCurrentLength(length));
  com_ptr<IMFSample> sample;
  check_hresult(::MFCreateSample(sample.put()));
  check_hresult(sample->AddBuffer(buffer.get()));
  check_hresult(sample->SetSampleTime(Timestamp(data.position)));
  check_hresult(sample->SetSampleDuration(Timestamp(data.position + count) - Timestamp(data.position)));
  check_hresult(data.writer->WriteSample(data.stream, sample.get()));
  data.position += count;
}

void MeetingAudio::Finish() {
  check_hresult(encoder_->writer->Finalize());
  encoder_.reset();
}

void MeetingAudio::Read(const std::filesystem::path& path, int channel, int64_t start, int64_t end,
                        const std::function<void(const Samples&)>& receive) {
  Foundation foundation;
  com_ptr<IMFSourceReader> reader;
  check_hresult(::MFCreateSourceReaderFromURL(path.c_str(), nullptr, reader.put()));
  com_ptr<IMFMediaType> encoded;
  check_hresult(reader->GetNativeMediaType(kAudioStream, 0, encoded.put()));
  uint32_t channels = 0;
  check_hresult(encoded->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels));
  if (channels > 2 || channel < 0 || static_cast<uint32_t>(channel) >= channels || start < 0 ||
      (end > 0 && end <= start)) throw std::invalid_argument("录音声道或时间范围无效。");
  const auto output = AudioType(channels, false);
  check_hresult(reader->SetCurrentMediaType(kAudioStream, nullptr, output.get()));
  if (start > 0) {
    PROPVARIANT position{};
    position.vt = VT_I8;
    position.hVal.QuadPart = start * (kTicks / 1000);
    check_hresult(reader->SetCurrentPosition(GUID_NULL, position));
  }
  const auto first = start * (kRate / 1000);
  const auto last = end * (kRate / 1000);
  SpeechRate rate;
  for (;;) {
    DWORD flags = 0;
    LONGLONG timestamp = 0;
    com_ptr<IMFSample> sample;
    check_hresult(reader->ReadSample(kAudioStream, 0, nullptr, &flags, &timestamp, sample.put()));
    if (flags & MF_SOURCE_READERF_ERROR) throw std::runtime_error("录音解码失败。");
    const auto frame = (timestamp * kRate + kTicks / 2) / kTicks;
    if (last && frame >= last) break;
    if (sample) {
      com_ptr<IMFMediaBuffer> buffer;
      check_hresult(sample->ConvertToContiguousBuffer(buffer.put()));
      const Locked view(buffer.get());
      const auto count = static_cast<int64_t>(view.length / (sizeof(int16_t) * channels));
      const auto from = std::max<int64_t>(first - frame, 0);
      const auto to = last ? std::min(count, last - frame) : count;
      if (from < to) {
        const auto* pcm = reinterpret_cast<const int16_t*>(view.bytes);
        const size_t offset = static_cast<size_t>(from) * channels + static_cast<size_t>(channel);
        const size_t length = static_cast<size_t>(to - from) * channels - static_cast<size_t>(channel);
        receive(rate.Convert(std::span<const int16_t>(pcm + offset, length), channels));
      }
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
  }
}

}
