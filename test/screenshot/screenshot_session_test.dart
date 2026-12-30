import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/payload_keys.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/screenshot/editor/edit_document.dart';
import 'package:transnap/src/screenshot/session/screenshot_session.dart';

import '../support/capture_pixels.dart';
import '../support/mock_channel.dart';

ScreenshotSession _session(MethodChannel channel) {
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
      confirmDiscard: () async => false,
    ),
  );
  addTearDown(session.dispose);
  return session;
}

Map<String, Object> _frame() => {
  'id': 'display',
  'pixels': Uint8List.fromList([
    for (var i = 0; i < 40 * 30; i++) ...[255, 0, 0, 255],
  ]),
  'rowBytes': 40 * 4,
  'width': 40,
  'height': 30,
  'capturedAt': 0,
};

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
    final session = _session(channel);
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

  testWidgets(
    '带标注与美化的选区按实际倍率导出，macOS 预乘 RGBA 与 Windows PNG 解码像素一致',
    (tester) async {
      const channel = MethodChannel('test/export-selection');
      late Map payload;
      mockChannel(channel, (call) async {
        switch (call.method) {
          case MethodNames.getScreenshot:
            return {
              'id': 'display',
              'pixels': Uint8List.fromList([
                for (var i = 0; i < 40 * 30; i++) ...[255, 0, 0, 255],
              ]),
              'rowBytes': 40 * 4,
              'width': 40,
              'height': 30,
              'capturedAt': 0,
              PreferenceKeys.screenshotConfirmAction: 'copyAndSave',
            };
          case MethodNames.saveScreenshot:
            payload = call.arguments as Map;
            return '/tmp/截图.png';
        }
        return null;
      });
      final session = _session(channel);
      await tester.pump();
      await awaitCaptureSource(tester);
      session.pixelRatio = 2;
      session.document.setCrop(const Rect.fromLTWH(2, 3, 32, 24));
      session.document.addAnnotation(
        EditAnnotation(
          id: '',
          kind: AnnotationKind.mask,
          color: const Color(0xFF117AC2),
          bounds: const Rect.fromLTWH(12, 10, 8, 8),
        ),
      );
      final edit = session.beginBeautifyEdit();
      session.finishBeautifyEdit(edit, edit.initial, true);
      session.setBeautifyPadding(4);
      session.setBeautifyCornerRadius(3);
      await tester.runAsync(() async {
        final expected = await session.document.renderPng(
          beautify: session.beautify,
          unit: session.pixelRatio,
        );
        await session.confirm();
        expect(payload['copy'], isTrue);
        if (defaultTargetPlatform == TargetPlatform.windows) {
          expect(payload['bytes'], expected);
          expect(payload.containsKey(PayloadKeys.rgba), isFalse);
          return;
        }
        expect(payload.containsKey('bytes'), isFalse);
        expect(payload[PayloadKeys.width], 48);
        expect(payload[PayloadKeys.height], 40);
        final png = await decodePng(expected);
        final pixels = await png.toByteData(format: ui.ImageByteFormat.rawRgba);
        png.dispose();
        final rgba = payload[PayloadKeys.rgba] as Uint8List;
        expect(rgba, Uint8List.sublistView(pixels!));
        final center = (19 * 48 + 22) * 4;
        expect(rgba.sublist(center, center + 4), [17, 122, 194, 255]);
      });
      expect(session.busy, isFalse);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('有未导出的标注时先提示，再按一次才关闭；导出后直接关闭，继续标注后重新提示', (tester) async {
    const channel = MethodChannel('test/discard-annotations');
    final calls = <String>[];
    mockChannel(channel, (call) async {
      calls.add(call.method);
      return call.method == MethodNames.getScreenshot ? _frame() : null;
    });
    final session = _session(channel);
    await tester.pump();
    await awaitCaptureSource(tester);
    session.document.setCrop(const Rect.fromLTWH(0, 0, 40, 30));
    void annotate(double x) => session.document.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.mask,
        color: const Color(0xFF117AC2),
        bounds: Rect.fromLTWH(x, 10, 8, 8),
      ),
    );

    annotate(4);
    await session.requestClose();
    expect(session.feedback.message, '再按一次放弃标注');
    expect(calls, isNot(contains(MethodNames.closeScreenshot)));
    await tester.pump(GlassMetrics.errorFeedbackDuration);
    await session.requestClose();
    expect(calls, isNot(contains(MethodNames.closeScreenshot)));
    await session.requestClose();
    expect(calls, contains(MethodNames.closeScreenshot));

    calls.clear();
    await tester.runAsync(() => session.confirm());
    expect(calls, contains(MethodNames.copyScreenshot));
    expect(session.hasUnexportedAnnotations, isFalse);
    annotate(20);
    expect(session.hasUnexportedAnnotations, isTrue);
    await tester.pump(GlassMetrics.errorFeedbackDuration);
  });
}
