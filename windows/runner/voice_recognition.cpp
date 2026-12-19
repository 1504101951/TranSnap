#include "voice_recognition.h"

#include <sherpa-onnx/c-api/c-api.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <limits>
#include <stdexcept>
#include <utility>

#include "protocol.h"

namespace voice {
namespace {

using V = flutter::EncodableValue;
constexpr int kRate = protocol::kSpeechRate;
constexpr int kWindow = 512;
constexpr int kMaxPhraseSeconds = 5;
constexpr int kMaxPhrase = kRate * kMaxPhraseSeconds;
constexpr int kThreads = 2;

int64_t Milliseconds(int64_t samples) {
  return samples * 1000 / kRate;
}

}

Bytes Pcm(std::span<const float> samples) {
  Bytes bytes(samples.size() * sizeof(int16_t));
  for (size_t i = 0; i < samples.size(); ++i) {
    const auto value = static_cast<int16_t>(std::clamp(std::lround(samples[i] * 32768.0f), -32768L, 32767L));
    std::memcpy(bytes.data() + i * sizeof(value), &value, sizeof(value));
  }
  return bytes;
}

struct Segmentation::Detector {
  std::unique_ptr<const SherpaOnnxVoiceActivityDetector, decltype(&SherpaOnnxDestroyVoiceActivityDetector)>
      vad{nullptr, SherpaOnnxDestroyVoiceActivityDetector};
  Phrase phrase;
  int64_t offset = 0;
  int64_t elapsed = 0;
  int64_t speaking = 0;

  Detector(const std::string& models, Phrase output) : phrase(std::move(output)) {
    const auto path = models + "/silero-vad-v5.onnx";
    SherpaOnnxVadModelConfig config{};
    config.sample_rate = kRate;
    config.provider = "cpu";
    config.num_threads = 1;
    config.silero_vad.model = path.c_str();
    config.silero_vad.window_size = kWindow;
    config.silero_vad.threshold = 0.5f;
    config.silero_vad.min_silence_duration = 0.6f;
    config.silero_vad.min_speech_duration = 0.25f;
    config.silero_vad.max_speech_duration = static_cast<float>(kMaxPhraseSeconds);
    vad.reset(SherpaOnnxCreateVoiceActivityDetector(&config, 30.0f));
    if (!vad) throw std::runtime_error("无法加载 Silero VAD 切句模型。");
  }

  void Drain() {
    while (!SherpaOnnxVoiceActivityDetectorEmpty(vad.get())) {
      std::unique_ptr<const SherpaOnnxSpeechSegment, decltype(&SherpaOnnxDestroySpeechSegment)> part(
          SherpaOnnxVoiceActivityDetectorFront(vad.get()), SherpaOnnxDestroySpeechSegment);
      if (!part) throw std::runtime_error("无法取得语音片段。");
      const auto start = offset + part->start;
      const auto count = std::min<int64_t>(part->n, offset + elapsed - start);
      for (int64_t pos = 0; pos < count; pos += kMaxPhrase) {
        const auto length = std::min<int64_t>(count - pos, kMaxPhrase);
        phrase(Milliseconds(start + pos), Milliseconds(start + pos + length),
               std::span<const float>(part->samples + pos, static_cast<size_t>(length)));
      }
      SherpaOnnxVoiceActivityDetectorPop(vad.get());
      speaking = 0;
    }
  }

  void Finish() {
    if (!elapsed) return;
    const auto tail = static_cast<int>(elapsed % kWindow);
    if (tail) {
      constexpr std::array<float, kWindow> silence{};
      SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad.get(), silence.data(), kWindow - tail);
    }
    SherpaOnnxVoiceActivityDetectorFlush(vad.get());
    Drain();
    SherpaOnnxVoiceActivityDetectorReset(vad.get());
    offset += elapsed;
    elapsed = 0;
    speaking = 0;
  }
};

Segmentation::Segmentation(const std::string& models, Phrase phrase)
    : detector_(std::make_unique<Detector>(models, std::move(phrase))) {}

Segmentation::~Segmentation() = default;

void Segmentation::Accept(std::span<const float> samples) {
  auto& state = *detector_;
  while (!samples.empty()) {
    const auto remaining = std::min<int64_t>(kWindow, kMaxPhrase - state.speaking);
    const auto count = static_cast<int32_t>(std::min(samples.size(), static_cast<size_t>(remaining)));
    SherpaOnnxVoiceActivityDetectorAcceptWaveform(state.vad.get(), samples.data(), count);
    state.elapsed += count;
    state.Drain();
    if (SherpaOnnxVoiceActivityDetectorDetected(state.vad.get())) {
      state.speaking += count;
      if (state.speaking >= kMaxPhrase) state.Finish();
    } else if (state.elapsed > static_cast<int64_t>(kRate) * 3600) {
      state.Finish();
    }
    samples = samples.subspan(static_cast<size_t>(count));
  }
}

void Segmentation::Finish() {
  detector_->Finish();
}

struct Recognizer::Engine {
  std::string models;
  std::string language;
  std::unique_ptr<const SherpaOnnxOfflineRecognizer, decltype(&SherpaOnnxDestroyOfflineRecognizer)>
      recognizer{nullptr, SherpaOnnxDestroyOfflineRecognizer};

