import 'dart:math' as math;
import 'dart:ui';

import '../../common/constants/style/drawing_metrics.dart';
import '../../common/utils/geometry.dart';

abstract final class CropRules {
  static Rect imageArea(Size image) =>
      Rect.fromLTWH(0, 0, image.width, image.height);

  static Rect selection(
    Offset start,
    Offset end, {
    required double? ratio,
    required Size image,
  }) => ratio == null
      ? Rect.fromPoints(start, end)
      : ratioRect(
          anchor: start,
          toward: end,
          ratio: ratio,
          byHeight: false,
          bounds: image,
          minSide: 0,
        );

  static Rect? committedSelection(
    Offset start,
    Offset end, {
    required double? ratio,
    required Size image,
    required double pixelRatio,
  }) {
    final rect = selection(start, end, ratio: ratio, image: image);
    final minSide = 8 * pixelRatio;
    return rect.width >= minSide && rect.height >= minSide ? rect : null;
  }

  static Rect withRatio(Rect crop, double ratio, Size image) => ratioRect(
    anchor: crop.topLeft,
    toward: crop.bottomRight,
    ratio: ratio,
    byHeight: false,
    bounds: image,
    minSide: CropMetrics.minSide,
  );

  static Rect nudge(
    Rect crop,
    Offset direction, {
    required bool large,
    required bool resize,
    required double? ratio,
    required Size image,
  }) {
    final step =
        direction *
        (large ? CropMetrics.nudgeLargeStep : CropMetrics.nudgeStep);
    if (!resize) {
      final maxX = math.max(0.0, image.width - crop.width);
      final maxY = math.max(0.0, image.height - crop.height);
      return Rect.fromLTWH(
        (crop.left + step.dx).clamp(0.0, maxX).toDouble(),
        (crop.top + step.dy).clamp(0.0, maxY).toDouble(),
        crop.width,
        crop.height,
      );
    }
    if (ratio == null) {
      final minRight = math.min(crop.left + CropMetrics.minSide, image.width);
      final minBottom = math.min(crop.top + CropMetrics.minSide, image.height);
      return Rect.fromLTRB(
        crop.left,
        crop.top,
        (crop.right + step.dx).clamp(minRight, image.width).toDouble(),
        (crop.bottom + step.dy).clamp(minBottom, image.height).toDouble(),
      );
    }
    return ratioRect(
      anchor: crop.topLeft,
      toward: crop.bottomRight + step,
      ratio: ratio,
      byHeight: step.dy != 0,
      bounds: image,
      minSide: CropMetrics.minSide,
    );
  }

  static bool tapSelects(Rect crop, Offset point, double pixelRatio) =>
      crop.inflate(4 * pixelRatio).contains(point);
}
