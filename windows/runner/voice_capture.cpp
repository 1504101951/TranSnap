#include "voice_capture.h"

#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <winrt/base.h>

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <vector>
#include <cstdint>
#include <deque>
#include <map>
#include <mutex>
#include <stdexcept>
#include <thread>
#include <utility>

#include "channel_values.h"
#include "channel_work.h"
#include "meeting_audio.h"
#include "protocol.h"
#include "text_encoding.h"

namespace voice {
namespace {

using V = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using channel_values::Require;
using winrt::check_hresult;
using winrt::com_ptr;
constexpr int64_t kTicks = 10000000;
constexpr int kRate = protocol::kMeetingRate;
constexpr int kBatch = kRate / 10;

int64_t Now() {
  static const auto frequency = [] {
    LARGE_INTEGER value{};
    ::QueryPerformanceFrequency(&value);
    return value.QuadPart;
  }();
  LARGE_INTEGER time{};
  ::QueryPerformanceCounter(&time);
  return time.QuadPart / frequency * kTicks + time.QuadPart % frequency * kTicks / frequency;
}

int64_t Epoch() {
  using namespace std::chrono;
  return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}

class Endpoint {
 public:
  explicit Endpoint(bool loopback) {
    auto devices = winrt::create_instance<IMMDeviceEnumerator>(__uuidof(MMDeviceEnumerator));
    com_ptr<IMMDevice> device;
    check_hresult(devices->GetDefaultAudioEndpoint(loopback ? eRender : eCapture, eConsole, device.put()));
    check_hresult(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, client_.put_void()));
    WAVEFORMATEX format{};
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = 1;
    format.nSamplesPerSec = kRate;
    format.wBitsPerSample = 16;
    format.nBlockAlign = 2;
    format.nAvgBytesPerSec = kRate * format.nBlockAlign;
    DWORD flags = AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
    if (loopback) flags |= AUDCLNT_STREAMFLAGS_LOOPBACK;
    const auto result = client_->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, kTicks / 4, 0, &format, nullptr);
    if (!loopback && result == E_ACCESSDENIED) {
      throw std::runtime_error("请在 Windows 隐私和安全性设置中允许桌面应用访问麦克风。");
    }
    check_hresult(result);
    check_hresult(client_->GetService(__uuidof(IAudioCaptureClient), capture_.put_void()));
    check_hresult(client_->Start());
  }

  ~Endpoint() {
    client_->Stop();
  }

  void Read(const std::function<void(int64_t, const int16_t*, uint32_t)>& consume) {
    for (;;) {
      UINT32 count = 0;
      check_hresult(capture_->GetNextPacketSize(&count));
      if (!count) return;
      BYTE* data = nullptr;
      DWORD flags = 0;
      UINT64 timestamp = 0;
      const auto result = capture_->GetBuffer(&data, &count, &flags, nullptr, &timestamp);
      if (result == AUDCLNT_S_BUFFER_EMPTY) return;
      check_hresult(result);
      const auto now = Now();
      auto start = static_cast<int64_t>(timestamp);
      if ((flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) || start < now - kTicks || start > now + kTicks) {
        start = now - count * kTicks / kRate;
      }
      const auto* samples = (flags & AUDCLNT_BUFFERFLAGS_SILENT) ? nullptr : reinterpret_cast<const int16_t*>(data);
      try {
        consume(start, samples, count);
      } catch (...) {
        capture_->ReleaseBuffer(count);
        throw;
      }
      check_hresult(capture_->ReleaseBuffer(count));
    }
  }

 private:
  com_ptr<IAudioClient> client_;
  com_ptr<IAudioCaptureClient> capture_;
};

struct Track {
  std::string source;
  std::deque<int16_t> pending;
  SpeechRate rate;
  std::unique_ptr<Segmentation> vad;

  void Append(int64_t offset, const int16_t* samples, uint32_t count) {
    const auto existing = static_cast<int64_t>(pending.size());
    const auto skip = std::max<int64_t>(existing - offset, 0);
    if (skip >= static_cast<int64_t>(count)) return;
    if (offset > existing) pending.resize(static_cast<size_t>(offset), 0);
    if (samples) {
      pending.insert(pending.end(), samples + skip, samples + count);
    } else {
      pending.insert(pending.end(), static_cast<size_t>(count - skip), 0);
    }
  }
};

