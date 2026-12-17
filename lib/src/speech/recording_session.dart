import 'dart:async';
import 'dart:io';

import '../common/constants/speech.dart';
import '../history/recordings/meeting.dart';
import '../history/recordings/meeting_store.dart';
import 'transcription.dart';

class RecordingSession {
  RecordingSession(this.store);

  final MeetingStore store;
  RecordingPhase _phase = RecordingPhase.idle;
  RecordingPhase get phase => _phase;
  bool get active => _phase != RecordingPhase.idle;
  bool get paused => _phase == RecordingPhase.paused;
  String? _id;
  String? get id => _id;
  late int _started;
  late MeetingSource _source;
  late RecognitionOptions _options;
  late bool _autoTranscribe;
  late bool _identifySpeakers;
  late bool _autoSummary;
  final _segments = <TranscriptSegment>[];
  final _pending = <SegmentKey, Future<TranscriptSegment>>{};

  String prepare({
    required MeetingSource source,
    required RecognitionOptions options,
    required bool autoTranscribe,
    required bool identifySpeakers,
    required bool autoSummary,
  }) {
    if (active) throw StateError('录音已经开始。');
    _source = source;
    _options = options;
    _autoTranscribe = autoTranscribe;
    _autoSummary = autoSummary;
    _identifySpeakers = identifySpeakers;
    _phase = RecordingPhase.starting;
    return _id = store.newId();
  }

  void started(int milliseconds) {
    if (_phase != RecordingPhase.starting) throw StateError('录音尚未准备。');
    _started = milliseconds;
    _phase = RecordingPhase.recording;
  }

  void setPaused(bool value) {
    if (_phase != RecordingPhase.recording && !paused) {
      throw StateError('录音未开始。');
    }
    _phase = value ? RecordingPhase.paused : RecordingPhase.recording;
  }

  void add(SpeechClip clip, Future<String> Function() recognize) {
    if (!_autoTranscribe || !active) return;
    final current = _id;
    final index = _segments.length;
    final entry = clip.segment;
    _segments.add(entry);
    if (_phase == RecordingPhase.finishing ||
        _pending.length >= _source.channels.length) {
      return;
    }
    Future<TranscriptSegment> run() async {
      try {
        return entry.completed(text: await recognize());
      } catch (error) {
        return entry.completed(error: speechError(error));
      }
    }

    final task = _pending[entry.key] = run();
    unawaited(
      task.then((output) {
        if (_id != current) return;
        _segments[index] = output;
        _pending.remove(entry.key);
      }),
    );
  }

  void finish() {
    if (_phase != RecordingPhase.recording && !paused) {
      throw StateError('没有进行中的录音。');
    }
    _phase = RecordingPhase.finishing;
  }

  Map<SegmentKey, Future<TranscriptSegment>> save(int duration) {
    if (_phase != RecordingPhase.finishing) throw StateError('录音尚未结束。');
    final key = _id!;
    try {
      store.save(
        id: key,
        started: _started,
        duration: duration,
        source: _source,
        options: _options,
        segments: _segments,
        identifySpeakers: _identifySpeakers,
        autoSummary: _autoSummary,
      );
      return Map.of(_pending);
    } finally {
      _reset();
    }
  }

  void discard() {
    if (!active) return;
    final File file = store.temporary(_id!);
    if (file.existsSync()) file.deleteSync();
    _reset();
  }

  void _reset() {
    _phase = RecordingPhase.idle;
    _id = null;
    _segments.clear();
    _pending.clear();
  }
}
