import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../../common/constants/speech.dart';
import '../../common/utils/date_text.dart';
import 'meeting.dart';

class MeetingStore {
  MeetingStore(this.database, this.directory, {this.onChanged}) {
    directory.createSync(recursive: true);
    database.execute('''
CREATE TABLE IF NOT EXISTS meetings (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  started INTEGER NOT NULL,
  duration INTEGER NOT NULL,
  source TEXT NOT NULL,
  engine TEXT NOT NULL,
  language TEXT NOT NULL,
  model TEXT NOT NULL,
  speakers_pending INTEGER NOT NULL,
  speaker_error TEXT,
  summary_pending INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS meeting_segments (
  meeting TEXT NOT NULL,
  source TEXT NOT NULL,
  start INTEGER NOT NULL,
  end INTEGER NOT NULL,
  text TEXT,
  error TEXT,
  speaker INTEGER,
  name TEXT,
  PRIMARY KEY(meeting, start, source)
);
CREATE INDEX IF NOT EXISTS meeting_incomplete ON meeting_segments(meeting, error)
WHERE text IS NULL;
CREATE INDEX IF NOT EXISTS meeting_speaker ON meeting_segments(meeting, speaker)
WHERE speaker IS NOT NULL;
CREATE INDEX IF NOT EXISTS meeting_names ON meeting_segments(meeting)
WHERE name IS NOT NULL;
CREATE TABLE IF NOT EXISTS meeting_summaries (
  meeting TEXT PRIMARY KEY,
  summary TEXT,
  error TEXT
);
''');
  }

  final Database database;
  final Directory directory;
  final void Function(String? id)? onChanged;

  String newId() =>
      database.select('SELECT lower(hex(randomblob(16))) AS id').single['id']
          as String;

  File audio(String id) => File('${directory.path}/$id.m4a');
  File temporary(String id) => File('${directory.path}/$id.part.m4a');

  void _write(String? id, void Function() change) {
    database.execute('BEGIN IMMEDIATE');
    try {
      change();
      database.execute('COMMIT');
    } catch (_) {
      if (!database.autocommit) database.execute('ROLLBACK');
      rethrow;
    }
    onChanged?.call(id);
  }

  static String _defaultTitle(int started) =>
      '录音 ${dateTimeText(DateTime.fromMillisecondsSinceEpoch(started))}';

  void save({
    required String id,
    required int started,
    required int duration,
    required MeetingSource source,
    required RecognitionOptions options,
    required List<TranscriptSegment> segments,
    required bool identifySpeakers,
    required bool autoSummary,
  }) {
    final target = audio(id);
    if (target.existsSync()) throw const FileSystemException('录音已存在。');
    final recorded = temporary(id);
    if (recorded.lengthSync() == 0 || duration <= 0) {
      recorded.deleteSync();
      throw const FileSystemException('没有录到音频。');
    }
    recorded.renameSync(target.path);
    try {
      _write(id, () {
        database.execute(
          '''
INSERT INTO meetings(id,title,started,duration,source,engine,language,model,speakers_pending,summary_pending)
VALUES(?,?,?,?,?,?,?,?,?,?)''',
          [
            id,
            _defaultTitle(started),
            started,
            duration,
            source.name,
            options.engine.name,
            options.language,
            options.model,
            identifySpeakers && segments.isNotEmpty,
            autoSummary && segments.isNotEmpty,
          ],
        );
        _insertSegments(id, segments);
      });
    } catch (_) {
      if (!contains(id)) target.deleteSync();
      rethrow;
    }
  }

  void _insertSegments(String id, List<TranscriptSegment> segments) {
    if (segments.isEmpty) return;
    final statement = database.prepare('''
INSERT INTO meeting_segments(meeting,source,start,end,text,error)
VALUES(?,?,?,?,?,?)''');
    try {
      for (final item in segments) {
        statement.execute([
          id,
          item.source.name,
          item.start,
          item.end,
          item.text,
          item.error,
        ]);
      }
    } finally {
      statement.close();
    }
  }

  bool contains(String id) =>
      database.select('SELECT 1 FROM meetings WHERE id=?', [id]).isNotEmpty;

  void transcribe(
    String id,
    RecognitionOptions options,
    List<TranscriptSegment> segments, {
    required bool identifySpeakers,
    required bool autoSummary,
  }) {
    _write(id, () {
      database.execute(
        '''
UPDATE meetings SET engine=?, language=?, model=?, speakers_pending=?, speaker_error=NULL,
  summary_pending=? AND NOT EXISTS(SELECT 1 FROM meeting_summaries WHERE meeting=? AND summary IS NOT NULL)
WHERE id=?''',
        [
          options.engine.name,
          options.language,
          options.model,
          identifySpeakers,
          autoSummary,
          id,
          id,
        ],
      );
      if (database.updatedRows == 0) throw StateError('录音不存在。');
      database.execute('DELETE FROM meeting_segments WHERE meeting=?', [id]);
      _insertSegments(id, segments);
    });
  }