class Subscription {
 public:
  Subscription(const Map& args, Capture::Event event)
      : id_(Require<std::string>(args, "id")), event_(std::move(event)),
        recognize_(Require<bool>(args, "recognize")) {
    const bool local = Require<std::string>(args, "engine") == protocol::kSpeechLocal;
    for (const auto& name : Require<flutter::EncodableList>(args, "sources")) {
      auto& track = tracks_.emplace_back();
      track.source = std::get<std::string>(name);
      if (local && recognize_) {
        track.vad = std::make_unique<Segmentation>(Require<std::string>(args, "models"),
            [this, source = track.source](int64_t start, int64_t end, std::span<const float> samples) {
              event_({{V("event"), V(protocol::kSpeechSegment)}, {V("id"), V(id_)},
                      {V("source"), V(source)}, {V("start"), V(start)}, {V("end"), V(end)},
                      {V("pcm"), V(Pcm(samples))}});
            });
      }
    }
    if (tracks_.empty() || tracks_.size() > 2) throw std::invalid_argument("录音来源无效。");
    if (Require<std::string>(args, "use") == protocol::kSpeechMeeting) {
      file_ = std::make_unique<MeetingAudio>(Utf16FromUtf8(Require<std::string>(args, "path")),
                                            static_cast<uint32_t>(tracks_.size()));
    }
    origin_ = Now();
  }

  bool Uses(const std::string& source) const {
    return std::any_of(tracks_.begin(), tracks_.end(), [&](const Track& track) {
      return track.source == source;
    });
  }

  void Append(const std::string& source, int64_t time, const int16_t* data, uint32_t count) {
    if (paused_ || failed_) return;
    const int64_t offset = (time - origin_) * kRate / kTicks - elapsed_;
    for (auto& track : tracks_) {
      if (track.source == source) track.Append(offset, data, count);
    }
  }

  void Flush(int64_t time, bool final) {
    if (paused_ || failed_) return;
    const auto until = (time - origin_) * kRate / kTicks;
    while (elapsed_ < until && (final || until - elapsed_ >= kBatch)) {
      const auto count = static_cast<size_t>(std::min<int64_t>(until - elapsed_, kBatch));
      std::vector<int16_t> interleaved(count * tracks_.size());
      for (size_t index = 0; index < tracks_.size(); ++index) {
        auto& track = tracks_[index];
        const auto available = std::min(count, track.pending.size());
        std::vector<int16_t> audio(count);
        for (size_t frame = 0; frame < available; ++frame) {
          audio[frame] = track.pending.front();
          track.pending.pop_front();
          interleaved[frame * tracks_.size() + index] = audio[frame];
        }
        if (!recognize_) continue;
        auto speech = track.rate.Convert(audio);
        if (speech.empty()) continue;
        if (track.vad) {
          track.vad->Accept(speech);
        } else {
          event_({{V("event"), V(protocol::kSpeechSamples)}, {V("id"), V(id_)},
                  {V("source"), V(track.source)}, {V("pcm"), V(Pcm(speech))}});
        }
      }
      if (file_) file_->Write(interleaved);
      elapsed_ += static_cast<int64_t>(count);
    }
    if (final) {
      for (auto& track : tracks_) {
        track.pending.clear();
        if (track.vad) track.vad->Finish();
      }
    }
  }

  void Pause(bool pause) {
    if (paused_ == pause) return;
    if (pause) {
      Flush(Now(), true);
    } else {
      origin_ = Now() - elapsed_ * kTicks / kRate;
    }
    paused_ = pause;
  }

  int64_t Finish(bool discard) {
    if (discard) return 0;
    Flush(Now(), true);
    if (file_) file_->Finish();
    return elapsed_ * 1000 / kRate;
  }

  void Fail(const std::string& reason) {
    if (failed_) return;
    failed_ = true;
    event_({{V("id"), V(id_)}, {V("event"), V(protocol::kSpeechError)}, {V("error"), V(reason)}});
  }

