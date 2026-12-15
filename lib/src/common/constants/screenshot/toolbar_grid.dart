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
      '${label(modifiers)}${requiresAssignment ? '+' : ''}$digit';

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

abstract final class ToolbarGrid {
  static const slots = 6;
  static const maxColumns = 8;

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

  static const digitKeys = [
    'Digit1',
    'Digit2',
    'Digit3',
    'Digit4',
    'Digit5',
    'Digit6',
  ];

  static ({int modifiers, int digit})? slotOf(String key, int modifiers) {
    final index = digitKeys.indexOf(key);
    if (index < 0 ||
        (!ToolbarModifiers.requiresAssignment &&
            modifiers & ShortcutModifiers.shift != 0)) {
      return null;
    }
    return (modifiers: modifiers, digit: index + 1);
  }

  static final digits = {
    PhysicalKeyboardKey.digit1: 1,
    PhysicalKeyboardKey.digit2: 2,
    PhysicalKeyboardKey.digit3: 3,
    PhysicalKeyboardKey.digit4: 4,
    PhysicalKeyboardKey.digit5: 5,
    PhysicalKeyboardKey.digit6: 6,
  };
}
