import 'package:flutter/services.dart';

import '../../common/constants/protocol/selection_gesture_types.dart';

abstract final class PasteTarget {
  static String decide({
    required bool hasFocus,
    required bool focusIsSelection,
    required bool focusIsTextInput,
    required bool focusIsSecure,
    bool focusedOnly = false,
    int? candidates,
  }) {
    if (focusedOnly) {
      return focusIsTextInput && !focusIsSecure
          ? PasteTargetActions.paste
          : PasteTargetActions.none;
    }
    if (!hasFocus || focusIsSelection || focusIsTextInput && !focusIsSecure) {
      return PasteTargetActions.paste;
    }
    if (candidates == null) return PasteTargetActions.search;
    return candidates == 1
        ? PasteTargetActions.focusCandidate
        : PasteTargetActions.none;
  }

  static String handle(MethodCall call) {
    final facts = Map<Object?, Object?>.from(call.arguments as Map);
    return decide(
      hasFocus: facts['hasFocus'] as bool,
      focusIsSelection: facts['focusIsSelection'] as bool,
      focusIsTextInput: facts['focusIsTextInput'] as bool,
      focusIsSecure: facts['focusIsSecure'] as bool,
      focusedOnly: facts['focusedOnly'] as bool,
      candidates: facts['candidates'] as int?,
    );
  }
}
