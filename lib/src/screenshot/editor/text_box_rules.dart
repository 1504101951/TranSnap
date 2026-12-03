import 'dart:math' as math;
import 'dart:ui';

import '../../common/constants/screenshot/screenshot_enums.dart';
import 'edit_document.dart';

abstract final class TextBoxRules {
  static Rect newBox(
    Offset point, {
    double? width,
    required Size image,
    required double pixelRatio,
    required double imageFont,
  }) {
    final minWidth = ScreenshotDefaults.textBoxMinWidth * pixelRatio;
    final wanted = width ?? ScreenshotDefaults.textBoxWidth * pixelRatio;
    final left = point.dx
        .clamp(0, math.max(0, image.width - minWidth))
        .toDouble();
    final boxWidth = wanted
        .clamp(minWidth, math.max(minWidth, image.width - left))
        .toDouble();
    final height = textBoxHeight(
      text: '',
      fontSize: imageFont,
      width: boxWidth,
    );
    final top = point.dy
        .clamp(0, math.max(0, image.height - height))
        .toDouble();
    return Rect.fromLTWH(left, top, boxWidth, height);
  }

  static Rect fitted(
    EditAnnotation annotation,
    Rect raw, {
    required bool moved,
    required double pixelRatio,
  }) {
    if (moved) return raw;
    final minWidth = ScreenshotDefaults.textBoxMinWidth * pixelRatio;
    final width = math.max(minWidth, raw.width);
    final left = raw.left == annotation.bounds.left
        ? raw.left
        : annotation.bounds.right - width;
    return Rect.fromLTWH(
      left,
      annotation.bounds.top,
      width,
      textBoxHeight(
        text: annotation.text,
        fontSize: annotation.fontSize,
        width: width,
      ),
    );
  }

  static Rect withTextHeight(Rect bounds, String text, double fontSize) =>
      Rect.fromLTWH(
        bounds.left,
        bounds.top,
        bounds.width,
        textBoxHeight(text: text, fontSize: fontSize, width: bounds.width),
      );

  static bool isClickPlacement(Rect dragged, double pixelRatio) =>
      dragged.width < ScreenshotDefaults.textBoxMinWidth * pixelRatio;

  static double nearestVisualFont(double visual) => ScreenshotDefaults.fontSizes
      .reduce((a, b) => (a - visual).abs() < (b - visual).abs() ? a : b);

  static double? steppedFont(double current, int delta) {
    final sizes = ScreenshotDefaults.fontSizes;
    final index = sizes.indexOf(current);
    final next = (index < 0 ? 1 : index) + delta;
    if (next < 0 || next >= sizes.length) return null;
    return sizes[next];
  }
}
