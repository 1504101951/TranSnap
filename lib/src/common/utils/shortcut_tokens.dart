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

String _displayLabel(Shortcut shortcut) {
  if (shortcut.key.length == 6 && shortcut.key.startsWith('Digit')) {
    return shortcut.key.substring(5);
  }
  return shortcut.label;
}

List<String> modifierTokens(int modifiers) {
  final names = defaultTargetPlatform == TargetPlatform.windows
      ? _windowsNames
      : _symbols;
  return [
    for (final MapEntry(key: modifier, value: name) in names.entries)
      if (modifiers & modifier != 0) name,
  ];
}

List<String> shortcutTokens(Shortcut shortcut) {
  final label = _displayLabel(shortcut);
  return [...modifierTokens(shortcut.modifiers), if (label.isNotEmpty) label];
}
