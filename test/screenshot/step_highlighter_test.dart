import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/style/drawing_metrics.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:transnap/src/common/preferences/drawing_preferences.dart';
import 'package:transnap/src/common/preferences/drawing_style.dart';
import 'package:transnap/src/screenshot/editor/edit_document.dart';
import 'package:transnap/src/screenshot/screenshot_app.dart';

import '../support/capture_pixels.dart';
import '../support/mock_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('编号按标注顺序推导：撤销、重做与删除中间标记后其余编号随顺序更新', () async {
    final doc = EditDocument()
      ..loadCapture(await decodePng(await _png(64, 64)));
    String step(double x) => doc.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.step,
        bounds: Rect.fromCircle(center: Offset(x, 32), radius: 14),
      ),
    );
    final first = step(16);
    doc.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.rectangle,
        bounds: const Rect.fromLTWH(0, 0, 8, 8),
      ),
    );
    final second = step(32);
    final third = step(48);
    expect(stepNumbers(doc.annotations), {first: 1, second: 2, third: 3});
    doc.undo();
    expect(stepNumbers(doc.annotations), {first: 1, second: 2});
    doc.redo();
    expect(stepNumbers(doc.annotations), {first: 1, second: 2, third: 3});
    doc.removeAnnotation(second);
    expect(stepNumbers(doc.annotations), {first: 1, third: 2});
    doc.undo();
    expect(stepNumbers(doc.annotations), {first: 1, second: 2, third: 3});
  });

  test('编号为空心圆，数字与圆环同色，三位数缩小后宽度不超过直径 70%', () async {
    final doc = EditDocument()
      ..loadCapture(await decodePng(await _png(96, 64)));
    final blue = Rect.fromCircle(center: const Offset(20, 32), radius: 14);
    final yellow = Rect.fromCircle(center: const Offset(76, 32), radius: 14);
    doc.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.step,
        bounds: blue,
        color: const Color(0xFF0000FF),
      ),
    );
    doc.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.step,
        bounds: yellow,
        color: const Color(0xFFFFCC00),
      ),
    );
    var pixels = await _rgba(await doc.renderPng(), 96);
    for (final (mark, color) in [
      (blue, [0, 0, 255]),
      (yellow, [255, 204, 0]),
    ]) {
      final left = mark.left.toInt();
      expect(pixels(left + 1, 32), color);
      expect(pixels(left + 4, 32), [255, 255, 255]);
      expect(
        _inside(mark, pixels).any((p) => listEquals(p.rgb, color)),
        isTrue,
      );
    }

    for (var i = 2; i < 99; i++) {
      doc.addAnnotation(
        EditAnnotation(
          id: '',
          kind: AnnotationKind.step,
          bounds: blue,
          color: const Color(0xFF0000FF),
        ),
      );
    }
    doc.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.step,
        bounds: yellow,
        color: const Color(0xFF0000FF),
      ),
    );
    expect(stepNumbers(doc.annotations).values.last, 100);
    pixels = await _rgba(await doc.renderPng(), 96);
    final digits = [
      for (final (:x, :rgb) in _inside(yellow, pixels))
        if (!_light(rgb)) x,
    ];
    expect(digits, isNotEmpty);
    final width =
        digits.reduce((a, b) => a > b ? a : b) -
        digits.reduce((a, b) => a < b ? a : b) +
        1;
    expect(width, lessThanOrEqualTo(21));
  });

  test('箭头在落点处收成尖，线身不超出三角，长度不足三角时只画三角', () async {
    final doc = EditDocument()
      ..loadCapture(await decodePng(await _png(120, 80)));
    void arrow(Offset start, Offset end) => doc.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.arrow,
        bounds: Rect.fromPoints(start, end),
        strokeWidth: 10,
        start: start,
        end: end,
      ),
    );
    arrow(const Offset(110, 24), const Offset(30, 24));
    arrow(const Offset(40, 60), const Offset(30, 60));
    final pixels = await _rgba(await doc.renderPng(), 120);
    int thickness(int x, int from, int to) => [
      for (var y = from; y < to; y++)
        if (!_light(pixels(x, y))) y,
    ].length;
    expect(thickness(28, 0, 48), 0);
    expect(thickness(32, 0, 48), lessThanOrEqualTo(4));
    expect(thickness(90, 0, 48), 10);
    expect(thickness(28, 48, 80), 0);
    expect(thickness(32, 48, 80), lessThanOrEqualTo(4));
  });

  test('荧光笔以 40% 不透明度叠加：同一笔重叠不加深，不同笔叠加加深，黑字仍为深色', () async {
    final doc = EditDocument()
      ..loadCapture(await decodePng(await _png(40, 40, blackFrom: 20)));
    EditAnnotation highlight(List<Offset> points) => EditAnnotation(
      id: '',
      kind: AnnotationKind.stroke,
      shapeMode: ShapeMode.highlighter,
      color: const Color(0xFFFFCC00),
      strokeWidth: 10,
      bounds: Rect.fromPoints(points.first, points[1]),
      points: points,
    );
    doc.addAnnotation(
      highlight(const [Offset(2, 10), Offset(38, 10), Offset(2, 11)]),
    );
    doc.addAnnotation(highlight(const [Offset(2, 28), Offset(18, 28)]));
    doc.addAnnotation(highlight(const [Offset(10, 20), Offset(10, 38)]));
    final pixels = await _rgba(await doc.renderPng(), 40);
    _expectNear(pixels(10, 10), [255, 235, 153]);
    _expectNear(pixels(30, 10), [102, 82, 0]);
    _expectNear(pixels(2, 28), [255, 235, 153]);
    _expectNear(pixels(10, 28), [255, 223, 92]);
    _expectNear(pixels(10, 2), [255, 255, 255]);
  });

  test('荧光笔与编号使用独立默认样式，修改后随偏好往返且不影响普通画笔', () {
    final defaults = DrawingPreferences();
    final highlighter = defaults.styleFor(
      ScreenshotTool.brush,
      brushMode: ShapeMode.highlighter,
    );
    expect(highlighter.color, DrawingMetrics.highlighterColor);
    expect(highlighter.strokeWidth, DrawingMetrics.highlighterWidth);
    expect(
      defaults.styleFor(ScreenshotTool.step).color,
      const Color(0xFFFF3B30),
    );
    expect(supportsDrawingColor(ScreenshotTool.step, ShapeMode.solid), isTrue);
    expect(supportsStrokeWidth(ScreenshotTool.step), isFalse);
    expect(
      supportsDrawingColor(ScreenshotTool.brush, ShapeMode.highlighter),
      isTrue,
    );

    final edited = defaults
        .copyWith(
          tool: ScreenshotTool.brush,
          brushMode: ShapeMode.highlighter,
          style: const DrawingStyle(color: Color(0xFF34C759), strokeWidth: 12),
        )
        .copyWith(
          tool: ScreenshotTool.step,
          style: const DrawingStyle(color: Color(0xFF007AFF)),
        );
    final restored = DrawingPreferences.fromMap(edited.toMap());
    expect(restored.brushMode, ShapeMode.highlighter);
    final restoredHighlighter = restored.styleFor(ScreenshotTool.brush);
    expect(restoredHighlighter.color, const Color(0xFF34C759));
    expect(restoredHighlighter.strokeWidth, 12);
    final solid = restored.styleFor(
      ScreenshotTool.brush,
      brushMode: ShapeMode.solid,
    );
    expect(solid.color, const Color(0xFFFF3B30));
    expect(solid.strokeWidth, 3);
    expect(
      restored.styleFor(ScreenshotTool.step).color,
      const Color(0xFF007AFF),
    );
  });

  testWidgets('编号工具连续单击放置标记不触发双击复制，拖动在松开处放置，撤销移除最后一个', (tester) async {
    final channel = await _pumpEditor(tester, 'test/step-tool');
    await showFullToolbar(tester);
    await tester.tap(find.byKey(const Key(ScreenshotActions.rect)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('${ScreenshotActions.shapePrefix}step')),
    );
    await tester.pumpAndSettle();
    for (final x in [100.0, 160.0, 220.0]) {
      await tester.tapAt(Offset(x, 100));
      await tester.pump();
    }
    await tester.dragFrom(const Offset(300, 200), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('screenshot-canvas')), findsOneWidget);
    expect(channel.copies, isEmpty);

    var pixels = await _copyPixels(tester, channel);
    for (final x in [87, 147, 207]) {
      expect(pixels(x, 100), [255, 59, 48], reason: '标记 x=$x');
    }
    expect(pixels(327, 200), [255, 59, 48]);
    expect(pixels(287, 200), [255, 255, 255]);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    pixels = await _copyPixels(tester, channel);
    expect(pixels(327, 200), [255, 255, 255]);
    expect(pixels(207, 100), [255, 59, 48]);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('画笔第二行选择荧光笔后按默认黄色 16pt 半透明绘制', (tester) async {
    final channel = await _pumpEditor(tester, 'test/highlighter');
    await showFullToolbar(tester);
    await tester.tap(find.byKey(const Key(ScreenshotActions.brush)));
    await tester.pumpAndSettle();
    final mode = find.byKey(
      const Key('${ScreenshotActions.brushPrefix}highlighter'),
    );
    await tester.ensureVisible(mode);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key(ScreenshotActions.palette)), findsOneWidget);
    expect(find.byKey(const Key(ScreenshotActions.width)), findsOneWidget);
    await tester.dragFrom(const Offset(80, 120), const Offset(300, 0));
    await tester.pumpAndSettle();

    final pixels = await _copyPixels(tester, channel);
    _expectNear(pixels(200, 120), [255, 235, 153]);
    _expectNear(pixels(200, 126), [255, 235, 153]);
    expect(pixels(200, 131), [255, 255, 255]);
    await tester.pump(const Duration(seconds: 2));
  });
}

