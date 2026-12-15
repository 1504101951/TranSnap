import 'dart:math' as math;

import '../common/constants/protocol/capture_phase.dart';

class AutoScrollPlan {
  AutoScrollPlan(int height, {this.keys = false})
    : target = math.max(1, height ~/ (keys ? 4 : 2)),
      step = keys ? 2.0 : 0.01;

  final bool keys;
  int target;
  double step;
  int? _stepped;
  int _moved = 0;
  int _still = 0;
  bool _rewinding = false;
  bool _everMoved = false;

  static int presses(double step) => step.round().clamp(1, 40);

  ScrollAction start(int now) {
    _rewinding = false;
    _begin(now);
    return ScrollAction.scroll;
  }

  ScrollAction frame(int shift, int now) {
    final stepped = _stepped;
    if (stepped == null) return ScrollAction.wait;
    if (shift > 0) {
      _moved += shift;
      _still = 0;
    } else {
      _still++;
    }
    if (_rewinding) {
      return _still >= 2 ? start(now) : ScrollAction.wait;
    }
    if (_moved > 0 && (_still >= 2 || now - stepped >= 1000)) {
      _everMoved = true;
      step = math.min(step * (keys ? 1.5 : 4), step * target / _moved);
      return start(now);
    }
    if (_moved > 0 || now - stepped < 1500) return ScrollAction.wait;
    _stepped = null;
    return _everMoved ? ScrollAction.bottom : ScrollAction.unsupported;
  }

  ScrollAction mismatch(int now) {
    step /= 2;
    if (keys) target = math.max(1, target ~/ 2);
    _rewinding = true;
    _begin(now);
    return ScrollAction.rewind;
  }

  void _begin(int now) {
    _stepped = now;
    _moved = 0;
    _still = 0;
  }
}
