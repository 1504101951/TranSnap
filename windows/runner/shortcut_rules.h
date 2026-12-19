#ifndef RUNNER_SHORTCUT_RULES_H_
#define RUNNER_SHORTCUT_RULES_H_

#include <optional>
#include <string>
#include <vector>

#include "key_names.h"
#include "protocol.h"

namespace shortcut_rules {

struct Shortcut {
  unsigned scan_code;
  key_names::Modifiers modifiers;
};

struct ToolbarSlot {
  int modifiers;
  int digit;
};

std::optional<ToolbarSlot> SlotOf(const Shortcut& shortcut);

struct Purpose {
  const char* preference_key;
  const char* title;
  const char* gesture;
};

inline constexpr Purpose kPurposes[] = {
    {protocol::kShortcutKey, "全局翻译快捷键", protocol::kHotkeyGesture},
    {protocol::kInputShortcutKey, "输入翻译快捷键", protocol::kInputHotkeyGesture},
    {protocol::kScreenshotShortcutKey, "区域截图快捷键", protocol::kScreenshotGesture},
    {protocol::kCaptionShortcutKey, "实时字幕", protocol::kSpeechCaptions},
    {protocol::kMeetingShortcutKey, "开始/停止录音", protocol::kSpeechMeeting},
};

inline constexpr char kDuplicateMessage[] = "全局快捷键不能相同。";

std::optional<Shortcut> Parse(const std::string& key, const std::vector<std::string>& modifiers,
                              std::string& error);

bool Same(const Shortcut& left, const Shortcut& right);

}

#endif
