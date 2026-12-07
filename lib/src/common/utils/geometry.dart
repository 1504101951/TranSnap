import 'dart:math' as math;
import 'dart:ui';

Rect boundsForPoints(List<Offset> points) {
  var minX = points.first.dx;
  var minY = points.first.dy;
  var maxX = minX;
  var maxY = minY;
  for (final point in points) {
    minX = minX < point.dx ? minX : point.dx;
    minY = minY < point.dy ? minY : point.dy;
    maxX = maxX > point.dx ? maxX : point.dx;
    maxY = maxY > point.dy ? maxY : point.dy;
  }
  return Rect.fromLTRB(
    minX,
    minY,
    maxX == minX ? minX + 1 : maxX,
    maxY == minY ? minY + 1 : maxY,
  );
}

Rect mapRectToFitted(Rect src, Size image, Rect fitted) {
  return Rect.fromLTRB(
    fitted.left + src.left / image.width * fitted.width,
    fitted.top + src.top / image.height * fitted.height,
    fitted.left + src.right / image.width * fitted.width,
    fitted.top + src.bottom / image.height * fitted.height,
  );
}

Offset pinOriginAppKit({
  required Rect crop,
  required Rect display,
  required Size image,
}) {
  final scaleX = display.width / image.width;
  final scaleY = display.height / image.height;
  return Offset(
    display.left + crop.left * scaleX,
    display.top + (image.height - crop.bottom) * scaleY,
  );
}

Rect ratioRect({
  required Offset anchor,
  required Offset toward,
  required double ratio,
  required bool byHeight,
  required Size bounds,
  required double minSide,
}) {
  final maxBoundX = math.max(0.0, bounds.width);
  final maxBoundY = math.max(0.0, bounds.height);
  final clampedAnchor = Offset(
    anchor.dx.clamp(0.0, maxBoundX).toDouble(),
    anchor.dy.clamp(0.0, maxBoundY).toDouble(),
  );
  final right = toward.dx >= clampedAnchor.dx;
  final down = toward.dy >= clampedAnchor.dy;
  var width = byHeight
      ? (toward.dy - clampedAnchor.dy).abs() * ratio
      : (toward.dx - clampedAnchor.dx).abs();
  width = math.max(width, minSide * math.max(1, ratio));
  final maxWidth = math.max(
    0.0,
    math.min(
      right ? maxBoundX - clampedAnchor.dx : clampedAnchor.dx,
      (down ? maxBoundY - clampedAnchor.dy : clampedAnchor.dy) * ratio,
    ),
  );
  width = math.min(width, maxWidth);
  final height = width / ratio;
  return Rect.fromLTWH(
    right ? clampedAnchor.dx : clampedAnchor.dx - width,
    down ? clampedAnchor.dy : clampedAnchor.dy - height,
    width,
    height,
  );
}
