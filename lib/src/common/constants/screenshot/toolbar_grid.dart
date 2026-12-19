import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../utils/shortcut_tokens.dart';
import '../protocol/shortcut_keys.dart';

abstract final class ToolbarModifiers {
  static bool get requiresAssignment =>
      defaultTargetPlatform == TargetPlatform.windows;

  static List<int> get allowed => requiresAssignment
      ? [for (var mask = 1; mask <= ShortcutModifiers.allowed; mask++) mask]
      : _preset;

  static const _preset = [
    ShortcutModifiers.meta,
    ShortcutModifiers.alt,
    ShortcutModifiers.control,
    ShortcutModifiers.meta | ShortcutModifiers.alt,
    ShortcutModifiers.meta | ShortcutModifiers.control,
    ShortcutModifiers.alt | ShortcutModifiers.control,
    ShortcutModifiers.meta | ShortcutModifiers.alt | ShortcutModifiers.control,
  ];

  static String label(int modifiers) =>
      modifierTokens(modifiers).join(requiresAssignment ? '+' : '');

  static String shortcutLabel(int modifiers, int digit) =>
      '${label(modifiers)}${requiresAssignment ? '+' : ''}${ToolbarGrid.keys[digit - 1].label}';

  static int get held =>
      pressed() &
      (requiresAssignment
          ? ShortcutModifiers.allowed
          : ShortcutModifiers.required);

  static bool get editingModifierPressed => requiresAssignment
      ? HardwareKeyboard.instance.isControlPressed
      : HardwareKeyboard.instance.isMetaPressed;

  static bool get redoWithY =>
      requiresAssignment && HardwareKeyboard.instance.isControlPressed;

  static int pressed() =>
      (HardwareKeyboard.instance.isControlPressed
          ? ShortcutModifiers.control
          : 0) |
      (HardwareKeyboard.instance.isAltPressed ? ShortcutModifiers.alt : 0) |
      (HardwareKeyboard.instance.isShiftPressed ? ShortcutModifiers.shift : 0) |
      (HardwareKeyboard.instance.isMetaPressed ? ShortcutModifiers.meta : 0);
}

typedef ToolbarShortcut = ({int modifiers, int digit});

abstract final class ToolbarGrid {
  static int get slots => keys.length;
  static const maxColumns = 8;

  static bool canAddColumn(int count) =>
      count < maxColumns &&
      (ToolbarModifiers.requiresAssignment ||
          count < ToolbarModifiers.allowed.length);

  static const groupsPerLine = 2;

  static const buttonSize = 32.0;
  static const buttonGap = 4.0;
  static const blockPadding = 4.0;
  static const blockRadius = 12.0;
  static const blockGap = 8.0;
  static const hintExtent = 24.0;
  static const hintFont = 11.0;
  static const tabKeycapFont = 8.0;
  static const tabKeycapBorder = 1.2;
  static const tabKeycapRadius = 3.0;
  static const blockThickness = buttonSize + blockPadding * 2;

  static const trayPadding = 2.0;
  static const trayButton = 28.0;
  static const trayButtonRadius = 7.0;
  static const trayRadius = 9.0;
  static const trayThickness = trayButton + trayPadding * 2;
  static const trayCaretHeight = 4.0;
  static const trayCaretWidth = 12.0;
  static const traySeparatorLength = 16.0;
  static const traySeparatorGap = 4.0;

  static const lineGap = 4.0;

  static List<int> get defaultModifiers => ToolbarModifiers.requiresAssignment
      ? const [0, 0]
      : const [ShortcutModifiers.meta, ShortcutModifiers.alt];

  static const keys = [
    (code: 'Digit1', physical: PhysicalKeyboardKey.digit1, label: '1'),
    (code: 'Digit2', physical: PhysicalKeyboardKey.digit2, label: '2'),
    (code: 'Digit3', physical: PhysicalKeyboardKey.digit3, label: '3'),
    (code: 'Digit4', physical: PhysicalKeyboardKey.digit4, label: '4'),
    (code: 'Digit5', physical: PhysicalKeyboardKey.digit5, label: '5'),
    (code: 'Digit6', physical: PhysicalKeyboardKey.digit6, label: '6'),
    (code: 'Digit7', physical: PhysicalKeyboardKey.digit7, label: '7'),
    (code: 'Digit8', physical: PhysicalKeyboardKey.digit8, label: '8'),
    (code: 'Digit9', physical: PhysicalKeyboardKey.digit9, label: '9'),
    (code: 'Digit0', physical: PhysicalKeyboardKey.digit0, label: '0'),
    (code: 'Minus', physical: PhysicalKeyboardKey.minus, label: '-'),
    (code: 'Equal', physical: PhysicalKeyboardKey.equal, label: '='),
  ];

  static ToolbarShortcut? slotOf(String key, int modifiers) {
    final index = keys.indexWhere((entry) => entry.code == key);
    if (index < 0 ||
        (!ToolbarModifiers.requiresAssignment &&
            modifiers & ShortcutModifiers.shift != 0)) {
      return null;
    }
    return (modifiers: modifiers, digit: index + 1);
  }

  static final digits = {
    for (final (index, key) in keys.indexed) key.physical: index + 1,
  };
}
