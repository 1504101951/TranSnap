import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/utils/drag_path.dart';
import 'package:transnap/src/common/utils/mcp_geometry.dart';

void main() {
  test('截图预算按 28 像素向上取整，限制长边且小图不放大', () {
    for (final low in [true, false]) {
      for (final (width, height) in [
        (3024, 1964),
        (5120, 2880),
        (1000, 3136),
        (1568, 10),
      ]) {
        final (w, h) = McpGeometry.fitted(width, height, low: low);
        expect(math.max(w, h), lessThanOrEqualTo(1568));
        expect(
          (w / 28).ceil() * (h / 28).ceil(),
          lessThanOrEqualTo(low ? 512 : 1568),
        );
        expect((w / h) / (width / height), closeTo(1, 0.02));
      }
    }
    expect(McpGeometry.fitted(800, 600), (800, 600));
  });

  test('从低清参考图向外取整裁切原图，越界不截断', () {
    final (w, h) = McpGeometry.fitted(3024, 1964, low: true);
    Map plan(int width) => McpGeometry.plan({
      'sizes': [
        [3024, 1964],
      ],
      'crop': {
        'sourceWidth': 3024,
        'sourceHeight': 1964,
        'reference_detail': 'low',
        'x': 1,
        'y': 2,
        'width': width,
        'height': h - 2,
      },
    });
    expect(plan(w - 1)['crop'], [
      (3024 / w).floor(),
      (2 * 1964 / h).floor(),
      3024,
      1964,
    ]);
    expect(plan(w)['error'], contains('$w×$h'));
  });

  test('拖拽支持相对移动、隐式线段、指数、小数和相邻负号', () {
    expect(DragPath('m1 2 3 4,5 6 H12 14 v2,-1 h-4 V8', 10).sample().single, [
      1,
      2,
      4,
      6,
      9,
      12,
      12,
      12,
      14,
      12,
      14,
      14,
      14,
      13,
      10,
      13,
      10,
      8,
    ]);
    expect(DragPath('M.25-.5L2.5e+0,+3E-1,4. 5.0e-1', 10).sample().single, [
      .25,
      -.5,
      2.5,
      .3,
      4,
      .5,
    ]);
    expect(DragPath('M1.5 2.25h4 M8 9v2', 2).sample(), [
      [1.5, 2.25, 3.5, 2.25, 5.5, 2.25],
      [8, 9, 8, 11],
    ]);
  });

  test('平滑贝塞尔曲线反射上一控制点，直线后重置', () {
    expect(
      DragPath('M0 0 Q10 20 20 0 T40 0 60 0 H70 T80 0', 3).sample(),
      DragPath(
        'M0 0 Q10 20 20 0 30 -20 40 0 50 20 60 0 H70 Q70 0 80 0',
        3,
      ).sample(),
    );
    expect(
      DragPath('M0 0 C0 20 20 20 20 0 S40 -20 40 0', 3).sample(),
      DragPath('M0 0 c0 20 20 20 20 0 0 -20 20 -20 20 0', 3).sample(),
    );
  });

  test('相接的两个半圆首尾闭合，所有采样点均在圆上', () {
    final points = DragPath(
      'M10 0 A10 10 0 0 1 -10 0 10 10 0 0 1 10 0 Z',
      2,
    ).sample().single;
    expect(points.take(2), points.skip(points.length - 2));
    for (var i = 0; i < points.length; i += 2) {
      final x = points[i];
      final y = points[i + 1];
      expect(x * x + y * y, closeTo(100, 1e-8));
    }
  });

  test('64 笔、2000 点是整个请求的上限，错误包含可修正的位置或数量', () {
    expect(DragPath('M0 0L1 0' * 64, 2).sample(), hasLength(64));
    expect(DragPath('M0 0H3998', 2).sample().single, hasLength(4000));
    for (final (path, error) in [
      ('M0 0L1 0' * 65, '64'),
      ('M0 0H3998.1', '2000'),
      ('M0 0H3996 M0 0L0 0', '2000'),
      ('M0 0Z', 'Stroke 1'),
      ('M0 0A1 1 0 2 0 4 2', 'arc flags'),
      ('M0 0L1e999 0', 'offset'),
      (' L1 1', 'offset 1'),
      ('M0 0L1', 'offset'),
    ]) {
      final result = McpGeometry.plan({
        'sizes': [],
        'drag': {'path': path, 'step_px': 2},
      });
      expect(result['error'], contains(error), reason: path);
      expect(result.containsKey('strokes'), isFalse);
    }
  });
}
