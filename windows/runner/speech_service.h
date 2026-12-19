#ifndef RUNNER_SPEECH_SERVICE_H_
#define RUNNER_SPEECH_SERVICE_H_

#include <functional>
#include <memory>
#include <string>

class SpeechService {
 public:
  SpeechService();
  ~SpeechService();

  void Speak(const std::string& text, const std::string& language, std::function<void()> finish);

  void Stop();

 private:
  struct State;
  std::shared_ptr<State> state_;
};

#endif
