import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../common/constants/protocol/error_codes.dart';
import '../../common/constants/protocol/method_names.dart';

class ScreenshotRecord {
  const ScreenshotRecord({
    required this.id,
    required this.path,
    required this.width,
    required this.height,
    required this.capturedAt,
    required this.exists,
  });

  factory ScreenshotRecord.fromMap(Map<Object?, Object?> map) =>
      ScreenshotRecord(
        id: map['id'] as int,
        path: map['path'] as String,
        width: map['width'] as int,
        height: map['height'] as int,
        capturedAt: map['capturedAt'] as int,
        exists: map['exists'] as bool,
      );

  final int id;
  final String path;
  final int width;
  final int height;
  final int capturedAt;
  final bool exists;

  Map<String, Object> toMap() => {
    'id': id,
    'path': path,
    'width': width,
    'height': height,
    'capturedAt': capturedAt,
    'exists': exists,
  };
}

class ScreenshotHistoryStore {
  ScreenshotHistoryStore(this.database, this.directory, {this.onChanged}) {
    database.execute('''
CREATE TABLE IF NOT EXISTS screenshot_history (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  capture_id TEXT NOT NULL UNIQUE,
  file_name TEXT NOT NULL,
  width INTEGER NOT NULL,
  height INTEGER NOT NULL,
  captured_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS history_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
''');
    database.execute('''
INSERT INTO history_meta(key, value) VALUES('screenshotRecording', '1')
ON CONFLICT(key) DO NOTHING
''');
  }

  static const maxEntries = 100;

  static const retention = Duration(days: 30);

  final Database database;
  final Directory directory;

  int _composed = 0;

  final void Function()? onChanged;

  Future<void> _changes = Future<void>.value();

  bool _recordsChanged = false;

  Future<void> _serial(Future<void> Function() change) {
    final next = _changes.then((_) async {
      try {
        await change();
      } finally {
        if (_recordsChanged) {
          _recordsChanged = false;
          onChanged?.call();
        }
      }
    });
    _changes = next.catchError((_) {});
    return next;
  }

  bool get recordingEnabled =>
      database
          .select(
            "SELECT value FROM history_meta WHERE key = 'screenshotRecording'",
          )
          .first['value'] ==
      '1';

  set recordingEnabled(bool value) {
    database.execute(
      "UPDATE history_meta SET value = ?1 WHERE key = 'screenshotRecording' AND value != ?1",
      [value ? '1' : '0'],
    );
    if (database.updatedRows > 0) onChanged?.call();
  }

  Future<void> record({
    required String captureId,
    required Uint8List png,
    required int capturedAt,
    required int now,
  }) => _serial(() async {
    if (!recordingEnabled) return;
    await _write(captureId, png, capturedAt);
    await _prune(now);
  });

  Future<void> add(List<Uint8List> images, int now) => _serial(() async {
    for (final png in images.reversed) {
      _composed += 1;
      await _write('composed-$now-$_composed', png, now);
    }
    await _prune(now);
  });

  Future<void> _write(String captureId, Uint8List png, int capturedAt) async {
    final (width, height) = pngSize(png);
    await directory.create(recursive: true);
    final names = database
        .select(
          '''SELECT lower(hex(randomblob(16))) AS name,
         (SELECT file_name FROM screenshot_history WHERE capture_id = ?) AS previous''',
          [captureId],
        )
        .single;
    final previous = names['previous'] as String?;
    final fileName = "${names['name']}.png";
    final image = await File('${directory.path}/$fileName')
        .create(exclusive: true);
    try {
      await image.writeAsBytes(png, flush: true);
      database.execute(
        '''INSERT INTO screenshot_history(capture_id, file_name, width, height, captured_at) VALUES (?, ?, ?, ?, ?)
           ON CONFLICT(capture_id) DO UPDATE SET file_name = excluded.file_name,
           width = excluded.width, height = excluded.height''',
        [captureId, fileName, width, height, capturedAt],
      );
    } catch (_) {
      try {
        await image.delete();
      } on FileSystemException catch (error) {
        debugPrint('清理未入库的截图失败：$error');
      }
      rethrow;
    }
    _recordsChanged = true;
    if (previous == null) return;
    try {
      await _deleteFile(previous);
    } on FileSystemException catch (error) {
      debugPrint('清理旧截图失败：$error');
    }
  }

