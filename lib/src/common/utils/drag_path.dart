import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

final class DragPath {
  DragPath(this.path, this.step);

  static final _number = RegExp(
    r'[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[Ee][+-]?[0-9]+)?',
  );
  static const _commands = 'MLHVQTCSAZmlhvqtcsaz';
  static const _space = ' \n\r\t\f';
  static const _precision =
      'Cannot subdivide this curve. Reduce the coordinate magnitudes.';
  static const _nonFinite = 'Path contains a non-finite coordinate or length.';
  static const _tooLong =
      'Drag exceeds 2000 sampled points. Increase step_px or split the path.';

  final String path;
  final int step;
  final _strokes = <Float64List>[];
  final _stroke = <double>[];
  int _offset = 0;
  int _count = 0;

  List<Float64List> sample() {
    if (step < 2 || step > 50) {
      throw const FormatException('step_px must be between 2 and 50.');
    }
    var current = Offset.zero;
    Offset? start;
    Offset? quadratic;
    Offset? cubic;
    String? implicit;
    while (true) {
      _skip();
      if (_offset == path.length) break;
      final token = path[_offset];
      final explicit = _commands.contains(token);
      final op = explicit ? token : implicit;
      if (start == null && op?.toUpperCase() != 'M') {
        _invalid('the path must start with M or m.');
      }
      if (op == null || (!explicit && !'.,+-0123456789'.contains(token))) {
        _invalid("unexpected '$token'. Use M, L, H, V, Q, T, C, S, A or Z.");
      }
      if (explicit) _offset++;
      final code = op.toUpperCase();
      final relative = code != op;
      final origin = relative ? current : Offset.zero;
      final lastQuadratic = quadratic;
      final lastCubic = cubic;
      quadratic = null;
      cubic = null;
      implicit = op;
      if (code != 'M' && _stroke.isEmpty) _begin(current);
      final Offset end;
      switch (code) {
        case 'M':
          _finish();
          start = end = _point(origin, !explicit);
          _begin(end);
          implicit = relative ? 'l' : 'L';
        case 'H':
          end = Offset(origin.dx + _read(!explicit), current.dy);
          _line(current, end);
        case 'V':
          end = Offset(current.dx, origin.dy + _read(!explicit));
          _line(current, end);
        case 'L':
          end = _point(origin, !explicit);
          _line(current, end);
        case 'Q':
        case 'T':
          quadratic = code == 'Q'
              ? _point(origin, !explicit)
              : current * 2 - (lastQuadratic ?? current);
          end = _point(origin, code == 'Q' || !explicit);
          _bezier([current, quadratic, end]);
        case 'C':
        case 'S':
          final first = code == 'C'
              ? _point(origin, !explicit)
              : current * 2 - (lastCubic ?? current);
          cubic = _point(origin, code == 'C' || !explicit);
          end = _point(origin);
          _bezier([current, first, cubic, end]);
        case 'A':
          final rx = _read(!explicit).abs();
          final ry = _read().abs();
          final rotation = _read();
          final large = _flag(separator: true);
          final sweep = _flag();
          end = _point(origin);
          if (current != end) {
            if (rx == 0 || ry == 0) {
              _line(current, end);
            } else {
              _arc(current, end, rx, ry, rotation, large, sweep);
            }
          }
        case 'Z':
          end = start!;
          if (current != end) _line(current, end);
          _finish();
          implicit = null;
        default:
          _invalid('unsupported command.');
      }
      current = end;
    }
    _finish();
    if (_strokes.isEmpty) _invalid('the path must start with M or m.');
    return _strokes;
  }

  Never _invalid(String reason) =>
      throw FormatException('At UTF-8 offset $_offset: $reason');

  void _skip() {
    while (_offset < path.length && _space.contains(path[_offset])) {
      _offset++;
    }
  }

  void _separate(bool comma) {
    _skip();
    if (comma && _offset < path.length && path[_offset] == ',') {
      _offset++;
      _skip();
    }
  }

  bool _flag({bool separator = false}) {
    final previous = _offset;
    _separate(true);
    if (separator && previous == _offset ||
        _offset == path.length ||
        !'01'.contains(path[_offset])) {
      _invalid(
        'arc flags must be 0 or 1. Separate rotation from the first flag.',
      );
    }
    return path[_offset++] == '1';
  }

  double _read([bool comma = true]) {
    _separate(comma);
    final match = _number.matchAsPrefix(path, _offset);
    final value = match == null ? null : double.tryParse(match[0]!);
    if (value == null || !value.isFinite) _invalid('expected a finite number.');
    _offset = match!.end;
    return value;
  }