typedef _Editor = ({MethodChannel channel, List<Uint8List> copies});

Future<_Editor> _pumpEditor(WidgetTester tester, String name) async {
  tester.view.physicalSize = const Size(640, 480);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final png = await tester.runAsync(() => _png(640, 480));
  final capture = await tester.runAsync(() => capturePixels(png!));
  final channel = MethodChannel(name);
  final copies = <Uint8List>[];
  mockChannel(channel, (call) async {
    if (call.method == MethodNames.getScreenshot) {
      return {
        'id': 'annotate',
        ...capture!,
        'width': 640,
        'height': 480,
        'capturedAt': 0,
      };
    }
    if (call.method == MethodNames.copyScreenshot) {
      copies.add((call.arguments as Map)['bytes'] as Uint8List);
    }
    return null;
  });
  await tester.pumpWidget(ScreenshotApp(channel: channel));
  await awaitCaptureSource(tester);
  await tester.pumpAndSettle();
  return (channel: channel, copies: copies);
}

Future<List<int> Function(int x, int y)> _copyPixels(
  WidgetTester tester,
  _Editor editor,
) async {
  final copy = find.byKey(const Key(ScreenshotActions.confirm));
  await tester.ensureVisible(copy);
  final pixels = await tester.runAsync(() async {
    await tester.tap(copy);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return _rgba(editor.copies.last, 640);
  });
  await tester.pumpAndSettle();
  return pixels!;
}