  Future<void> _deleteFile(String name) async {
    try {
      await File('${directory.path}/$name').delete();
    } on PathNotFoundException {
      return;
    }
  }

  List<ScreenshotRecord> list() => [
    for (final row in database.select(
      'SELECT id, file_name, width, height, captured_at FROM screenshot_history ORDER BY captured_at DESC, id DESC',
    ))
      ScreenshotRecord(
        id: row['id'] as int,
        path: '${directory.path}/${row['file_name']}',
        width: row['width'] as int,
        height: row['height'] as int,
        capturedAt: row['captured_at'] as int,
        exists: File('${directory.path}/${row['file_name']}').existsSync(),
      ),
  ];

  Future<void> delete(int id) => _serial(() async {
    await _remove(
      database.select(
        'SELECT id, file_name FROM screenshot_history WHERE id = ?',
        [id],
      ),
    );
  });

  Future<void> clear() => _serial(() async {
    await _remove(
      database.select('SELECT id, file_name FROM screenshot_history'),
    );
  });

  Future<void> _prune(int now) async {
    try {
      await _remove(
        database.select(
          '''SELECT id, file_name FROM screenshot_history
             WHERE captured_at < ? OR id NOT IN (
               SELECT id FROM screenshot_history ORDER BY captured_at DESC, id DESC LIMIT ?
             )''',
          [now - retention.inMilliseconds, maxEntries],
        ),
        stopOnFileError: true,
      );
    } on FileSystemException catch (error) {
      debugPrint('清理截图历史文件失败：$error');
    } on SqliteException catch (error) {
      debugPrint('清理截图历史记录失败：${error.message}');
    }
  }

  Future<void> _remove(ResultSet rows, {bool stopOnFileError = false}) async {
    var failures = 0;
    for (final row in rows) {
      try {
        await _deleteFile(row['file_name'] as String);
      } on FileSystemException {
        if (stopOnFileError) rethrow;
        failures++;
        continue;
      }
      database.execute('DELETE FROM screenshot_history WHERE id = ?', [
        row['id'],
      ]);
      if (database.updatedRows > 0) _recordsChanged = true;
    }
    if (failures > 0) {
      throw PlatformException(
        code: ErrorCodes.screenshotDeleteFailed,
        message: '有 $failures 张截图无法删除，请稍后重试。',
      );
    }
  }

  static (int, int) pngSize(Uint8List png) {
    if (png.length < 24) throw const FormatException('PNG 数据不完整');
    final data = ByteData.sublistView(png);
    return (data.getUint32(16), data.getUint32(20));
  }
}

Future<Object?> handleScreenshotHistoryRequest(
  ScreenshotHistoryStore store,
  MethodCall call,
  int now,
) async {
  final map = Map<Object?, Object?>.from(call.arguments as Map? ?? const {});
  switch (call.method) {
    case MethodNames.recordScreenshotHistory:
      await store.record(
        captureId: map['id'] as String,
        png: map['bytes'] as Uint8List,
        capturedAt: map['capturedAt'] as int,
        now: now,
      );
      return null;
    case DartEngineMethodNames.screenshotHistoryList:
      return [for (final record in store.list()) record.toMap()];
    case DartEngineMethodNames.deleteScreenshotHistory:
      await store.delete(map['id'] as int);
      return null;
    case DartEngineMethodNames.clearScreenshotHistory:
      await store.clear();
      return null;
    case MethodNames.screenshotHistoryRecording:
      return store.recordingEnabled;
    case DartEngineMethodNames.setScreenshotHistoryRecording:
      store.recordingEnabled = map['enabled'] == true;
      return null;
    case DartEngineMethodNames.addScreenshotHistory:
      await store.add([
        for (final png in map['images'] as List) png as Uint8List,
      ], now);
      return null;
    default:
      throw MissingPluginException('未知截图历史操作：${call.method}');
  }
}
