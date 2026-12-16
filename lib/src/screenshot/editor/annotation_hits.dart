import 'dart:ui';

import '../../common/constants/screenshot/screenshot_enums.dart';
import '../../common/constants/style/drawing_metrics.dart';
import '../../common/constants/style/glass_metrics.dart';
import 'box_transform.dart';
import 'edit_document.dart';

typedef StickerHit = ({EditAnnotation annotation, BoxHandle handle});

typedef ShapeHit = ({EditAnnotation annotation, DragHandle? handle});

abstract final class AnnotationHits {
  static ShapeHit? shape(
    List<EditAnnotation> annotations,
    Offset point,
    double pixelRatio, {
    EditAnnotation? selected,
    bool cursorTool = false,
  }) {
    final pad = GlassMetrics.cropHandleHitRadius * pixelRatio;
    final DragHandle? control = switch (selected?.kind) {
      AnnotationKind.rectangle => hitControlPoint(
        boxHandlePoints(selected!.bounds),
        point,
        pad,
      ),
      AnnotationKind.arrow => hitControlPoint(
        {
          ArrowEndpoint.start: selected!.start!,
          ArrowEndpoint.end: selected.end!,
        },
        point,
        pad,
      ),
      _ => null,
    };
    if (control != null) return (annotation: selected!, handle: control);
    final tolerance = 6 * pixelRatio;
    for (final a in annotations.reversed) {
      if (a.kind == AnnotationKind.sticker || a.kind == AnnotationKind.text) {
        continue;
      }
      if (!cursorTool &&
          (a.kind == AnnotationKind.stroke || a.kind == AnnotationKind.mask)) {
        continue;
      }
      final margin = tolerance + a.strokeWidth / 2;
      if (a.kind == AnnotationKind.arrow &&
          (a.end! - a.start!).distance >= 1 &&
          a.arrowHead.tip.contains(point)) {
        return (annotation: a, handle: BoxHandle.move);
      }
      if (!a.bounds.inflate(margin).contains(point)) continue;
      final hit = switch (a.kind) {
        AnnotationKind.mask => true,
        AnnotationKind.step =>
          (point - a.bounds.center).distance <= a.bounds.width / 2 + tolerance,
        AnnotationKind.rectangle => _hitsRectangle(
          a,
          point,
          margin,
          cursorTool && selected?.id == a.id,
        ),
        AnnotationKind.arrow ||
        AnnotationKind.stroke => _hitsPolyline(a, point, tolerance),
        _ => false,
      };
      if (hit) {
        final fixed =
            a.kind == AnnotationKind.stroke || a.kind == AnnotationKind.mask;
        return (annotation: a, handle: fixed ? null : BoxHandle.move);
      }
    }
    return null;
  }

  static bool _hitsRectangle(
    EditAnnotation a,
    Offset point,
    double margin,
    bool selected,
  ) {
    final interior = a.shape.filled || selected;
    if (!a.shape.circular) {
      if (a.shape.filled) return a.bounds.contains(point);
      return interior || !a.bounds.deflate(margin).contains(point);
    }
    bool inOval(Rect rect) {
      if (rect.isEmpty) return false;
      final offset = point - rect.center;
      final x = 2 * offset.dx / rect.width;
      final y = 2 * offset.dy / rect.height;
      return x * x + y * y <= 1;
    }

    if (a.shape.filled) return inOval(a.bounds);
    return inOval(a.bounds.inflate(margin)) &&
        (interior || !inOval(a.bounds.deflate(margin)));
  }

  static bool _hitsPolyline(EditAnnotation a, Offset point, double tolerance) {
    final points = a.kind == AnnotationKind.stroke
        ? a.points
        : [a.start!, a.end!];
    for (var i = 1; i < points.length; i++) {
      final delta = points[i] - points[i - 1];
      final rel = point - points[i - 1];
      final t = delta.distanceSquared == 0
          ? 0.0
          : ((rel.dx * delta.dx + rel.dy * delta.dy) / delta.distanceSquared)
                .clamp(0.0, 1.0);
      if ((point - (points[i - 1] + delta * t)).distance <=
          tolerance + a.strokeWidth / 2) {
        return true;
      }
    }
    return false;
  }

  static EditAnnotation? text(List<EditAnnotation> annotations, Offset point) {
    for (final annotation in annotations.reversed) {
      if (annotation.kind == AnnotationKind.text &&
          annotation.bounds.inflate(4).contains(point)) {
        return annotation;
      }
    }
    return null;
  }

  static BoxHandle? handle(Rect bounds, Offset point, double pixelRatio) =>
      hitBoxHandle(
        BoxFrame(bounds),
        point,
        pad: GlassMetrics.cropHandleHitRadius * pixelRatio,
        edgePad: GlassMetrics.cropEdgeHitRadius * pixelRatio,
      );

  static StickerHit? sticker(
    List<EditAnnotation> annotations,
    EditAnnotation? selected,
    Offset point,
    double pixelRatio,
  ) {
    if (selected != null && selected.kind == AnnotationKind.sticker) {
      final handle = hitBoxHandle(
        BoxFrame(selected.bounds, selected.rotation),
        point,
        pad: GlassMetrics.cropHandleHitRadius * pixelRatio,
        edgePad: GlassMetrics.cropEdgeHitRadius * pixelRatio,
        rotateDistance: StickerMetrics.rotateDistance * pixelRatio,
      );
      if (handle != null) return (annotation: selected, handle: handle);
    }
    for (final annotation in annotations.reversed) {
      if (annotation.kind != AnnotationKind.sticker) continue;
      final hit = hitBoxHandle(
        BoxFrame(annotation.bounds, annotation.rotation),
        point,
        pad: 0,
      );
      if (hit != null) return (annotation: annotation, handle: BoxHandle.move);
    }
    return null;
  }
}
