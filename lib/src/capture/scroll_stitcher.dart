import 'dart:math' as math;
import 'dart:typed_data';

typedef _Edges = ({int top, int bottom});
typedef _Match = ({int shift, double score, double phase});

class ScrollFailure implements Exception {
  const ScrollFailure(this.message, {this.recoverable = false});

  final String message;
  final bool recoverable;
}

class ScrollStitcher {
  ScrollStitcher({
    required int top,
    required int bottom,
    required this.automatic,
  }) : _requested = (top: top, bottom: bottom);

  final bool automatic;
  final _Edges _requested;
  _Edges? _edges;
  _Frame? _previous;
  int frames = 0;
  int height = 0;
  double _scrolled = 0;
  double lastShiftRatio = 0;

  int get top => _edges?.top ?? 0;
  int get bottom => _edges?.bottom ?? 0;
  int get overlap =>
      math.max(32, ((_previous?.height ?? 0) - top - bottom) ~/ 4);

  static const _maxSide = 32768;
  static const _maxPixels = 33554432;

  static String? regionError(int width, int rows, int top, int bottom) {
    if (top < 0 || bottom < 0 || top > rows - 64 || bottom > rows - 64 - top) {
      return '固定区域须为非负整数，正文至少保留64像素。';
    }
    if (width < 32 ||
        rows < 64 ||
        width > _maxSide ||
        rows > _maxSide ||
        width * rows > _maxPixels) {
      return '选区尺寸不支持，请缩小区域；最长边$_maxSide像素、总像素$_maxPixels。';
    }
    return null;
  }

  int append(int width, int rows, Uint8List samples, Uint8List? probe) {
    final old = _previous;
    if (old == null) {
      final error = regionError(width, rows, _requested.top, _requested.bottom);
      if (error != null) throw ScrollFailure(error);
    }
    if (old != null && (old.width != width || old.height != rows)) {
      throw const ScrollFailure('捕获尺寸或显示倍率发生变化，请重新框选。');
    }
    if (probe != null &&
        old?.probe != null &&
        _difference(old!.probe!, 0, probe, 0, probe.length) < 0.8) {
      return 0;
    }
    final current = _Frame(width, rows, samples, probe);
    if (old == null) {
      _previous = current;
      frames = 1;
      height = rows;
      return 0;
    }
    if (old.difference(current, 0, 0, rows) < 0.8) return 0;
    var edges = _edges ?? (automatic ? old.stableEdges(current) : _requested);
    var body = rows - edges.top - edges.bottom;
    final minimum = math.max(32, body ~/ 4);
    if (body <= minimum) {
      throw const ScrollFailure('正文区域不足以验证重叠，请调整固定边界。');
    }
    final best = old.match(current, edges.top, body, minimum);
    final estimated = _scrolled + best.shift + best.phase;
    final advance = estimated.round() - (height - rows);
    if (advance < 1) return 0;
    final ratio = best.shift / (body - minimum);
    if (_edges == null && automatic) {
      edges = old.fixedEdges(current, best.shift);
      body = rows - edges.top - edges.bottom;
      if (body - best.shift < 32 ||
          old.registration(current, edges.top, body, best.shift, body).score >=
              3) {
        throw const ScrollFailure('无法可靠区分固定区域与正文，已保留确认部分。');
      }
    }
    if (old.texture(edges.top, body) < 3) {
      throw const ScrollFailure('正文缺少可识别细节，无法确认接缝。请调整选区。');
    }
    if (height + advance > _maxSide ||
        width * (height + advance) > _maxPixels) {
      throw const ScrollFailure(
        '长图达到资源上限：最长边$_maxSide像素、总像素$_maxPixels。已保留确认部分。',
      );
    }
    _edges = edges;
    _previous = current;
    frames++;
    height += advance;
    _scrolled = estimated;
    lastShiftRatio = ratio;
    return advance;
  }
}

double _difference(List<int> a, int x, List<int> b, int y, int length) {
  var sum = 0;
  for (var i = 0; i < length; i++) {
    sum += (a[x + i] - b[y + i]).abs();
  }
  return sum / length;
}

class _Frame {
  _Frame(this.width, this.height, this.rows, this.probe)
    : stride = rows.length ~/ height;

  final int width;
  final int height;
  final int stride;
  final Uint8List rows;
  final Uint8List? probe;
  late final Uint16List smoothed = _smooth();

  Uint16List _smooth() {
    final result = Uint16List(rows.length);
    for (var y = 0; y < height; y++) {
      final here = y * stride;
      final above = math.max(0, y - 1) * stride;
      final below = math.min(height - 1, y + 1) * stride;
      for (var i = 0; i < stride; i++) {
        result[here + i] =
            rows[above + i] + 2 * rows[here + i] + rows[below + i];
      }
    }
    return result;
  }

