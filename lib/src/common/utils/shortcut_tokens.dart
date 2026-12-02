import 'package:flutter/foundation.dart';

import '../constants/protocol/shortcut_keys.dart';

const _symbols = {
  ShortcutModifiers.control: '⌃',
  ShortcutModifiers.alt: '⌥',
  ShortcutModifiers.shift: '⇧',
  ShortcutModifiers.meta: '⌘',
};

const _windowsNames = {
  ShortcutModifiers.control: 'Ctrl',
  ShortcutModifiers.alt: 'Alt',
  ShortcutModifiers.shift: 'Shift',
  ShortcutModifiers.meta: 'Win',
};

List<String> shortcutTokens(Shortcut shortcut) {
  final names = defaultTargetPlatform == TargetPlatform.windows
      ? _windowsNames
      : _symbols;
  return [
    for (final MapEntry(key: modifier, value: name) in names.entries)
      if (shortcut.modifiers & modifier != 0) name,
    if (shortcut.label.isNotEmpty) shortcut.label,
  ];
}
