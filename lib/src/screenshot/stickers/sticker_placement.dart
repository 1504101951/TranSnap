import 'dart:math' as math;
import 'dart:ui';

import '../editor/beautify.dart';
import '../editor/crop_rules.dart';

abstract final class StickerPlacement {
  static Rect bounds(Rect crop, Size size, double pixelRatio) {
    final width = size.width * pixelRatio;
    final height = size.height * pixelRatio;
    final fit = math.min(
      1.0,
      math.min(crop.width / width, crop.height / height),
    );
    return Rect.fromCenter(
      center: crop.center,
      width: width * fit,
      height: height * fit,
    );
  }

  static Rect area({
    required BeautifyStyle? beautify,
    required Rect crop,
    required Size image,
    required double pixelRatio,
  }) => switch (beautify) {
    final style? => crop.inflate(style.padding * pixelRatio),
    null => CropRules.imageArea(image),
  };
}