Future<Uint8List> _png(int width, int height, {int? blackFrom}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  if (blackFrom != null) {
    canvas.drawRect(
      Rect.fromLTWH(
        blackFrom.toDouble(),
        0,
        width.toDouble(),
        height.toDouble(),
      ),
      Paint()..color = const Color(0xFF000000),
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

Future<List<int> Function(int x, int y)> _rgba(
  Uint8List bytes,
  int width,
) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  frame.image.dispose();
  codec.dispose();
  final raw = data!.buffer.asUint8List();
  return (x, y) => raw.sublist((y * width + x) * 4, (y * width + x) * 4 + 3);
}

Iterable<({int x, List<int> rgb})> _inside(
  Rect circle,
  List<int> Function(int x, int y) pixels,
) sync* {
  for (var x = circle.left.toInt(); x < circle.right; x++) {
    for (var y = circle.top.toInt(); y < circle.bottom; y++) {
      if ((Offset(x + 0.5, y + 0.5) - circle.center).distance <
          circle.width / 2 - 3) {
        yield (x: x, rgb: pixels(x, y));
      }
    }
  }
}

bool _light(List<int> rgb) => rgb.every((value) => value > 200);

void _expectNear(List<int> actual, List<int> expected) {
  for (var i = 0; i < 3; i++) {
    expect(
      (actual[i] - expected[i]).abs(),
      lessThanOrEqualTo(2),
      reason: '实际 $actual，期望 $expected',
    );
  }
}
