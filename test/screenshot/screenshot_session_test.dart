import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/screenshot/session/screenshot_session.dart';

import '../support/capture_pixels.dart';
import '../support/mock_channel.dart';

void main() {
  testWidgets('冻结帧解码后释放通道像素，编辑文档保留原始颜色与选区', (tester) async {
    const channel = MethodChannel('test/frozen-frame');
    mockChannel(channel, (call) async {
      if (call.method != MethodNames.getScreenshot) return null;
      return {
        'id': 'display-1',
        'pixels': Uint8List.fromList([0, 0, 255, 255, 255, 0, 0, 255]),
        'rowBytes': 8,
        'width': 2,
        'height': 1,
        'cropX': 1,
        'cropY': 0,
        'cropWidth': 1,
        'cropHeight': 1,
      };
    });
    final text = TextEditingController();
    addTearDown(text.dispose);
    final session = ScreenshotSession(
      channel: channel,
      textController: text,
      hooks: (
        focusText: () {},
        focusEditor: () {},
        closeDialog: () {},
        resetToolbarMotion: () {},
        prepareToolbarMotion: (_) {},
        editDrawingStyle: (_) {},
        openStickerPanel: () {},
      ),
    );
    addTearDown(session.dispose);
    await tester.pump();
    await awaitCaptureSource(tester);
    expect(session.document.imageSize, const Size(2, 1));
    expect(session.document.cropRect, const Rect.fromLTWH(1, 0, 1, 1));
    final rgba = await tester.runAsync(
      () => session.document.source!.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ),
    );
    expect(rgba!.buffer.asUint8List(), [255, 0, 0, 255, 0, 0, 255, 255]);
    expect(session.capture.containsKey('pixels'), isFalse);
  });
}
