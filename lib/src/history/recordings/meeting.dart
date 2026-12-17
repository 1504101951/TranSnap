import '../../common/constants/speech.dart';
import '../../common/utils/date_text.dart';

String meetingTime(int milliseconds) {
  final duration = Duration(milliseconds: milliseconds);
  return '${padZero(duration.inMinutes)}:${padZero(duration.inSeconds % 60)}';
}

class RecognitionOptions {
  const RecognitionOptions(this.engine, this.language, this.model);

  factory RecognitionOptions.fromMap(Map map) => RecognitionOptions(
    SpeechEngine.values.byName(map['engine'] as String),
    map['language'] as String,
    map['model'] as String,
  );

  final SpeechEngine engine;
  final String language;
  final String model;

  Map<String, Object> toMap() => {
    'engine': engine.name,
    'language': language,
    'model': model,
  };
}

typedef SegmentKey = ({SoundSource source, int start});

class TranscriptSegment {
  const TranscriptSegment({
    required this.source,
    required this.start,
    required this.end,
    this.text,
    this.error,
    this.speaker,
    this.name,
  });

  factory TranscriptSegment.fromMap(Map row) => TranscriptSegment(
    source: SoundSource.values.byName(row['source'] as String),
    start: row['start'] as int,
    end: row['end'] as int,
    text: row['text'] as String?,
    error: row['error'] as String?,
    speaker: row['speaker'] as int?,
    name: row['name'] as String?,
  );

  final SoundSource source;
  final int start;
  final int end;
  final String? text;
  final String? error;
  final int? speaker;
  final String? name;

  SegmentKey get key => (source: source, start: start);
  bool get pending => text == null && error == null;
  bool get spoken => text != null && text!.isNotEmpty;
  String get person =>
      name ?? (speaker == null ? source.person : '说话人 $speaker');
  String get time => meetingTime(start);

  Map<String, Object> toMap() => {
    'source': source.name,
    'start': start,
    'end': end,
    'text': ?text,
    'error': ?error,
    'speaker': ?speaker,
    'name': ?name,
  };

  TranscriptSegment completed({String? text, String? error}) =>
      TranscriptSegment(
        source: source,
        start: start,
        end: end,
        text: text,
        error: error,
      );
}

class MeetingInfo {
  const MeetingInfo({
    required this.id,
    required this.title,
    required this.started,
    required this.duration,
    required this.source,
    required this.people,
    required this.status,
    required this.progress,
  });

  final String id;
  final String title;
  final int started;
  final int duration;
  final MeetingSource source;
  final String people;
  final MeetingStatus status;
  final int progress;

  factory MeetingInfo.fromMap(Map map) => MeetingInfo(
    id: map['id'] as String,
    title: map['title'] as String,
    started: map['started'] as int,
    duration: map['duration'] as int,
    source: MeetingSource.values.byName(map['source'] as String),
    people: map['people'] as String,
    status: MeetingStatus.values.byName(map['status'] as String),
    progress: map['progress'] as int,
  );

  Map<String, Object> toMap() => {
    'id': id,
    'title': title,
    'started': started,
    'duration': duration,
    'source': source.name,
    'people': people,
    'status': status.name,
    'progress': progress,
  };
}

class Meeting {
  Meeting({
    required this.info,
    required this.options,
    required this.path,
    required this.segments,
    required this.speakersPending,
    required this.summaryPending,
    this.speakerError,
    this.summary,
    this.summaryError,
  });

  final MeetingInfo info;
  final String path;
  final RecognitionOptions options;
  final List<TranscriptSegment> segments;
  final bool speakersPending;
  final bool summaryPending;
  final String? speakerError;
  final String? summary;
  final String? summaryError;

  bool get hasText => segments.any((item) => item.spoken);
  bool get transcribing => info.status == MeetingStatus.transcribing;
  bool get hasFailures => segments.any((item) => item.error != null);

  String transcript({bool markdown = false}) => [
    for (final item in segments)
      if (item.spoken)
        markdown
            ? '**${item.time} ${item.person}**  \n${item.text}'
            : '${item.time} ${item.person}  ${item.text}',
  ].join(markdown ? '\n\n' : '\n');

  factory Meeting.fromMap(Map map) => Meeting(
    info: MeetingInfo.fromMap(map),
    path: map['path'] as String,
    options: RecognitionOptions.fromMap(map),
    segments: [
      for (final row in map['segments'] as List)
        TranscriptSegment.fromMap(row as Map),
    ],
    speakersPending: map['speakersPending'] as bool,
    summaryPending: map['summaryPending'] as bool,
    speakerError: map['speakerError'] as String?,
    summary: map['summary'] as String?,
    summaryError: map['summaryError'] as String?,
  );

  Map<String, Object> toMap() => {
    ...info.toMap(),
    ...options.toMap(),
    'path': path,
    'segments': [for (final segment in segments) segment.toMap()],
    'speakersPending': speakersPending,
    'summaryPending': summaryPending,
    'speakerError': ?speakerError,
    'summary': ?summary,
    'summaryError': ?summaryError,
  };
}
