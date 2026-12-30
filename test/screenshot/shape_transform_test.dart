import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:transnap/src/common/constants/style/drawing_metrics.dart';
import 'package:transnap/src/common/preferences/drawing_preferences.dart';
import 'package:transnap/src/common/preferences/drawing_style.dart';
import 'package:transnap/src/screenshot/editor/annotation_hits.dart';
import 'package:transnap/src/screenshot/editor/edit_document.dart';
import 'package:transnap/src/screenshot/editor/editor_surface.dart';
import 'package:transnap/src/screenshot/screenshot_app.dart';
import 'package:transnap/src/screenshot/session/screenshot_session.dart';

import '../support/capture_pixels.dart';
import '../support/mock_channel.dart';

const _box = Rect.fromLTRB(40, 40, 160, 120);

MethodChannel _channel(DrawingPreferences drawing) {
  const channel = MethodChannel('test/shape-transform');
  mockChannel(channel, (call) async {
    if (call.method != MethodNames.getScreenshot) return null;
    return {
      'id': 'shapes',
      'width': 640,
      'height': 480,
      'rowBytes': 640 * 4,
      'pixels': Uint8List(640 * 480 * 4),
      PreferenceKeys.screenshotDrawing: drawing.toMap(),
    };
  });
  return channel;
}

