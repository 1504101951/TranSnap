import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/capture/auto_scroll_plan.dart';
import 'package:transnap/src/capture/scroll_stitcher.dart';
import 'package:transnap/src/capture/scroll_worker.dart';
import 'package:transnap/src/common/constants/protocol/capture_phase.dart';

Uint8List _rows(
  int offset, {
  int rows = 192,
  int top = 12,
  int bottom = 16,
  int period = 0,
}) {
  final data = Uint8List(rows * 96);
  for (var y = 0; y < rows; y++) {
    for (var x = 0; x < 32; x++) {
      final row = y - top + offset;
      final seed = (period == 0 ? row : row % period) * 73856093 ^ x * 19349663;
      final index = (y * 32 + x) * 3;
      for (var c = 0; c < 3; c++) {
        data[index + c] = y < top
            ? 220 + c
            : y >= rows - bottom
            ? 80 + c
            : (seed >> (8 * c)) & 255;
      }
    }
  }
  return data;
}

void main() {
  test('会话预检保留至少 64 行正文，并在采样前拒绝超限尺寸', () {
    const edgesError = '固定区域须为非负整数，正文至少保留64像素。';
    for (final (top, bottom) in [(-1, 0), (0, -1), (32, 33), (65, 0)]) {
      expect(ScrollStitcher.regionError(32, 128, top, bottom), edgesError);
    }
    expect(ScrollStitcher.regionError(32, 128, 32, 32), isNull);
    expect(ScrollStitcher.regionError(32768, 1024, 0, 0), isNull);
    expect(ScrollStitcher.regionError(32768, 1025, 0, 0), contains('总像素'));
  });

  test('方向键步进以四分之一屏为目标，越界后目标减半，按键限制在 1 至 40 次', () {
    final plan = AutoScrollPlan(1000, keys: true);
    expect(plan.start(0), ScrollAction.scroll);
    expect(plan.step, 2);
    expect(plan.frame(500, 100), ScrollAction.wait);
    expect(plan.frame(0, 200), ScrollAction.wait);
    expect(plan.frame(0, 300), ScrollAction.scroll);
    expect(plan.step, 1);
    expect(plan.frame(25, 400), ScrollAction.wait);
    expect(plan.frame(0, 500), ScrollAction.wait);
    expect(plan.frame(0, 600), ScrollAction.scroll);
    expect(plan.step, 1.5);
    expect(plan.mismatch(700), ScrollAction.rewind);
    expect(plan.target, 125);
    expect(plan.step, 0.75);
    expect(AutoScrollPlan.presses(0.2), 1);
    expect(AutoScrollPlan.presses(99), 40);
  });

  test('滚动条以半屏为目标，连续两帧静止才调整步长，每次增长至多四倍', () {
    final plan = AutoScrollPlan(1000);
    expect(plan.start(0), ScrollAction.scroll);
    expect(plan.step, 0.01);
    expect(plan.frame(100, 100), ScrollAction.wait);
    expect(plan.frame(0, 200), ScrollAction.wait);
    expect(plan.frame(0, 300), ScrollAction.scroll);
    expect(plan.step, 0.04);
    expect(plan.frame(400, 400), ScrollAction.wait);
    expect(plan.frame(0, 500), ScrollAction.wait);
    expect(plan.frame(0, 600), ScrollAction.scroll);
    expect(plan.step, closeTo(0.05, 1e-9));
  });

  test('持续移动满一秒仍会校准步长', () {
    final plan = AutoScrollPlan(1000)..start(0);
    for (var ms = 100; ms < 1000; ms += 100) {
      expect(plan.frame(10, ms), ScrollAction.wait);
    }
    expect(plan.frame(10, 1000), ScrollAction.scroll);
    expect(plan.step, 0.04);
  });

  test('1500 毫秒未移动时区分首次不支持和到底暂停，恢复后继续', () {
    final unsupported = AutoScrollPlan(1000)..start(0);
    for (var ms = 100; ms < 1500; ms += 100) {
      expect(unsupported.frame(0, ms), ScrollAction.wait);
    }
    expect(unsupported.frame(0, 1500), ScrollAction.unsupported);
    final bottom = AutoScrollPlan(1000)
      ..start(0)
      ..frame(200, 100)
      ..frame(0, 200);
    expect(bottom.frame(0, 300), ScrollAction.scroll);
    expect(bottom.frame(0, 1700), ScrollAction.wait);
    expect(bottom.frame(0, 1800), ScrollAction.bottom);
    expect(bottom.frame(0, 1900), ScrollAction.wait);
    expect(bottom.start(5000), ScrollAction.scroll);
  });

  test('失配后回到原位，停稳后用一半步长重试', () {
    final plan = AutoScrollPlan(1000)..start(0);
    expect(plan.mismatch(100), ScrollAction.rewind);
    expect(plan.frame(0, 200), ScrollAction.wait);
    expect(plan.frame(0, 300), ScrollAction.scroll);
    expect(plan.step, 0.005);
  });

  test('固定区只保留一次，静止帧与失配帧不提交，找回重叠后能继续', () {
    final stitcher = ScrollStitcher(top: 0, bottom: 0, automatic: true);
    int append(int offset) => stitcher.append(96, 192, _rows(offset), null);
    expect(append(0), 0);
    expect(append(0), 0);
    expect(append(40), 40);
    expect(
      (stitcher.top, stitcher.bottom, stitcher.height, stitcher.frames),
      (12, 16, 232, 2),
    );
    expect(
      () => append(20),
      throwsA(isA<ScrollFailure>().having((e) => e.recoverable, '可恢复', true)),
    );
    expect((stitcher.height, stitcher.frames), (232, 2));
    expect(append(80), 40);
    expect(stitcher.height, 272);
  });

  test('相邻画面至少重叠 32 像素和正文高度四分之一中的较大值', () {
    for (final (rows, limit) in [(92, 32), (192, 123)]) {
      ScrollStitcher start() =>
          ScrollStitcher(top: 12, bottom: 16, automatic: false)
            ..append(96, rows, _rows(0, rows: rows), null);
      expect(
        start().append(96, rows, _rows(limit, rows: rows), null),
        limit,
        reason: '正文 ${rows - 28} 像素',
      );
      expect(
        () => start().append(96, rows, _rows(limit + 1, rows: rows), null),
        throwsA(isA<ScrollFailure>()),
        reason: '正文 ${rows - 28} 像素',
      );
    }
  });

  test('最长边和总像素上限同时约束，超限后保留已确认的首屏', () {
    final stitcher = ScrollStitcher(top: 0, bottom: 0, automatic: false);
    expect(
      () => stitcher.append(32769, 64, Uint8List(0), null),
      throwsA(isA<ScrollFailure>()),
    );
    expect(
      () => stitcher.append(32768, 1025, Uint8List(0), null),
      throwsA(isA<ScrollFailure>()),
    );
    final first = _rows(0, rows: 1024, top: 0, bottom: 0);
    expect(stitcher.append(32768, 1024, first, null), 0);
    final second = _rows(100, rows: 1024, top: 0, bottom: 0);
    expect(
      () => stitcher.append(32768, 1024, second, null),
      throwsA(
        isA<ScrollFailure>().having((e) => e.message, '提示', contains('资源上限')),
      ),
    );
    expect((stitcher.frames, stitcher.height), (1, 1024));
  });

  test('方向键接管滚动条后重新校准，用户接管后不再发送步进，新会话从首屏开始', () async {
    final worker = ScrollWorker();
    addTearDown(worker.dispose);
    Future<Map<String, Object>> frame(
      String id,
      int y,
      String driver,
      int time, {
      bool restart = false,
    }) => worker.analyze({
      'id': id,
      'width': 96,
      'height': 192,
      'top': 0,
      'bottom': 0,
      'automatic': true,
      'samples': _rows(y),
      'driver': driver,
      'restart': restart,
      'time': time,
    });
    expect((await frame('a', 0, 'bar', 0, restart: true))['step'], 0.01);
    expect((await frame('a', 0, 'bar', 1500))['action'], 'unsupported');
    expect((await frame('a', 0, 'keys', 1600, restart: true))['presses'], 2);
    final manual = await frame('a', 40, 'manual', 1700);
    expect(
      (manual['advance'], manual['action'], manual['height']),
      (40, 'wait', 232),
    );
    final next = await frame('b', 80, 'manual', 1800);
    expect((next['height'], next['frames']), (192, 1));
  });
}