 private:
  std::string id_;
  Capture::Event event_;
  bool recognize_;
  std::vector<Track> tracks_;
  std::unique_ptr<MeetingAudio> file_;
  int64_t origin_ = 0;
  int64_t elapsed_ = 0;
  bool paused_ = false;
  bool failed_ = false;
};

}

struct Capture::Worker {
  struct Command {
    std::string method;
    Map args;
    Completion complete;
  };

  Event event;
  std::mutex mutex;
  std::condition_variable wake;
  std::deque<Command> commands;
  bool stopping = false;
  std::map<std::string, std::unique_ptr<Endpoint>> endpoints;
  std::map<std::string, std::unique_ptr<Subscription>> active;
  std::thread thread;

  explicit Worker(Event output) : event(std::move(output)), thread([this]() { Run(); }) {}

  ~Worker() {
    {
      std::lock_guard lock(mutex);
      stopping = true;
    }
    wake.notify_one();
    thread.join();
  }

  void Poll() {
    for (auto& [source, endpoint] : endpoints) {
      if (!endpoint) continue;
      try {
        endpoint->Read([&](int64_t time, const int16_t* samples, uint32_t count) {
          for (auto& entry : active) entry.second->Append(source, time, samples, count);
        });
      } catch (...) {
        endpoint.reset();
        const auto message = channel_work::Error();
        for (auto& entry : active) {
          if (entry.second->Uses(source)) entry.second->Fail(message);
        }
      }
    }
    const auto time = Now() - kTicks / 10;
    for (auto& entry : active) {
      try {
        entry.second->Flush(time, false);
      } catch (...) {
        entry.second->Fail(channel_work::Error());
      }
    }
  }

  int64_t Execute(const std::string& method, const Map& args) {
    const auto& id = Require<std::string>(args, "id");
    if (method == protocol::kBeginSpeech) {
      for (const auto& value : Require<flutter::EncodableList>(args, "sources")) {
        const auto& name = std::get<std::string>(value);
        auto& endpoint = endpoints[name];
        if (!endpoint) endpoint = std::make_unique<Endpoint>(name == protocol::kSpeechSystem);
      }
      active[id] = std::make_unique<Subscription>(args, event);
      return Epoch();
    }
    const auto it = active.find(id);
    if (it == active.end()) return 0;
    if (method == protocol::kPauseSpeech) {
      it->second->Pause(Require<bool>(args, "paused"));
      return 0;
    }
    auto item = std::move(it->second);
    active.erase(it);
    return item->Finish(Require<bool>(args, "discard"));
  }

  void Run() {
    const auto initialized = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    for (;;) {
      std::unique_lock lock(mutex);
      auto ready = [this]() { return stopping || !commands.empty(); };
      if (active.empty()) wake.wait(lock, ready);
      else wake.wait_for(lock, std::chrono::milliseconds(10), ready);
      if (stopping) break;
      auto pending = std::move(commands);
      commands.clear();
      lock.unlock();
      Poll();
      for (auto& command : pending) {
        int64_t value = 0;
        std::string error;
        try {
          check_hresult(initialized);
          value = Execute(command.method, command.args);
        } catch (...) {
          error = channel_work::Error();
        }
        std::erase_if(endpoints, [this](const auto& pair) {
          return std::none_of(active.begin(), active.end(), [&](const auto& item) {
            return item.second->Uses(pair.first);
          });
        });
        main_thread::Post([reply = std::move(command.complete), value, error]() { reply(value, error); });
      }
    }
    active.clear();
    endpoints.clear();
    if (SUCCEEDED(initialized)) ::CoUninitialize();
  }
};

Capture::Capture(Event event) : worker_(std::make_unique<Worker>(std::move(event))) {}

Capture::~Capture() = default;

void Capture::Request(const std::string& method, const Map& args, Completion completion) {
  {
    std::lock_guard lock(worker_->mutex);
    worker_->commands.push_back({method, args, std::move(completion)});
  }
  worker_->wake.notify_one();
}

}
