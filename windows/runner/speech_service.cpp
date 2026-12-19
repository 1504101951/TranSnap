#include "speech_service.h"

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Media.SpeechSynthesis.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <utility>
#include <cwctype>

#include "main_thread.h"
#include "text_encoding.h"


namespace {

using winrt::Windows::Media::Core::MediaSource;
using winrt::Windows::Media::Playback::MediaPlayer;
using winrt::Windows::Media::SpeechSynthesis::SpeechSynthesizer;
using winrt::Windows::Media::SpeechSynthesis::VoiceInformation;

std::wstring Lower(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(),
                 [](wchar_t character) { return static_cast<wchar_t>(std::towlower(character)); });
  return text;
}

std::wstring PreferredTag(const std::string& language) {
  std::wstring tag = Lower(Utf16FromUtf8(language));
  std::replace(tag.begin(), tag.end(), L'_', L'-');
  if (tag == L"zh-hant" || tag == L"zh-tw" || tag == L"zh-hk") {
    return L"zh-tw";
  }
  if (tag == L"zh" || tag == L"zh-hans" || tag == L"zh-cn") {
    return L"zh-cn";
  }
  return tag;
}

VoiceInformation VoiceFor(const std::string& language) {
  std::wstring preferred = PreferredTag(language);
  std::wstring base = preferred.substr(0, preferred.find(L'-'));
  VoiceInformation fallback{nullptr};
  for (const auto& voice : SpeechSynthesizer::AllVoices()) {
    std::wstring tag = Lower(std::wstring(voice.Language()));
    if (tag == preferred || tag.rfind(preferred + L"-", 0) == 0) {
      return voice;
    }
    if (!fallback && tag.substr(0, tag.find(L'-')) == base) {
      fallback = voice;
    }
  }
  return fallback;
}

}

struct SpeechService::State {
  SpeechSynthesizer synthesizer;
  MediaPlayer player{nullptr};
  std::function<void()> finish;
  unsigned long long generation = 0;

  void Finish(unsigned long long request) {
    if (request != generation || !finish) return;
    auto reply = std::exchange(finish, {});
    player = nullptr;
    reply();
  }
};

SpeechService::SpeechService() : state_(std::make_shared<State>()) {}

SpeechService::~SpeechService() {
  Stop();
}

void SpeechService::Speak(const std::string& text, const std::string& language,
                          std::function<void()> finish) {
  Stop();
  VoiceInformation voice = VoiceFor(language);
  state_->synthesizer.Voice(voice ? voice : SpeechSynthesizer::DefaultVoice());
  const auto request = ++state_->generation;
  std::weak_ptr<State> weak = state_;
  auto finished = [weak, request](const MediaPlayer&, const auto&) {
    main_thread::Post([weak, request]() {
      if (auto state = weak.lock()) state->Finish(request);
    });
  };
  MediaPlayer player;
  player.MediaEnded(finished);
  player.MediaFailed(finished);
  state_->synthesizer.SynthesizeTextToStreamAsync(winrt::hstring(Utf16FromUtf8(text)))
      .Completed([weak, request](const auto& operation, auto status) {
        main_thread::Post([weak, request, operation, status]() {
          auto state = weak.lock();
          if (!state || state->generation != request || !state->finish) return;
          if (status != winrt::Windows::Foundation::AsyncStatus::Completed) {
            state->Finish(request);
            return;
          }
          try {
            auto stream = operation.GetResults();
            state->player.Source(MediaSource::CreateFromStream(stream, stream.ContentType()));
            state->player.Play();
          } catch (const winrt::hresult_error&) {
            state->Finish(request);
          }
        });
      });
  state_->player = std::move(player);
  state_->finish = std::move(finish);
}

void SpeechService::Stop() {
  if (!state_->finish) return;
  state_->player.Pause();
  state_->player.Source(nullptr);
  state_->Finish(state_->generation);
}
