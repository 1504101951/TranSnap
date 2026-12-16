import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import '../../common/constants/screenshot/screenshot_enums.dart';
import '../../common/constants/style/drawing_metrics.dart';
import '../../common/preferences/drawing_preferences.dart';
import '../../common/preferences/drawing_style.dart';
import '../../common/utils/geometry.dart';
import '../editor/edit_document.dart';

abstract final class DraftAnnotations {
  static Rect circleBounds(Rect bounds) => Rect.fromLTWH(
    bounds.left,
    bounds.top,
    math.min(bounds.width, bounds.height),
    math.min(bounds.width, bounds.height),
  );

  static EditAnnotation? draft(
    ScreenshotTool tool,
    Offset start,
    Offset end, {
    required DrawingPreferences drawing,
    required DrawingStyle style,
    required DrawingStyle textStyle,
    required double imageFont,
    required double pixelRatio,
    required List<Offset> strokePoints,
    required Rect strokeBounds,
  }) {
    final bounds = Rect.fromPoints(start, end);
    final scaled = style.copyWith(strokeWidth: style.strokeWidth * pixelRatio);
    return switch (tool) {
      ScreenshotTool.cursor ||
      ScreenshotTool.crop ||
      ScreenshotTool.eyedropper ||
      ScreenshotTool.ruler => null,
      ScreenshotTool.text => EditAnnotation(
        id: 'preview',
        kind: AnnotationKind.text,
        bounds: bounds,
        style: textStyle,
        fontSize: imageFont,
      ),
      ScreenshotTool.brush => EditAnnotation(
        id: 'preview',
        kind: AnnotationKind.stroke,
        shapeMode: drawing.brushMode,
        style: scaled,
        bounds: strokePoints.isEmpty ? bounds : strokeBounds,
        points: strokePoints.isEmpty
            ? [start, end]
            : UnmodifiableListView(strokePoints),
      ),
      ScreenshotTool.rect => EditAnnotation(
        id: 'preview',
        kind: AnnotationKind.rectangle,
        shape: drawing.shape,
        style: scaled,
        bounds: drawing.shape.circular ? circleBounds(bounds) : bounds,
      ),
      ScreenshotTool.step => EditAnnotation(
        id: 'preview',
        kind: AnnotationKind.step,
        style: style,
        bounds: Rect.fromCircle(
          center: end,
          radius: DrawingMetrics.stepDiameter * pixelRatio / 2,
        ),
      ),
      ScreenshotTool.arrow => EditAnnotation(
        id: 'preview',
        kind: AnnotationKind.arrow,
        style: scaled,
        bounds: bounds,
        start: start,
        end: end,
      ),
    };
  }

  static EditAnnotation committed(EditAnnotation preview) => EditAnnotation(
    id: '',
    kind: preview.kind,
    shapeMode: preview.shapeMode,
    shape: preview.shape,
    style: preview.style,
    bounds: preview.bounds,
    start: preview.start,
    end: preview.end,
    text: preview.text,
    color: preview.color,
    strokeWidth: preview.strokeWidth,
    fontSize: preview.fontSize,
  );

  static bool isEmpty(EditAnnotation preview) =>
      preview.kind == AnnotationKind.arrow
      ? (preview.end! - preview.start!).distance < 1
      : (preview.bounds.width < 1 || preview.bounds.height < 1);

  static EditAnnotation stroke(
    List<Offset> points, {
    required ShapeMode mode,
    required DrawingStyle style,
    required double pixelRatio,
  }) => EditAnnotation(
    id: '',
    kind: AnnotationKind.stroke,
    shapeMode: mode,
    style: style.copyWith(strokeWidth: style.strokeWidth * pixelRatio),
    bounds: boundsForPoints(points),
    points: List<Offset>.from(points),
  );
}
