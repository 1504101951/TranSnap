import 'dart:ffi';
import 'dart:ui' as ui;

import '../../common/constants/protocol/method_names.dart';

@Native<Pointer<Void> Function(Int64)>(
  symbol: NativeSymbols.copyScreenshotPixels,
)
external Pointer<Void> _copyScreenshotPixels(int token);

@Native<Pointer<Uint8> Function(Pointer<Void>)>(symbol: 'CFDataGetBytePtr')
external Pointer<Uint8> _bytes(Pointer<Void> data);

@Native<IntPtr Function(Pointer<Void>)>(symbol: 'CFDataGetLength')
external int _length(Pointer<Void> data);

@Native<Void Function(Pointer<Void>)>(symbol: 'CFRelease')
external void _release(Pointer<Void> data);

Future<ui.ImmutableBuffer?> readScreenshotPixels(int token) async {
  final data = _copyScreenshotPixels(token);
  if (data == nullptr) return null;
  try {
    return await ui.ImmutableBuffer.fromUint8List(
      _bytes(data).asTypedList(_length(data)),
    );
  } finally {
    _release(data);
  }
}
