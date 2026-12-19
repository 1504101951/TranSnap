#include "voice_controller.h"

#include <commctrl.h>
#include <flutter/method_result_functions.h>

#include <utility>

#include "channel_values.h"
#include "channel_work.h"
#include "meeting_audio.h"
#include "message_window.h"
#include "protocol.h"
#include "text_encoding.h"

namespace {

using V = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using channel_values::Get;
using channel_values::Require;

V Prompt(const Map& args) {
  const auto& prompt = Require<std::string>(args, "prompt");
  const auto message = Utf16FromUtf8(Require<std::string>(args, "message"));
  const bool consent = prompt == "consent";
  TASKDIALOGCONFIG dialog{};
  dialog.cbSize = sizeof(dialog);
  dialog.pszWindowTitle = L"TranSnap";
  dialog.pszMainInstruction = message.c_str();
  dialog.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION;
  if (consent) dialog.pszVerificationText = L"不再提示";
  const TASKDIALOG_BUTTON accept{IDOK, prompt == "exit" ? L"保存并退出" :
      prompt == "discard" ? L"放弃录音" : prompt == "error" ? L"好" : L"开始录音"};
  dialog.cButtons = 1;
  dialog.pButtons = &accept;
  if (prompt != "error") dialog.dwCommonButtons = TDCBF_CANCEL_BUTTON;
  if (prompt == "discard") dialog.nDefaultButton = IDCANCEL;
  BOOL skip = FALSE;
  int choice = 0;
  winrt::check_hresult(::TaskDialogIndirect(&dialog, &choice, nullptr, &skip));
  return V(Map{{V("accepted"), V(choice == IDOK)}, {V("skip"), V(skip != FALSE)}});
}

V Audio(const std::string& method, const Map& args) {
  const auto path = Utf16FromUtf8(Require<std::string>(args, "path"));
  const auto channel = Require<int>(args, "channel");
  if (method == protocol::kScanSpeech) {
    flutter::EncodableList ranges;
    voice::Segmentation detector(Require<std::string>(args, "models"),
        [&](int64_t start, int64_t end, std::span<const float>) {
          ranges.emplace_back(Map{{V("start"), V(start)}, {V("end"), V(end)}});
        });
    voice::MeetingAudio::Read(path, channel, 0, 0, [&](const auto& samples) { detector.Accept(samples); });
    detector.Finish();
    return V(std::move(ranges));
  }
  const bool speakers = method == protocol::kIdentifySpeakers;
  voice::Samples audio;
  const auto start = speakers ? 0 : Require<int>(args, "start");
  const auto end = speakers ? 0 : Require<int>(args, "end");
  voice::MeetingAudio::Read(path, channel, start, end, [&](const auto& samples) {
    audio.insert(audio.end(), samples.begin(), samples.end());
  });
  if (speakers) return V(voice::IdentifySpeakers(Require<std::string>(args, "models"), audio));
  if (audio.empty()) throw std::runtime_error("录音片段没有可读取的音频。");
  return V(voice::Pcm(audio));
}

}

void VoiceController::Connect(AuxiliaryWindow& settings, AuxiliaryWindow& history, TrayIcon& tray) {
  settings_ = &settings;
  history_ = &history;
  tray_ = &tray;
}

std::string VoiceController::MeetingSource() const {
  return Get<std::string>(bridge_.preferences_, protocol::kMeetingSourceKey).value_or(protocol::kSpeechBoth);
}

void VoiceController::Report(const std::string& message) const {
  message_window::Show(L"语音操作失败", Utf16FromUtf8(message), protocol::kAcknowledgeButton, bridge_.PrefersDark());
}

void VoiceController::UpdateTray() {
  if (!tray_) return;
  const bool active = !meeting_id_.empty();
  const auto elapsed = elapsed_ + (active && !paused_ ? ::GetTickCount64() - started_ : 0);
  tray_->SpeechStatus(caption_.GetHandle() != nullptr, active, paused_, static_cast<int>(elapsed / 1000));
}

void VoiceController::Tick() {
  UpdateTray();
  if (meeting_id_.empty() || paused_) return;
  main_thread::After(1000, [this, alive = std::weak_ptr<char>(alive_), start = started_]() {
    if (!alive.expired() && start == started_) Tick();
  });
}

bool VoiceController::Pending() const {
  return !meeting_id_.empty() || meeting_commands_ > 0 || quitting_;
}

bool VoiceController::ConfirmQuit() {
  if (confirmed_ || !Pending()) return true;
  if (!quitting_) {
    quitting_ = true;
    Command(protocol::kSpeechExit);
  }
  return false;
}

