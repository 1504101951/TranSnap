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

struct Purpose {
  const char* preference_key;
  const char* title;
  const char* gesture;
};

inline constexpr Purpose kPurposes[] = {
    {protocol::kShortcutKey, "全局翻译快捷键", protocol::kHotkeyGesture},
    {protocol::kInputShortcutKey, "输入翻译快捷键", protocol::kInputHotkeyGesture},
    {protocol::kScreenshotShortcutKey, "区域截图快捷键", protocol::kScreenshotGesture},
};

inline constexpr char kDuplicateMessage[] = "翻译、输入翻译与截图快捷键不能相同。";

std::optional<Shortcut> Parse(const std::string& key, const std::vector<std::string>& modifiers,
                              std::string& error);

bool Same(const Shortcut& left, const Shortcut& right);

}

#endif
