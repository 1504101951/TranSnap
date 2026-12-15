import 'dart:math' as math;
import 'dart:typed_data';

import 'drag_path.dart';

abstract final class McpGeometry {
  static const _patch = 28;
  static const _maxEdge = 1568;

  static (int, int) fitted(int width, int height, {bool low = false}) {
    final budget = low ? 512 : 1568;
    var scale = math.min(
      1.0,
      math.min(
        _maxEdge / math.max(width, height),
        math.sqrt(budget * _patch * _patch / (width * height)),
      ),
    );
    while (true) {
      final w = math.max(1, (width * scale).round());
      final h = math.max(1, (height * scale).round());
      if ((w / _patch).ceil() * (h / _patch).ceil() <= budget) return (w, h);
      scale *= 0.999;
    }
  }

  static Int32List _sizes(List source) {
    final width = source[0] as int;
    final height = source[1] as int;
    final (w, h) = fitted(width, height);
    final (lw, lh) = fitted(width, height, low: true);
    return Int32List.fromList([w, h, lw, lh]);
  }

  static Int32List _crop(Map crop) {
    final width = crop['sourceWidth'] as int;
    final height = crop['sourceHeight'] as int;
    final low = crop['reference_detail'] == 'low';
    final (w, h) = fitted(width, height, low: low);
    final left = crop['x'] as int;
    final top = crop['y'] as int;
    final right = left + (crop['width'] as int);
    final bottom = top + (crop['height'] as int);
    if (left < 0 ||
        top < 0 ||
        right <= left ||
        bottom <= top ||
        right > w ||
        bottom > h) {
      throw FormatException('Rectangle exceeds the reference image ($w×$h).');
    }
    return Int32List.fromList([
      (left * width / w).floor(),
      (top * height / h).floor(),
      (right * width / w).ceil(),
      (bottom * height / h).ceil(),
    ]);
  }

  static List<Float64List> _sample(Map drag) {
    final path =
        (drag['path'] as String?) ??
        'M${drag['x']} ${drag['y']}L${drag['to_x']} ${drag['to_y']}';
    return DragPath(path, drag['step_px'] as int? ?? 5).sample();
  }

  static Map<String, Object> plan(Map arguments) {
    try {
      return {
        'sizes': [
          for (final size in arguments['sizes'] as List) _sizes(size as List),
        ],
        if (arguments['crop'] case final Map crop) 'crop': _crop(crop),
        if (arguments['drag'] case final Map drag) 'strokes': _sample(drag),
      };
    } on FormatException catch (error) {
      return {'error': error.message};
    }
  }
}