  void updateSegment(String id, TranscriptSegment segment) {
    _write(id, () {
      database.execute(
        '''
UPDATE meeting_segments SET text=?, error=? WHERE meeting=? AND start=? AND source=?''',
        [segment.text, segment.error, id, segment.start, segment.source.name],
      );
    });
  }

  void requestSpeakers(String id) => _write(id, () {
    database.execute(
      'UPDATE meetings SET speakers_pending=1,speaker_error=NULL WHERE id=?',
      [id],
    );
  });

  void saveSpeakers(
    String id,
    Map<TranscriptSegment, int> labels, {
    String? error,
  }) {
    _write(id, () {
      if (labels.isNotEmpty) {
        final update = database.prepare(
          '''
UPDATE meeting_segments SET speaker=?, name=NULL WHERE meeting=? AND start=? AND source=?''',
        );
        try {
          for (final entry in labels.entries) {
            update.execute([
              entry.value,
              id,
              entry.key.start,
              entry.key.source.name,
            ]);
          }
        } finally {
          update.close();
        }
      }
      database.execute(
        'UPDATE meetings SET speakers_pending=0,speaker_error=? WHERE id=?',
        [error, id],
      );
    });
  }

  void requestSummary(String id) => _write(id, () {
    database.execute('UPDATE meetings SET summary_pending=1 WHERE id=?', [id]);
  });

  void saveSummary(String id, {String? text, String? title, String? error}) {
    _write(id, () {
      final meeting = database.select(
        'UPDATE meetings SET summary_pending=0 WHERE id=? RETURNING started,title',
        [id],
      ).firstOrNull;
      if (meeting == null) return;
      if (text != null &&
          title != null &&
          error == null &&
          meeting['title'] == _defaultTitle(meeting['started'] as int)) {
        database.execute('UPDATE meetings SET title=? WHERE id=?', [title, id]);
      }
      database.execute(
        '''
INSERT INTO meeting_summaries(meeting,summary,error) VALUES(?,?,?)
ON CONFLICT(meeting) DO UPDATE SET summary=coalesce(excluded.summary,summary), error=excluded.error''',
        [id, text, error],
      );
    });
  }

  void rename(String id, String value, {int? speaker, SoundSource? source}) {
    final name = value.trim();
    if (name.isEmpty) throw const FormatException('名称不能为空。');
    _write(id, () {
      if (speaker != null) {
        database.execute(
          'UPDATE meeting_segments SET name=? WHERE meeting=? AND speaker=?',
          [name, id, speaker],
        );
      } else if (source != null) {
        database.execute(
          'UPDATE meeting_segments SET name=? WHERE meeting=? AND speaker IS NULL AND source=?',
          [name, id, source.name],
        );
      } else {
        database.execute('UPDATE meetings SET title=? WHERE id=?', [name, id]);
      }
    });
  }

  static const _unfinished =
      '''(m.speakers_pending OR m.summary_pending OR EXISTS(
 SELECT 1 FROM meeting_segments WHERE meeting=m.id AND text IS NULL AND error IS NULL
))''';

  List<String> get unfinished => [
    for (final row in database.select(
      'SELECT id FROM meetings m WHERE $_unfinished ORDER BY started',
    ))
      row['id'] as String,
  ];

  static const _select = '''
SELECT m.*, s.summary, s.error AS summary_error,
 EXISTS(SELECT 1 FROM meeting_segments WHERE meeting=m.id) AS has_segments,
 (SELECT count(*) FROM meeting_segments WHERE meeting=m.id AND text IS NULL AND error IS NULL) AS pending,
 EXISTS(SELECT 1 FROM meeting_segments WHERE meeting=m.id AND text IS NULL AND error IS NOT NULL) AS failed,
 (SELECT max(speaker) FROM meeting_segments WHERE meeting=m.id AND speaker IS NOT NULL) AS speakers,
 EXISTS(SELECT 1 FROM meeting_segments WHERE meeting=m.id AND name IS NOT NULL) AS renamed
FROM meetings m LEFT JOIN meeting_summaries s ON s.meeting=m.id''';

