import 'dart:ui';

import '../../common/constants/screenshot/screenshot_enums.dart';
import '../../common/constants/style/drawing_metrics.dart';
import '../../common/constants/style/glass_metrics.dart';
import 'box_transform.dart';
import 'edit_document.dart';

typedef StickerHit = ({EditAnnotation annotation, BoxHandle handle});

abstract final class AnnotationHits {
  static EditAnnotation? shape(
    List<EditAnnotation> annotations,
    Offset point,
    double pixelRatio,
  ) {
    final tolerance = 6 * pixelRatio;
    for (final a in annotations.reversed) {
      if (a.kind == AnnotationKind.text) continue;
      if (!a.bounds.inflate(tolerance + a.strokeWidth / 2).contains(point)) {
        continue;
      }
      if (a.kind == AnnotationKind.mask) return a;
      if (a.kind == AnnotationKind.step) {
        if ((point - a.bounds.center).distance <=
            a.bounds.width / 2 + tolerance) {
          return a;
        }
        continue;
      }
      if (a.kind == AnnotationKind.rectangle) {
        if (_hitsRectangle(a, point, tolerance)) return a;
        continue;
      }
      if (_hitsPolyline(a, point, tolerance)) return a;
    }
    return null;
  }

  static bool _hitsRectangle(EditAnnotation a, Offset point, double tolerance) {
    if (!a.shape.circular) {
      return a.shape.filled ||
          !a.bounds.deflate(tolerance + a.strokeWidth / 2).contains(point);
    }
    final distance = (point - a.bounds.center).distance;
    final radius = a.bounds.width / 2;
    return a.shape.filled
        ? distance <= radius
        : (distance - radius).abs() <= tolerance + a.strokeWidth / 2;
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
