import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../common/constants/protocol/capture_phase.dart';
import '../common/constants/protocol/payload_keys.dart';
import 'auto_scroll_plan.dart';
import 'scroll_stitcher.dart';

class ScrollWorker {
  Isolate? _isolate;
  SendPort? _commands;
  ReceivePort? _pending;
  String? _id;

  Future<Map<String, Object>> analyze(Map<Object?, Object?> frame) async {
    final id = frame['id'] as String;
    if (_id != id) dispose();
    _id = id;
    final reply = ReceivePort();
    _pending = reply;
    try {
      if (_commands == null) {
        final isolate = await Isolate.spawn(
          _listen,
          reply.sendPort,
          errorsAreFatal: true,
        );
        if (_pending != reply) {
          isolate.kill(priority: Isolate.immediate);
          throw StateError('长截图已结束。');
        }
        _isolate = isolate;
        _commands =
            await reply.first.timeout(const Duration(seconds: 5)) as SendPort;
        return await analyze(frame);
      }
      _commands!.send((reply.sendPort, frame));
      final result = await reply.first.timeout(const Duration(seconds: 10));
      if (result is String) throw StateError(result);
      return result as Map<String, Object>;
    } finally {
      reply.close();
      if (_pending == reply) _pending = null;
    }
  }

  void dispose() {
    _pending?.close();
    _pending = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _commands = null;
    _id = null;
  }

  static void _listen(SendPort output) {
    final commands = ReceivePort();
    output.send(commands.sendPort);
    final analysis = ScrollAnalysis();
    commands.listen((message) {
      final (reply, frame) = message as (SendPort, Map<Object?, Object?>);
      try {
        reply.send(analysis.analyze(frame));
      } catch (error, stack) {
        reply.send('$error\n$stack');
      }
    });
  }
}

class ScrollAnalysis {
  ScrollStitcher? _stitcher;
  AutoScrollPlan? _plan;

  Map<String, Object> analyze(Map<Object?, Object?> frame) {
    final width = frame['width'] as int;
    final height = frame['height'] as int;
    final stitcher = _stitcher ??= ScrollStitcher(
      top: frame['top'] as int,
      bottom: frame['bottom'] as int,
      automatic: frame[PayloadKeys.automaticScroll] as bool,
    );
    final driver = ScrollDriver.values.byName(frame['driver'] as String);
    final time = frame['time'] as int;
    var advance = 0;
    String? mismatch;
    try {
      advance = stitcher.append(
        width,
        height,
        frame['samples'] as Uint8List,
        frame['probe'] as Uint8List?,
      );
    } on ScrollFailure catch (failure) {
      if (!failure.recoverable) return {'error': failure.message};
      mismatch = failure.message;
    }
    var action = ScrollAction.wait;
    if (driver != ScrollDriver.manual) {
      final keys = driver == ScrollDriver.keys;
      if (_plan?.keys != keys) _plan = AutoScrollPlan(height, keys: keys);
      final plan = _plan!;
      if (frame['restart'] == true) {
        action = frame['atBottom'] == true
            ? ScrollAction.bottom
            : plan.start(time);
      } else {
        action = mismatch == null
            ? plan.frame(advance, time)
            : plan.mismatch(time);
      }
    }
    return {
      'advance': advance,
      'height': stitcher.height,
      'frames': stitcher.frames,
      'top': stitcher.top,
      'bottom': stitcher.bottom,
      'overlap': stitcher.overlap,
      'shiftRatio': stitcher.lastShiftRatio,
      'mismatch': ?mismatch,
      'action': action.name,
      if (action == ScrollAction.scroll) 'step': _plan!.step,
      if (action == ScrollAction.scroll && _plan!.keys)
        'presses': AutoScrollPlan.presses(_plan!.step),
    };
  }
}