  MeetingInfo _info(Row row) {
    final id = row['id'] as String;
    final source = MeetingSource.values.byName(row['source'] as String);
    final hasSegments = row['has_segments'] == 1;
    final pending = row['pending'] as int;
    var progress = hasSegments ? 100 : 0;
    if (pending > 0) {
      final total =
          database.select(
                'SELECT count(*) AS total FROM meeting_segments WHERE meeting=?',
                [id],
              ).single['total']
              as int;
      progress = (total - pending) * 100 ~/ total;
    }
    final speakers = row['speakers'] as int?;
    final status = switch (true) {
      _ when !hasSegments => MeetingStatus.audio,
      _ when pending > 0 => MeetingStatus.transcribing,
      _ when row['failed'] == 1 => MeetingStatus.failed,
      _ when row['speakers_pending'] == 1 => MeetingStatus.transcribing,
      _ when row['summary_pending'] == 1 => MeetingStatus.summarizing,
      _ when row['summary_error'] != null => MeetingStatus.summaryFailed,
      _ when row['summary'] != null => MeetingStatus.summarized,
      _ => MeetingStatus.transcribed,
    };
    String people;
    if (row['renamed'] != 0) {
      people = {
        for (final person in database.select(
          '''
SELECT source,speaker,name FROM meeting_segments WHERE meeting=? AND text<>''
GROUP BY source,speaker,name ORDER BY min(start),source''',
          [id],
        ))
          person['name'] ??
              (person['speaker'] == null
                  ? SoundSource.values.byName(person['source'] as String).person
                  : '说话人 ${person['speaker']}'),
      }.join(' / ');
    } else if (speakers != null) {
      people = '说话人 ${[for (int i = 1; i <= speakers; i++) i].join('、')}';
    } else {
      people = source.channels.map((channel) => channel.person).join(' / ');
    }
    return MeetingInfo(
      id: id,
      title: row['title'] as String,
      started: row['started'] as int,
      duration: row['duration'] as int,
      source: source,
      people: people,
      status: status,
      progress: progress,
    );
  }

  List<MeetingInfo> get recent => [
    for (final row in database.select(
      '$_select ORDER BY m.started DESC,m.id DESC LIMIT 2',
    ))
      _info(row),
  ];

  List<MeetingInfo> list([String query = '']) {
    final text = query.trim();
    return [
      for (final row in database.select(
        '''
$_select WHERE ?='' OR instr(lower(m.title),lower(?)) OR EXISTS(
 SELECT 1 FROM meeting_segments f WHERE f.meeting=m.id AND instr(lower(f.text),lower(?))
) ORDER BY m.started DESC,m.id DESC''',
        [text, text, text],
      ))
        _info(row),
    ];
  }

  Meeting? get(String id, {bool unfinishedOnly = false}) {
    final filter = unfinishedOnly ? ' AND $_unfinished' : '';
    final row = database.select('$_select WHERE m.id=?$filter', [
      id,
    ]).firstOrNull;
    if (row == null) return null;
    return Meeting(
      info: _info(row),
      path: audio(id).path,
      options: RecognitionOptions.fromMap(row),
      segments: [
        for (final segment in database.select(
          'SELECT * FROM meeting_segments WHERE meeting=? ORDER BY start,source',
          [id],
        ))
          TranscriptSegment.fromMap(segment),
      ],
      speakersPending: row['speakers_pending'] == 1,
      summaryPending: row['summary_pending'] == 1,
      speakerError: row['speaker_error'] as String?,
      summary: row['summary'] as String?,
      summaryError: row['summary_error'] as String?,
    );
  }

  ({int count, int bytes}) get usage {
    final ids = database.select('SELECT id FROM meetings');
    var bytes = 0;
    for (final row in ids) {
      final file = audio(row['id'] as String);
      if (file.existsSync()) bytes += file.lengthSync();
    }
    return (count: ids.length, bytes: bytes);
  }

  void delete([String? id]) {
    final removed = <File, File>{};
    try {
      _write(id, () {
        for (final row in database.select(
          'SELECT id FROM meetings WHERE ? IS NULL OR id=?',
          [id, id],
        )) {
          final key = row['id'] as String;
          final file = audio(key);
          if (file.existsSync()) {
            removed[file] = file.renameSync('${file.path}.deleting');
          }
          database.execute('DELETE FROM meeting_segments WHERE meeting=?', [
            key,
          ]);
          database.execute('DELETE FROM meeting_summaries WHERE meeting=?', [
            key,
          ]);
          database.execute('DELETE FROM meetings WHERE id=?', [key]);
        }
      });
    } catch (_) {
      for (final entry in removed.entries) {
        entry.value.renameSync(entry.key.path);
      }
      rethrow;
    }
    for (final file in removed.values) {
      file.deleteSync();
    }
  }
}
