import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/history/screenshot/screenshot_history.dart';

Uint8List fakePng(int width, int height) {
  final data = ByteData(33);
  for (final (index, byte) in [137, 80, 78, 71, 13, 10, 26, 10].indexed) {
    data.setUint8(index, byte);
  }
  data.setUint32(8, 13);
  data.setUint32(16, width);
  data.setUint32(20, height);
  return data.buffer.asUint8List();
}

void main() {
  late Directory directory;
  late ScreenshotHistoryStore store;
  late List<ScreenshotRecord> visible;
  const day = 24 * 60 * 60 * 1000;
  const now = 100 * day;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('screenshot-history-');
    visible = [];
    store = ScreenshotHistoryStore(
      sqlite3.openInMemory(),
      Directory('${directory.path}/ScreenshotHistory'),
      onChanged: () => visible = store.list(),
    );
  });
  tearDown(() {
    store.database.close();
    directory.deleteSync(recursive: true);
  });

  test('关闭时不记录；默认开启，写入图片与尺寸，同一截图再次导出只保留最后一次', () async {
    expect(store.recordingEnabled, isTrue);
    store.recordingEnabled = false;
    await store.record(
      captureId: 'a',
      png: fakePng(10, 20),
      capturedAt: now,
      now: now,
    );
    expect(store.list(), isEmpty);
    store.recordingEnabled = true;
    await store.record(
      captureId: 'a',
      png: fakePng(10, 20),
      capturedAt: now,
      now: now,
    );
    await store.record(
      captureId: 'a',
      png: fakePng(30, 40),
      capturedAt: now,
      now: now,
    );
    final records = store.list();
    expect(records, hasLength(1));
    expect((records.single.width, records.single.height), (30, 40));
    expect(records.single.exists, isTrue);
    expect(File(records.single.path).readAsBytesSync(), fakePng(30, 40));
  });

  test('关闭记录或新导出数据不完整时，保留同次截图最后一份成功归档', () async {
    store.recordingEnabled = true;
    await store.record(
      captureId: 'one',
      png: fakePng(20, 30),
      capturedAt: now,
      now: now,
    );
    final original = store.list().single;
    await expectLater(
      store.record(
        captureId: 'one',
        png: Uint8List(23),
        capturedAt: now,
        now: now,
      ),
      throwsFormatException,
    );
    store.recordingEnabled = false;
    await store.record(
      captureId: 'one',
      png: fakePng(30, 40),
      capturedAt: now,
      now: now,
    );
    expect(store.list().single.toMap(), original.toMap());
    expect(await File(original.path).readAsBytes(), fakePng(20, 30));
  });

  test('同一截图连续导出不等待前一次写完时，按到达顺序串行，保留最后一次', () async {
    store.recordingEnabled = true;
    final first = store.record(
      captureId: 'a',
      png: fakePng(10, 20),
      capturedAt: now,
      now: now,
    );
    final second = store.record(
      captureId: 'a',
      png: fakePng(30, 40),
      capturedAt: now,
      now: now,
    );
    await Future.wait([first, second]);
    final records = store.list();
    expect(records, hasLength(1));
    expect((records.single.width, records.single.height), (30, 40));
    expect(File(records.single.path).readAsBytesSync(), fakePng(30, 40));
  });

  test('超过 100 条删除最早的记录及图片，超过 30 天的记录在下次写入时删除', () async {
    store.recordingEnabled = true;
    await store.record(
      captureId: 'old',
      png: fakePng(1, 1),
      capturedAt: now - 30 * day - 1,
      now: now - 30 * day,
    );
    final old = store.list().single;
    await store.record(
      captureId: 'edge',
      png: fakePng(1, 1),
      capturedAt: now - 30 * day,
      now: now - 30 * day,
    );
    await store.record(
      captureId: 'fresh',
      png: fakePng(1, 1),
      capturedAt: now,
      now: now,
    );
    final paths = store.list().map((r) => r.path).toList();
    expect(store.list().map((item) => item.capturedAt), [now, now - 30 * day]);
    expect(File(old.path).existsSync(), isFalse);
    for (var i = 0; i < 100; i++) {
      await store.record(
        captureId: 'n$i',
        png: fakePng(1, 1),
        capturedAt: now + i + 1,
        now: now + i + 1,
      );
    }
    final kept = store.list();
    expect(kept, hasLength(100));
    expect(kept.last.capturedAt, now + 1);
    expect(paths.any((path) => File(path).existsSync()), isFalse);
  });

  test('图片被移走时标记缺失仍可删除；清空删除全部历史图片', () async {
    store.recordingEnabled = true;
    await store.record(
      captureId: 'a',
      png: fakePng(1, 1),
      capturedAt: now,
      now: now,
    );
    await store.record(
      captureId: 'b',
      png: fakePng(1, 1),
      capturedAt: now + 1,
      now: now + 1,
    );
    final missing = store.list().last;
    File(missing.path).deleteSync();
    expect(store.list().last.exists, isFalse);
    await store.delete(missing.id);
    expect(store.list().single.capturedAt, now + 1);
    await store.clear();
    expect(store.list(), isEmpty);
    expect(store.directory.listSync().whereType<File>(), isEmpty);
  });

  test('拼接与拆分结果不受记录开关限制，按给定顺序从上到下排列且身份不重复', () async {
    await store.add([fakePng(1, 10), fakePng(2, 10), fakePng(3, 10)], now);
    expect([for (final record in store.list()) record.width], [1, 2, 3]);
    await store.add([fakePng(4, 10)], now);
    expect(store.list(), hasLength(4));
    expect(store.list().first.width, 4);
    expect(store.list().every((record) => record.exists), isTrue);

    await store.clear();
    store.recordingEnabled = true;
    for (var i = 0; i < 99; i++) {
      await store.record(
        captureId: 'old-$i',
        png: fakePng(100 + i, 1),
        capturedAt: now - 1000 + i,
        now: now,
      );
    }
    await store.add([fakePng(1, 1), fakePng(2, 1), fakePng(3, 1)], now);
    final widths = [for (final record in store.list()) record.width];
    expect(widths, hasLength(100));
    expect(widths.take(3), [1, 2, 3]);
    expect(widths, isNot(contains(100)));
    expect(widths, isNot(contains(101)));
    expect(widths.last, 102);
  });

  test('数据库只读导致新增或覆盖写入失败时不丢失原图也不残留临时文件，恢复可写后覆盖成功', () async {
    store.recordingEnabled = true;

    store.database.execute('PRAGMA query_only = ON');
    await expectLater(
      () => store.record(
        captureId: 'missing',
        png: fakePng(12, 24),
        capturedAt: now,
        now: now,
      ),
      throwsA(isA<SqliteException>()),
    );
    store.database.execute('PRAGMA query_only = OFF');
    expect(store.list(), isEmpty);
    expect(store.directory.listSync().whereType<File>(), isEmpty);

    await store.record(
      captureId: 'a',
      png: fakePng(10, 20),
      capturedAt: now,
      now: now,
    );
    store.database.execute('PRAGMA query_only = ON');
    await expectLater(
      () => store.record(
        captureId: 'a',
        png: fakePng(30, 40),
        capturedAt: now + 1,
        now: now + 1,
      ),
      throwsA(isA<SqliteException>()),
    );
    store.database.execute('PRAGMA query_only = OFF');

    final preserved = store.list();
    expect(preserved, hasLength(1));
    expect((preserved.single.width, preserved.single.height), (10, 20));
    expect(preserved.single.exists, isTrue);
    expect(File(preserved.single.path).readAsBytesSync(), fakePng(10, 20));
    expect(
      store.directory.listSync().map((file) => file.uri.pathSegments.last),
      [File(preserved.single.path).uri.pathSegments.last],
    );

    await store.record(
      captureId: 'a',
      png: fakePng(30, 40),
      capturedAt: now + 2,
      now: now + 2,
    );
    final updated = store.list();
    expect(updated, hasLength(1));
    expect((updated.single.width, updated.single.height), (30, 40));
    expect(updated.single.exists, isTrue);
    expect(updated.single.id, preserved.single.id);
    expect(updated.single.capturedAt, now);
    expect(updated.single.path, isNot(preserved.single.path));
    expect(File(preserved.single.path).existsSync(), isFalse);
    expect(File(updated.single.path).readAsBytesSync(), fakePng(30, 40));
    expect(
      store.directory.listSync().map((file) => file.uri.pathSegments.last),
      [File(updated.single.path).uri.pathSegments.last],
    );
  });

  test('同一截图更新在提交时违反延迟约束，旧记录和图片保持原样', () async {
    store.recordingEnabled = true;
    await store.record(
      captureId: 'commit',
      png: fakePng(10, 20),
      capturedAt: now,
      now: now,
    );
    final original = store.list().single;
    store.database.execute('''
PRAGMA foreign_keys = ON;
CREATE TABLE invalid_export (
  record_id INTEGER REFERENCES screenshot_history(id) DEFERRABLE INITIALLY DEFERRED
);
CREATE TRIGGER reject_export AFTER UPDATE ON screenshot_history BEGIN
  INSERT INTO invalid_export VALUES(-1);
END;
''');
    await expectLater(
      store.record(
        captureId: 'commit',
        png: fakePng(30, 40),
        capturedAt: now + 1,
        now: now + 1,
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(store.list().single.toMap(), original.toMap());
    expect(await File(original.path).readAsBytes(), fakePng(10, 20));
    expect(
      store.directory.listSync().map((file) => file.uri.pathSegments.last),
      [File(original.path).uri.pathSegments.last],
    );
    expect(store.database.autocommit, isTrue);
  });

  Future<Directory> blockDeletion(String path) async {
    await File(path).delete();
    final blocked = await Directory(path).create();
    await File('$path/child').writeAsString('保留');
    return blocked;
  }

  test('覆盖提交后旧图无法删除，新记录和界面仍指向新图', () async {
    store.recordingEnabled = true;
    await store.record(
      captureId: 'same',
      png: fakePng(1, 1),
      capturedAt: now,
      now: now,
    );
    final original = visible.single;
    await blockDeletion(original.path);
    await store.record(
      captureId: 'same',
      png: fakePng(2, 3),
      capturedAt: now + 1,
      now: now + 1,
    );
    expect(visible.single.id, original.id);
    expect(visible.single.capturedAt, now);
    expect(visible.single.path, isNot(original.path));
    expect(await File(visible.single.path).readAsBytes(), fakePng(2, 3));
    expect(visible.single.toMap(), store.list().single.toMap());
  });

  test('截图已提交后过期清理中途失败，已删除条目消失，新图及未清理记录可见', () async {
    await store.add([fakePng(2, 2), fakePng(1, 1)], now);
    final blocked = visible.first;
    await blockDeletion(blocked.path);
    store.recordingEnabled = true;
    final stamp = now + 30 * day + 1;
    await store.record(
      captureId: 'new',
      png: fakePng(3, 3),
      capturedAt: stamp,
      now: stamp,
    );
    expect(visible.map((item) => item.width), [3, 2]);
    expect(visible.last.id, blocked.id);
    expect(store.list().map((item) => item.width), [3, 2]);
  });

  test('拆分结果写入后旧图无法删除，保留拆分顺序和未清理的条目，下一次写入会重试', () async {
    await store.add([fakePng(2, 2), fakePng(1, 1)], now);
    final original = visible.first;
    final blocked = await blockDeletion(original.path);
    final stamp = now + 30 * day + 1;
    await store.add([fakePng(3, 3), fakePng(4, 4)], stamp);
    expect(visible.map((item) => item.width), [3, 4, 2]);
    expect(visible.last.id, original.id);
    expect(await File(visible.first.path).readAsBytes(), fakePng(3, 3));
    expect(await File(visible[1].path).readAsBytes(), fakePng(4, 4));
    await blocked.delete(recursive: true);
    await store.add([fakePng(5, 5)], stamp + 1);
    expect(visible.map((item) => item.width), [5, 3, 4]);
  });

  test('拼接结果提交后外键阻止清理过期记录，新图仍可见，真正的写入失败继续上报', () async {
    await store.add([fakePng(1, 1)], now);
    store.database.execute('''
PRAGMA foreign_keys = ON;
CREATE TABLE pinned(id INTEGER REFERENCES screenshot_history(id));
INSERT INTO pinned SELECT id FROM screenshot_history;
''');
    final stamp = now + 30 * day + 1;
    await store.add([fakePng(2, 2)], stamp);
    expect(visible.map((item) => item.width), [2, 1]);
    expect(await File(visible.first.path).readAsBytes(), fakePng(2, 2));
    store.database.execute('PRAGMA query_only = ON');
    await expectLater(
      store.add([fakePng(3, 3)], stamp + 1),
      throwsA(isA<SqliteException>()),
    );
    expect(store.list().map((item) => item.width), [2, 1]);
  });

  test('删除和清空报告无法删除的张数，清空继续删除其余图片与记录，失败项可重试', () async {
    await store.add([
      for (var width = 1; width <= 3; width++) fakePng(width, 1),
    ], now);
    final [first, removable, last] = visible;
    final blockedFirst = await blockDeletion(first.path);
    final blockedLast = await blockDeletion(last.path);

    Matcher deletionFailure(int count) => throwsA(
      isA<PlatformException>().having(
        (error) => error.message,
        '失败提示',
        '有 $count 张截图无法删除，请稍后重试。',
      ),
    );
    await expectLater(store.delete(first.id), deletionFailure(1));
    expect(store.list().map((item) => item.id), [
      first.id,
      removable.id,
      last.id,
    ]);
    await expectLater(store.clear(), deletionFailure(2));
    expect(store.list().map((item) => item.id), [first.id, last.id]);
    expect(visible.map((item) => item.id), [first.id, last.id]);
    expect(await File(removable.path).exists(), isFalse);
    for (final blocked in [blockedFirst, blockedLast]) {
      expect(await File('${blocked.path}/child').readAsString(), '保留');
      await blocked.delete(recursive: true);
    }
    await store.clear();
    expect(visible, isEmpty);
    expect(store.list(), isEmpty);
  });
}