  Engine(const std::string& folder, const std::string& code) : models(folder), language(code) {
    const auto model = models + "/model.int8.onnx";
    const auto tokens = models + "/tokens.txt";
    SherpaOnnxOfflineRecognizerConfig config{};
    config.feat_config.sample_rate = kRate;
    config.feat_config.feature_dim = 80;
    config.model_config.sense_voice.model = model.c_str();
    config.model_config.sense_voice.language = language.c_str();
    config.model_config.sense_voice.use_itn = 1;
    config.model_config.tokens = tokens.c_str();
    config.model_config.num_threads = kThreads;
    config.model_config.provider = "cpu";
    config.decoding_method = "greedy_search";
    recognizer.reset(SherpaOnnxCreateOfflineRecognizer(&config));
    if (!recognizer) throw std::runtime_error("无法加载 SenseVoice 语音识别模型。");
  }
};

std::string Recognizer::Decode(const std::string& models, const std::string& language, const Bytes& pcm) {
  if (pcm.empty() || pcm.size() % sizeof(int16_t)) throw std::invalid_argument("语音数据无效。");
  Samples samples(pcm.size() / sizeof(int16_t));
  for (size_t i = 0; i < samples.size(); ++i) {
    int16_t value;
    std::memcpy(&value, pcm.data() + i * sizeof(value), sizeof(value));
    samples[i] = value / 32768.0f;
  }
  std::lock_guard lock(mutex_);
  if (!engine_ || engine_->models != models || engine_->language != language) {
    engine_.reset();
    engine_ = std::make_shared<Engine>(models, language);
  }
  const auto* recognizer = engine_->recognizer.get();
  std::unique_ptr<const SherpaOnnxOfflineStream, decltype(&SherpaOnnxDestroyOfflineStream)> stream(
      SherpaOnnxCreateOfflineStream(recognizer), SherpaOnnxDestroyOfflineStream);
  if (!stream) throw std::runtime_error("无法创建语音识别任务。");
  SherpaOnnxAcceptWaveformOffline(stream.get(), kRate, samples.data(), static_cast<int32_t>(samples.size()));
  SherpaOnnxDecodeOfflineStream(recognizer, stream.get());
  std::unique_ptr<const SherpaOnnxOfflineRecognizerResult, decltype(&SherpaOnnxDestroyOfflineRecognizerResult)> result(
      SherpaOnnxGetOfflineStreamResult(stream.get()), SherpaOnnxDestroyOfflineRecognizerResult);
  if (!result || !result->text) throw std::runtime_error("SenseVoice 未返回识别结果。");
  return result->text;
}

void Recognizer::Release() {
  std::lock_guard lock(mutex_);
  engine_.reset();
}

flutter::EncodableList IdentifySpeakers(const std::string& models, const Samples& samples) {
  if (samples.empty() || samples.size() > static_cast<size_t>(std::numeric_limits<int32_t>::max())) {
    throw std::runtime_error("录音为空或超出说话人区分引擎的长度上限。");
  }
  const auto segmentation = models + "/pyannote-segmentation-3-0.onnx";
  const auto embedding = models + "/3dspeaker-campplus-zh-en.onnx";
  SherpaOnnxOfflineSpeakerDiarizationConfig config{};
  config.segmentation.pyannote.model = segmentation.c_str();
  config.segmentation.num_threads = kThreads;
  config.segmentation.provider = "cpu";
  config.embedding.model = embedding.c_str();
  config.embedding.num_threads = kThreads;
  config.embedding.provider = "cpu";
  config.clustering.num_clusters = -1;
  config.clustering.threshold = 0.5f;
  config.min_duration_on = 0.3f;
  config.min_duration_off = 0.5f;
  std::unique_ptr<const SherpaOnnxOfflineSpeakerDiarization, decltype(&SherpaOnnxDestroyOfflineSpeakerDiarization)>
      diarizer(SherpaOnnxCreateOfflineSpeakerDiarization(&config), SherpaOnnxDestroyOfflineSpeakerDiarization);
  if (!diarizer || SherpaOnnxOfflineSpeakerDiarizationGetSampleRate(diarizer.get()) != kRate) {
    throw std::runtime_error("无法加载说话人区分模型。");
  }
  std::unique_ptr<const SherpaOnnxOfflineSpeakerDiarizationResult,
                  decltype(&SherpaOnnxOfflineSpeakerDiarizationDestroyResult)> result(
      SherpaOnnxOfflineSpeakerDiarizationProcess(diarizer.get(), samples.data(), static_cast<int32_t>(samples.size())),
      SherpaOnnxOfflineSpeakerDiarizationDestroyResult);
  if (!result) throw std::runtime_error("说话人区分失败。");
  const auto count = SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(result.get());
  if (count <= 0) return {};
  std::unique_ptr<const SherpaOnnxOfflineSpeakerDiarizationSegment[],
                  decltype(&SherpaOnnxOfflineSpeakerDiarizationDestroySegment)> segments(
      SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime(result.get()),
      SherpaOnnxOfflineSpeakerDiarizationDestroySegment);
  if (!segments) throw std::runtime_error("无法读取说话人区分结果。");
  flutter::EncodableList intervals;
  for (int32_t i = 0; i < count; ++i) {
    const auto& segment = segments[static_cast<size_t>(i)];
    intervals.emplace_back(flutter::EncodableMap{
        {V("start"), V(std::llround(segment.start * 1000.0))},
        {V("end"), V(std::llround(segment.end * 1000.0))},
        {V("speaker"), V(segment.speaker)}});
  }
  return intervals;
}

}