  Offset _point(Offset origin, [bool comma = true]) =>
      origin + Offset(_read(comma), _read());

  void _begin(Offset point) {
    if (_strokes.length >= 64) {
      throw const FormatException('Drag exceeds 64 strokes. Split the path.');
    }
    _append(point);
  }

  void _append(Offset point) {
    if (!point.isFinite) throw const FormatException(_nonFinite);
    if (++_count > 2000) throw const FormatException(_tooLong);
    _stroke
      ..add(point.dx)
      ..add(point.dy);
  }

  void _finish() {
    if (_stroke.isEmpty) return;
    if (_stroke.length < 4) {
      throw FormatException(
        'Stroke ${_strokes.length + 1} has no drawing segment.',
      );
    }
    _strokes.add(Float64List.fromList(_stroke));
    _stroke.clear();
  }

  double _chord(Offset from, Offset to) {
    final length = (to - from).distance;
    if (!length.isFinite) throw const FormatException(_nonFinite);
    if (length > step * (2000 - _count)) throw const FormatException(_tooLong);
    return length;
  }

  void _line(Offset from, Offset to) {
    final segments = math.max(1, (_chord(from, to) / step).ceil());
    for (var i = 1; i < segments; ++i) {
      _append(from + (to - from) * (i / segments));
    }
    _append(to);
  }

  void _bezier(List<Offset> points, [int depth = 0]) {
    final chord = _chord(points.first, points.last);
    var length = 0.0;
    for (var i = 1; i < points.length; ++i) {
      length += (points[i] - points[i - 1]).distance;
    }
    if (!length.isFinite) throw const FormatException(_nonFinite);
    if (length <= step && length - chord <= step / 8) {
      _append(points.last);
      return;
    }
    if (depth >= 64) throw const FormatException(_precision);
    final left = [points.first];
    final right = [points.last];
    var row = points;
    while (row.length > 1) {
      row = [for (var i = 1; i < row.length; i++) (row[i] + row[i - 1]) / 2];
      left.add(row.first);
      right.add(row.last);
    }
    _bezier(left, depth + 1);
    _bezier(right.reversed.toList(), depth + 1);
  }

  void _arc(
    Offset from,
    Offset to,
    double rx,
    double ry,
    double rotation,
    bool large,
    bool sweep,
  ) {
    final radians = rotation.remainder(360) * math.pi / 180;
    final cos = math.cos(radians);
    final sin = math.sin(radians);
    final half = from / 2 - to / 2;
    final x = (cos * half.dx + sin * half.dy) / rx;
    final y = (-sin * half.dx + cos * half.dy) / ry;
    final chord = math.sqrt(x * x + y * y);
    final scale = math.max(1.0, chord);
    rx *= scale;
    ry *= scale;
    if (!(chord > 0 && rx.isFinite && ry.isFinite)) {
      throw const FormatException('Invalid arc radii or endpoints.');
    }
    final unit = math.min(chord, 1.0);
    final center = (large == sweep ? -1 : 1) * math.sqrt(1 - unit * unit);
    final start = math.atan2(
      y / scale + x / chord * center,
      x / scale - y / chord * center,
    );
    final shortArc = 2 * math.asin(unit);
    final angle =
        (sweep ? 1 : -1) * (large ? 2 * math.pi - shortArc : shortArc);
    final radius = math.max(rx, ry);

    void trace(Offset a, Offset b, double low, double high, int depth) {
      _chord(a, b);
      final span = (high - low).abs();
      final mid = (low + high) / 2;
      final speed = Offset(
        rx * math.sin(start + mid),
        ry * math.cos(start + mid),
      ).distance;
      final limit = math.min(radius, speed + radius * (span / 4));
      if (span <= math.pi / 2 &&
          span * limit <= step &&
          radius * (span * span / 8) <= step / 4) {
        _append(b);
        return;
      }
      if (mid == low || mid == high || depth >= 64) {
        throw const FormatException(_precision);
      }
      final shift = 2 * math.sin(mid / 2);
      final dx = -rx * (math.sin(start + mid / 2) * shift);
      final dy = ry * (math.cos(start + mid / 2) * shift);
      final p = from + Offset(cos * dx - sin * dy, sin * dx + cos * dy);
      trace(a, p, low, mid, depth + 1);
      trace(p, b, mid, high, depth + 1);
    }

    trace(from, to, 0, angle, 0);
  }
}