void VoiceController::Command(const std::string& action, const std::string& source) {
  const bool exiting = action == protocol::kSpeechExit;
  if (quitting_ && !exiting) return;
  Map args{{V("action"), V(action)}};
  if (!source.empty()) args.emplace(V("source"), V(source));
  const bool meeting = action == protocol::kSpeechMeeting;
  if (meeting) ++meeting_commands_;
  auto finish = [this, alive = std::weak_ptr<char>(alive_), meeting, exiting, action](
      bool accepted, const std::string& error) {
    if (alive.expired()) return;
    if (meeting) --meeting_commands_;
    if (exiting) {
      quitting_ = false;
      confirmed_ = accepted;
      if (confirmed_) ::PostMessageW(bridge_.overlay_window_, WM_CLOSE, 0, 0);
    }
    if (!error.empty()) Report(error);
    if (accepted && settings_ && (meeting || action == protocol::kSpeechSource)) settings_->Refresh();
    UpdateTray();
  };
  bridge_.platform_->InvokeMethod(protocol::kSpeechCommand, std::make_unique<V>(std::move(args)),
      std::make_unique<flutter::MethodResultFunctions<V>>(
          [finish](const V* value) {
            const auto* accepted = value ? std::get_if<bool>(value) : nullptr;
            finish(accepted && *accepted, {});
          },
          [finish](const std::string&, const std::string& message, const V*) { finish(false, message); },
          [finish]() { finish(false, "语音功能未就绪。"); }));
}

void VoiceController::Capture(const std::string& method, const Map& args, PlatformBridge::Result& result) {
  const auto alive = std::weak_ptr<char>(alive_);
  if (!capture_) {
    capture_ = std::make_unique<voice::Capture>([this, alive](Map event) {
      main_thread::Post([this, alive, event = std::move(event)]() mutable {
        if (alive.expired()) return;
        bridge_.platform_->InvokeMethod(protocol::kSpeechEvent, std::make_unique<V>(std::move(event)));
      });
    });
  }
  const auto id = Require<std::string>(args, "id");
  const bool meeting = Get<std::string>(args, "use") == protocol::kSpeechMeeting;
  const bool pause = Get<bool>(args, "paused").value_or(false);
  capture_->Request(method, args, [this, alive, method, id, meeting, pause,
      reply = channel_work::Reply(std::move(result))](int64_t value, const std::string& error) {
    if (alive.expired()) return;
    if (method == protocol::kEndSpeech && id == meeting_id_) {
      meeting_id_.clear();
      started_ = 0;
      elapsed_ = 0;
      paused_ = false;
      UpdateTray();
    }
    if (!error.empty()) {
      reply->Error(protocol::kSpeechFailedError, error);
      return;
    }
    if (method == protocol::kBeginSpeech && meeting) {
      meeting_id_ = id;
      started_ = ::GetTickCount64();
      elapsed_ = 0;
      paused_ = false;
      Tick();
    }
    if (method == protocol::kPauseSpeech && id == meeting_id_ && pause != paused_) {
      const auto now = ::GetTickCount64();
      if (pause) elapsed_ += now - started_;
      started_ = pause ? 0 : now;
      paused_ = pause;
      Tick();
    }
    if (method == protocol::kPauseSpeech) reply->Success();
    else reply->Success(V(value));
  });
}

bool VoiceController::Handle(const PlatformBridge::Call& call, PlatformBridge::Result& result) {
  const auto& method = call.method_name();
  const auto& args = channel_values::Arguments(call.arguments());
  try {
    if (method == protocol::kBeginSpeech || method == protocol::kEndSpeech || method == protocol::kPauseSpeech) {
      Capture(method, args, result);
    } else if (method == protocol::kTranscribeAudio) {
      const auto models = Require<std::string>(args, "models");
      const auto language = Require<std::string>(args, "language");
      const auto& bytes = Require<voice::Bytes>(args, "pcm");
      const auto generation = ++recognition_generation_;
      channel_work::Run(std::move(result), protocol::kSpeechFailedError,
          [engine = recognizer_, models, language, bytes]() {
            return V(engine->Decode(models, language, bytes));
          }, channel_work::Success);
      main_thread::After(30000, [this, alive = std::weak_ptr<char>(alive_), generation]() {
        if (alive.expired() || generation != recognition_generation_) return;
        main_thread::Background([engine = recognizer_]() { engine->Release(); });
      });
    } else if (method == protocol::kReadSpeechAudio || method == protocol::kScanSpeech ||
               method == protocol::kIdentifySpeakers) {
      channel_work::Run(std::move(result), protocol::kSpeechFailedError, [method, args]() {
        return Audio(method, args);
      }, channel_work::Success);
    } else if (method == protocol::kMeetingPrompt) {
      result->Success(Prompt(args));
    } else if (method == protocol::kPublishSpeechState) {
      if (settings_) settings_->Invoke(protocol::kPublishSpeechState, V(args));
      result->Success();
    } else if (method == protocol::kShowRecordings && history_) {
      if (history_->Open(protocol::kShowRecordings)) result->Success();
      else result->Error(protocol::kSpeechFailedError, "无法打开历史记录。");
    } else if (method == protocol::kRecordingsChanged) {
      if (settings_) settings_->Invoke(protocol::kRecordingsChanged, V(args));
      if (history_) history_->Invoke(protocol::kRecordingsChanged, V(args));
      const auto id = Get<std::string>(args, "id");
      if (!id || *id == detail_id_) detail_.Refresh();
      result->Success();
    } else if (method == protocol::kOpenSettings &&
               Get<std::string>(args, "page") == protocol::kSpeechSettings && settings_) {
      settings_->Open(protocol::kShowSpeechSettings);
      result->Success();
    } else {
      return WindowRequest(call, result);
    }
  } catch (...) {
    if (result) result->Error(protocol::kSpeechFailedError, channel_work::Error());
  }
  return true;
}
