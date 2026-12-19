import '../constants/protocol/shortcut_keys.dart';

String _displayLabel(Shortcut shortcut) {
  if (shortcut.key.length == 6 && shortcut.key.startsWith('Digit')) {
    return shortcut.key.substring(5);
  }
  return shortcut.label;
}

List<String> modifierTokens(int modifiers) {
  final names = ShortcutModifiers.displayNames;
  return [
    for (final MapEntry(key: modifier, value: name) in names.entries)
      if (modifiers & modifier != 0) name,
  ];
}

List<String> shortcutTokens(Shortcut shortcut) {
  final label = _displayLabel(shortcut);
  return [...modifierTokens(shortcut.modifiers), if (label.isNotEmpty) label];
}