  double difference(
    _Frame other,
    int start,
    int next,
    int count, {
    bool smooth = false,
  }) {
    final a = smooth ? smoothed : rows;
    final b = smooth ? other.smoothed : other.rows;
    final step = math.max(1, count ~/ 64);
    final used = (count + step - 1) ~/ step;
    final divisor = used * (smooth ? 4 : 1);
    var sum = 0.0;
    for (var offset = 0; offset < count; offset += step) {
      sum += _difference(
        a,
        (start + offset) * stride,
        b,
        (next + offset) * stride,
        stride,
      );
      if (smooth && sum >= 8 * divisor) return 8;
    }
    return sum / divisor;
  }

  _Edges stableEdges(_Frame other) {
    final limit = height ~/ 3;
    bool stable(int y) =>
        _difference(rows, y * stride, other.rows, y * stride, stride) < 0.8;
    var top = 0;
    var bottom = 0;
    while (top < limit && stable(top)) {
      top++;
    }
    while (bottom < limit && stable(height - 1 - bottom)) {
      bottom++;
    }
    return (top: top, bottom: bottom);
  }

  _Edges fixedEdges(_Frame other, int shift) {
    final limit = height ~/ 3;
    var top = 0;
    var bottom = 0;
    for (var index = 0; index < 2 * limit; index++) {
      final isTop = index < limit;
      final row = isTop ? index : height - 2 * limit + index;
      final shifted = isTop ? row + shift : row - shift;
      if (shifted < 0 || shifted >= height) continue;
      var run = 0;
      final pos = row * stride;
      final minimum = _difference(rows, pos, other.rows, pos, stride) < 0.8
          ? 1
          : 3;
      for (var column = 0; column < stride; column += 3) {
        final a = pos + column;
        final b = shifted * stride + column;
        if (_difference(rows, a, other.rows, a, 3) < 0.8 &&
            _difference(rows, isTop ? b : a, other.rows, isTop ? a : b, 3) >=
                0.8) {
          run++;
          if (run < minimum) continue;
          if (isTop) {
            top = math.max(top, row + 1);
          } else {
            bottom = math.max(bottom, height - row);
          }
          break;
        }
        run = 0;
      }
    }
    return (top: top, bottom: bottom);
  }

  double texture(int start, int count) {
    var total = 0;
    for (var y = start; y < start + count; y++) {
      var low = 255;
      var high = 0;
      for (var i = y * stride; i < (y + 1) * stride; i++) {
        low = math.min(low, rows[i]);
        high = math.max(high, rows[i]);
      }
      total += high - low;
    }
    return total / count;
  }

  _Match match(_Frame other, int top, int body, int overlap) {
    final candidates = <_Match>[];
    for (var shift = 1; shift <= body - overlap; shift++) {
      final score = difference(
        other,
        top + shift,
        top,
        body - shift,
        smooth: true,
      );
      if (score < 8) candidates.add((shift: shift, score: score, phase: 0));
    }
    int compare(_Match a, _Match b) {
      final score = a.score.compareTo(b.score);
      return score != 0 ? score : a.shift.compareTo(b.shift);
    }

    candidates.sort(compare);
    final verified =
        candidates
            .take(12)
            .map((c) => registration(other, top, body, c.shift, 96))
            .toList()
          ..sort(compare);
    if (verified.isNotEmpty) {
      final best = verified.first;
      final tolerance = math.max(best.score * 1.8, best.score + 0.3);
      if (best.score < 3 &&
          !verified
              .skip(1)
              .any(
                (c) => (c.shift - best.shift).abs() > 2 && c.score < tolerance,
              )) {
        return best;
      }
    }
    throw const ScrollFailure(
      '相邻画面缺少稳定的重叠内容，请减小单次滚动幅度或避开动态内容。已保留确认部分。',
      recoverable: true,
    );
  }

  _Match registration(_Frame other, int top, int body, int shift, int samples) {
    final count = body - shift;
    final step = math.max(1, count ~/ samples);
    final totals = Int64List(16);
    final old = smoothed;
    final current = other.smoothed;
    var used = 0;
    for (var offset = 0; offset < count; offset += step) {
      final a = (top + shift + offset) * stride;
      final b = (top + offset) * stride;
      final nextA = math.min(a + stride, old.length - stride);
      final nextB = math.min(b + stride, current.length - stride);
      for (var i = 0; i < stride; i++) {
        final delta = (old[a + i] - current[b + i]) * 4;
        final da = old[nextA + i] - old[a + i];
        final db = current[nextB + i] - current[b + i];
        for (var quarter = 0; quarter < 4; quarter++) {
          final j = quarter * 4;
          final value = delta + da * quarter;
          totals[j] += value.abs();
          totals[j + 1] += (value - db).abs();
          totals[j + 2] += (value - 2 * db).abs();
          totals[j + 3] += (value - 3 * db).abs();
        }
      }
      used++;
    }
    var best = 0;
    for (var i = 1; i < 16; i++) {
      if (totals[i] < totals[best]) best = i;
    }
    return (
      shift: shift,
      score: totals[best] / (16 * used * stride),
      phase: (best ~/ 4 - best % 4) / 4,
    );
  }
}