Future<ScreenshotSession> _session(
  WidgetTester tester,
  ShapeVariant mode, {
  DrawingStyle? stepStyle,
}) async {
  final text = TextEditingController();
  addTearDown(text.dispose);
  final session = ScreenshotSession(
    channel: _channel(
      DrawingPreferences(shape: mode)
          .copyWith(tool: ScreenshotTool.step, style: stepStyle),
    ),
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
  await awaitCaptureSource(tester);
  session.toolbarActions()[ScreenshotActions.rect]!();
  return session;
}

void _drag(ScreenshotSession session, Offset from, Offset to) {
  session.startDrag(from);
  session.updateDrag(to);
  session.endDrag();
}

void main() {
  for (final shape in [ShapeVariant.rectangle, ShapeVariant.filledRectangle]) {
    testWidgets('${shape.name} 八个控制点分别改变对应边，拖描边保持尺寸', (tester) async {
      final session = await _session(tester, shape);
      _drag(session, _box.topLeft, _box.bottomRight);
      final selected = session.selectedShapeId;
      expect(selected, session.document.annotations.single.id);
      const delta = Offset(15, 20);
      for (final (from, expected) in [
        (_box.topLeft, const Rect.fromLTRB(55, 60, 160, 120)),
        (_box.topCenter, const Rect.fromLTRB(40, 60, 160, 120)),
        (_box.topRight, const Rect.fromLTRB(40, 60, 175, 120)),
        (_box.centerRight, const Rect.fromLTRB(40, 40, 175, 120)),
        (_box.bottomRight, const Rect.fromLTRB(40, 40, 175, 140)),
        (_box.bottomCenter, const Rect.fromLTRB(40, 40, 160, 140)),
        (_box.bottomLeft, const Rect.fromLTRB(55, 40, 160, 140)),
        (_box.centerLeft, const Rect.fromLTRB(55, 40, 160, 120)),
        (const Offset(70, 40), _box.shift(delta)),
      ]) {
        _drag(session, from, from + delta);
        expect(
          session.styleSelection!.bounds,
          expected,
          reason: '$shape $from',
        );
        session.document.undo();
        expect(session.styleSelection!.bounds, _box);
      }
      _drag(session, _box.bottomRight, _box.topLeft);
      expect(
        session.styleSelection!.bounds.size,
        const Size.square(CropMetrics.minSide),
      );
    });
  }

  testWidgets('Shift 拖角保持已有 3:2，拖边只改一个方向，松开 Shift 后恢复自由拉伸', (tester) async {
    final s = await _session(tester, ShapeVariant.rectangle);
    _drag(s, _box.topLeft, _box.bottomRight);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    _drag(s, _box.bottomRight, const Offset(220, 133));
    expect(s.styleSelection!.bounds, const Rect.fromLTRB(40, 40, 220, 160));
    _drag(s, s.styleSelection!.bounds.centerRight, const Offset(250, 150));
    expect(s.styleSelection!.bounds, const Rect.fromLTRB(40, 40, 250, 160));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    _drag(s, s.styleSelection!.bounds.bottomRight, const Offset(260, 210));
    expect(s.styleSelection!.bounds, const Rect.fromLTRB(40, 40, 260, 210));
  });

  for (final shape in [ShapeVariant.circle, ShapeVariant.filledCircle]) {
    testWidgets('${shape.name} 新建取短边，拉伸后按椭圆命中并导出，外接框角为空白', (tester) async {
      final s = await _session(tester, shape);
      _drag(s, _box.topLeft, _box.bottomRight);
      final circle = s.styleSelection!;
      expect(circle.bounds, const Rect.fromLTWH(40, 40, 80, 80));
      _drag(s, circle.bounds.centerRight, const Offset(240, 80));
      final ellipse = s.styleSelection!;
      expect(ellipse.bounds, const Rect.fromLTRB(40, 40, 240, 120));
      final items = s.document.annotations;
      for (final point in [
        const Offset(41, 80),
        const Offset(140, 41),
        const Offset(239, 80),
      ]) {
        expect(
          AnnotationHits.shape(items, point, 1)?.annotation.id,
          ellipse.id,
        );
      }
      expect(
        AnnotationHits.shape(items, const Offset(140, 80), 1) != null,
        shape.filled,
      );
      expect(AnnotationHits.shape(items, const Offset(47, 48), 1), isNull);
      final alpha = await tester.runAsync(() async {
        final image = await decodePng(await s.document.renderPng());
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int at(int x, int y) => data.getUint8((y * image.width + x) * 4 + 3);
        final values = [at(140, 40), at(47, 48), at(140, 80)];
        image.dispose();
        return values;
      });
      expect(alpha, [greaterThan(0), 0, shape.filled ? 255 : 0]);
    });
  }

  testWidgets('反向箭头拖任一端只改该端，拖箭身同步平移两端和边界', (tester) async {
    final s = await _session(tester, ShapeVariant.arrow);
    _drag(s, const Offset(220, 60), const Offset(60, 60));
    final id = s.selectedShapeId;
    for (final (from, to, start, end) in [
      (
        const Offset(223, 62),
        const Offset(203, 82),
        const Offset(200, 80),
        const Offset(60, 60),
      ),
      (
        const Offset(60, 60),
        const Offset(100, 80),
        const Offset(200, 80),
        const Offset(100, 80),
      ),
      (
        const Offset(150, 80),
        const Offset(170, 100),
        const Offset(220, 100),
        const Offset(120, 100),
      ),
    ]) {
      _drag(s, from, to);
      final arrow = s.document.annotations.single;
      expect(
        (arrow.id, arrow.start, arrow.end, arrow.bounds),
        (id, start, end, Rect.fromPoints(start, end)),
      );
    }
  });

  testWidgets('箭头两端拖出图片停在边界，拖到固定端保持最短长度', (tester) async {
    final s = await _session(tester, ShapeVariant.arrow);
    const anchor = Offset(2, 30);
    _drag(s, anchor, const Offset(60, 30));
    _drag(s, const Offset(60, 30), anchor);
    expect(
      s.styleSelection!.end,
      anchor + const Offset(CropMetrics.minSide, 0),
    );
    _drag(s, s.styleSelection!.end!, const Offset(-20, 31));
    final edge = s.styleSelection!.end!;
    expect(edge.dx, 0);
    expect((edge - anchor).distance, closeTo(CropMetrics.minSide, 1e-9));
    _drag(s, edge, const Offset(800, 600));
    expect(s.styleSelection!.end, const Offset(640, 480));
    _drag(s, anchor, const Offset(-50, -60));
    expect(s.styleSelection!.start, Offset.zero);
  });

  testWidgets('自动选中改色用于当前和下一图形，再点同一描边改色只影响该对象', (tester) async {
    final s = await _session(tester, ShapeVariant.rectangle);
    _drag(s, _box.topLeft, _box.bottomRight);
    const automatic = (color: DrawingMetrics.highlighterColor, gradient: null);
    const manual = (color: DrawingMetrics.defaultFill, gradient: null);
    s.finishStyleEdit(s.beginStyleEdit(), automatic);
    expect(s.styleSelection!.style.fill, automatic);
    s.shapeTap(const Offset(70, 40));
    s.finishStyleEdit(s.beginStyleEdit(), manual);
    expect(s.styleSelection!.style.fill, manual);
    _drag(s, _box.center, _box.center + const Offset(20, 20));
    expect(s.document.annotations, hasLength(2));
    expect(s.styleSelection!.bounds.topLeft, _box.center);
    expect(s.styleSelection!.style.fill, automatic);
  });

  testWidgets('撤销重做后原自动选中图形改色保留工具默认值', (tester) async {
    final s = await _session(tester, ShapeVariant.rectangle);
    final initial = s.drawing.styleFor(ScreenshotTool.rect).fill;
    _drag(s, _box.topLeft, _box.bottomRight);
    s.document.undo();
    s.document.redo();
    s.finishStyleEdit(s.beginStyleEdit(), (
      color: DrawingMetrics.defaultFill,
      gradient: null,
    ));
    expect(s.styleSelection!.color, DrawingMetrics.defaultFill);
    expect(s.drawing.styleFor(ScreenshotTool.rect).fill, initial);
  });

  testWidgets('编号再次点击只选中，从圆边拖动仅平移，双倍像素比与非默认线宽保持固定逻辑直径', (tester) async {
    final s = await _session(
      tester,
      ShapeVariant.step,
      stepStyle: const DrawingStyle(strokeWidth: 6),
    );
    s.pixelRatio = 2;
    s.shapeTap(_box.center);
    final step = s.styleSelection!;
    expect(step.bounds.width, 2 * DrawingMetrics.stepDiameter);
    expect(step.strokeWidth, 6);
    s.shapeTap(step.bounds.center);
    final edge = step.bounds.centerLeft;
    _drag(s, edge, edge + const Offset(70, 30));
    final moved = s.document.annotations.single;
    expect(moved.bounds, step.bounds.shift(const Offset(70, 30)));
    expect(moved.id, step.id);
    expect(stepNumbers(s.document.annotations)[step.id], 1);
  });

  testWidgets('遮挡区域在图形工具下可起笔，原遮挡保留', (tester) async {
    final s = await _session(tester, ShapeVariant.rectangle);
    s.document.addAnnotation(
      EditAnnotation(id: '', kind: AnnotationKind.mask, bounds: _box),
    );
    _drag(s, _box.center, _box.bottomRight);
    expect(s.document.annotations.map((a) => a.kind), [
      AnnotationKind.mask,
      AnnotationKind.rectangle,
    ]);
    expect(
      s.styleSelection!.bounds,
      Rect.fromPoints(_box.center, _box.bottomRight),
    );
  });

  for (final mode in ShapeMode.values) {
    testWidgets('${mode.name} 笔迹上用图形工具新建，用光标选中后只能改属性或删除', (tester) async {
      final s = await _session(tester, ShapeVariant.rectangle);
      const points = [Offset(60, 80), Offset(140, 80)];
      s.document.addAnnotation(
        EditAnnotation(
          id: 'brush',
          kind: AnnotationKind.stroke,
          shapeMode: mode,
          points: points,
          bounds: Rect.fromPoints(points.first, points.last),
        ),
      );
      final original = s.document.annotations.single;
      _drag(s, const Offset(90, 80), const Offset(190, 160));
      expect(s.document.annotations, hasLength(2));
      expect(s.styleSelection!.kind, AnnotationKind.rectangle);
      s.document.undo();
      s.toolbarActions()[ScreenshotActions.rect]!();
      expect(s.tool, ScreenshotTool.cursor);
      _drag(s, const Offset(90, 80), const Offset(190, 160));
      expect(s.styleSelection, same(original));
      expect(s.document.annotations.single.points, points);
      final edit = s.beginStyleEdit();
      s.finishStyleEdit(edit, 10.0);
      expect(s.styleSelection!.strokeWidth, 10);
      s.deleteSelection();
      expect(s.document.annotations, isEmpty);
      s.document.undo();
      expect(s.document.annotations.single.strokeWidth, 10);
      s.document.undo();
      expect(s.document.annotations.single, same(original));
      s.document.undo();
      expect(s.document.annotations, isEmpty);
    });
  }

  testWidgets('连续预览不写文档，松开一步撤销与重做，取消或拖回起点保留重做', (tester) async {
    final s = await _session(tester, ShapeVariant.rectangle);
    _drag(s, _box.topLeft, _box.bottomRight);
    s.startDrag(_box.bottomRight);
    for (final delta in [const Offset(10, 10), const Offset(30, 15)]) {
      s.updateDrag(_box.bottomRight + delta);
      expect(s.previewAnnotation!.bounds.bottomRight, _box.bottomRight + delta);
      expect(s.document.annotations.single.bounds, _box);
    }
    final finalBox = s.previewAnnotation!.bounds;
    s.endDrag();
    s.document.undo();
    expect(s.document.annotations.single.bounds, _box);
    s.startDrag(_box.topCenter);
    s.updateDrag(_box.topCenter + const Offset(20, 0));
    s.cancelDrag();
    s.startDrag(_box.topCenter);
    s.updateDrag(_box.topCenter + const Offset(10, 0));
    s.updateDrag(_box.topCenter);
    s.endDrag();
    expect(s.document.canRedo, isTrue);
    s.document.redo();
    expect(s.document.annotations.single.bounds, finalBox);
    s.document.undo();
    s.document.undo();
    expect(s.document.annotations, isEmpty);
  });

  testWidgets('画布单击空白取消选中，图形与光标工具都能重新点选图形', (tester) async {
    tester.view.physicalSize = const Size(640, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ScreenshotApp(channel: _channel(DrawingPreferences())),
    );
    await awaitCaptureSource(tester);
    await showFullToolbar(tester);
    final tool = find.byKey(const Key(ScreenshotActions.rect));
    await tester.tap(tool);
    await tester.pumpAndSettle();
    EditorSurface surface() =>
        tester.widget<EditorSurface>(find.byType(EditorSurface));
    Future<void> tapAt(Offset point) async {
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
    }

    await tester.dragFrom(_box.topLeft, _box.size.bottomRight(Offset.zero));
    await tester.pumpAndSettle();
    final first = surface().selectedShape!;
    await tapAt(const Offset(300, 200));
    expect(surface().selectedShape, isNull);
    await tapAt(_box.topCenter);
    expect(surface().selectedShape!.id, first.id);
    await tester.dragFrom(const Offset(300, 180), const Offset(80, 70));
    await tester.pumpAndSettle();
    expect(surface().document.annotations, hasLength(2));
    expect(surface().selectedShape!.id, isNot(first.id));
    await tester.tap(tool);
    await tester.pumpAndSettle();
    expect(surface().tool, ScreenshotTool.cursor);
    await tapAt(_box.topCenter);
    expect(surface().selectedShape!.id, first.id);
    await tester.dragFrom(_box.center, const Offset(25, 30));
    await tester.pumpAndSettle();
    expect(
      surface().selectedShape!.bounds,
      first.bounds.shift(const Offset(25, 30)),
    );
  });
}
