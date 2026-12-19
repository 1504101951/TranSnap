import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/screenshot/screenshot_enums.dart';

class NativeCursor extends MouseCursor {
  NativeCursor.resize(String direction, {required this.channel})
    : method = MethodNames.setResizeCursor,
      arguments = {'direction': direction};

  NativeCursor.brush({
    required double diameter,
    required int? color,
    required this.channel,
  }) : method = MethodNames.setBrushCursor,
       arguments = {'diameter': diameter, 'color': color};

  static const minimumBrushDiameter = 6.0;

  final String method;
  final Map<String, Object?> arguments;
  final MethodChannel channel;

  @override
  MouseCursorSession createSession(int device) =>
      _NativeCursorSession(this, device);

  @override
  String get debugDescription => 'native-$method-$arguments';

  @override
  bool operator ==(Object other) =>
      other is NativeCursor &&
      other.method == method &&
      mapEquals(other.arguments, arguments) &&
      other.channel.name == channel.name;

  @override
  int get hashCode =>
      Object.hash(method, Object.hashAll(arguments.values), channel.name);
}

class _NativeCursorSession extends MouseCursorSession {
  _NativeCursorSession(NativeCursor super.cursor, super.device);

  @override
  Future<void> activate() {
    final native = cursor as NativeCursor;
    return native.channel.invokeMethod<void>(native.method, native.arguments);
  }

  @override
  void dispose() {
    if (!ScreenshotDefaults.clearsBrushCursorOnDispose) return;
    final native = cursor as NativeCursor;
    unawaited(
      native.channel.invokeMethod<void>(MethodNames.setBrushCursor, {
        'diameter': 0.0,
      }),
    );
  }
}
