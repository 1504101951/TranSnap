import 'dart:math';

import 'package:flutter/services.dart';

import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/speech.dart';
import '../common/preferences/app_settings.dart';
import '../history/recordings/meeting.dart';
import '../history/recordings/meeting_store.dart';
import '../platform/settings_platform.dart';
import 'meeting_summary.dart';
import 'speech_models.dart';
import 'transcription.dart';

class MeetingJobs {
  MeetingJobs(this.store, this.models, this.settings, this.platform);

  static const _native = MethodChannel(ChannelNames.platform);
  final MeetingStore store;
  final Map<SpeechModel, SpeechModels> models;
  final AppSettings Function() settings;
  final SettingsPlatform platform;
  final _active = <String>{};
  bool closing = false;

  bool _current(String id) => !closing && _active.contains(id);
  bool get busy => _active.isNotEmpty;

  bool get identifiesSpeakers =>
      settings().speech.identifySpeakers &&
      models[SpeechModel.diarization]?.installed == true;

  Future<String> recognize(RecognitionOptions options, Uint8List pcm) async {
    if (pcm.isEmpty) return '';
    if (options.engine == SpeechEngine.openAI) {
      final config = settings().transcriptionService;
      if (config == null) throw const FormatException(SpeechDefaults.noOpenAI);
      return OpenAITranscriber(
        config,
        platform.readCredentials,
      ).transcribe(pcm, options);
    }
    final local = models[SpeechModel.local];
    if (options.engine == SpeechEngine.local && local?.installed != true) {
      throw const FormatException(SpeechDefaults.needsModel);
    }
    return (await _native.invokeMethod<String>(MethodNames.transcribeAudio, {
      ...options.toMap(),
      'pcm': pcm,
      'models': ?local?.directory.path,
    }))!.trim();
  }

  Future<Uint8List> _read(Meeting meeting, TranscriptSegment segment) async =>
      (await _native.invokeMethod<Uint8List>(MethodNames.readSpeechAudio, {
        'path': meeting.path,
        'channel': meeting.info.source.channels.indexOf(segment.source),
        'start': segment.start,
        'end': segment.end,
      }))!;

  Future<List<TranscriptSegment>> _scan(
    Meeting meeting,
    RecognitionOptions options,
  ) async {
    final result = <TranscriptSegment>[];
    for (final source in meeting.info.source.channels) {
      if (options.engine == SpeechEngine.local) {
        final model = models[SpeechModel.local];
        if (model == null || !model.installed) {
          throw const FormatException(SpeechDefaults.needsModel);
        }
        final ranges = await _native.invokeListMethod<Map>(
          MethodNames.scanSpeech,
          {
            'path': meeting.path,
            'channel': meeting.info.source.channels.indexOf(source),
            'models': model.directory.path,
          },
        );
        for (final range in ranges!) {
          result.add(
            TranscriptSegment(
              source: source,
              start: range['start'] as int,
              end: range['end'] as int,
            ),
          );
        }
        continue;
      }
      final buffer = UtteranceBuffer(source);
      const step = Duration(seconds: 20);
      for (
        var start = 0;
        start < meeting.info.duration;
        start += step.inMilliseconds
      ) {
        if (!_current(meeting.info.id)) return [];
        final span = TranscriptSegment(
          source: source,
          start: start,
          end: min(start + step.inMilliseconds, meeting.info.duration),
        );
        for (final clip in buffer.add(await _read(meeting, span))) {
          result.add(clip.segment);
        }
      }
      if (buffer.finish() case final remaining?) result.add(remaining.segment);
    }
    if (result.isEmpty) throw const FormatException('录音中未检测到人声。');
    return result..sort((a, b) => a.start.compareTo(b.start));
  }

  Future<void> _speakers(Meeting meeting) async {
    final id = meeting.info.id;
    try {
      final model = models[SpeechModel.diarization]!;
      if (!model.installed) throw const FormatException('请在设置中下载说话人区分模型。');
      final intervals = <SpeakerInterval>[];
      for (final (channel, source) in meeting.info.source.channels.indexed) {
        if (!_current(id)) return;
        if (!meeting.segments.any(
          (item) => item.source == source && item.spoken,
        )) {
          continue;
        }
        final output = await _native.invokeListMethod<Map>(
          MethodNames.identifySpeakers,
          {
            'path': meeting.path,
            'channel': channel,
            'models': model.directory.path,
          },
        );
        for (final range in output!) {
          intervals.add((
            source: source,
            start: range['start'] as int,
            end: range['end'] as int,
            speaker: range['speaker'].toString(),
          ));
        }
      }
      if (!_current(id)) return;
      final labels = alignSpeakers(meeting.segments, intervals);
      if (labels.isEmpty) throw const FormatException('没有可匹配的说话人片段。');
      store.saveSpeakers(id, labels);
    } catch (error) {
      if (_current(id)) store.saveSpeakers(id, {}, error: speechError(error));
    }
  }

  Future<void> run(
    String id, {
    RecognitionOptions? replacement,
    SegmentKey? retry,
    Map<SegmentKey, Future<TranscriptSegment>> pending = const {},
    bool speakers = false,
    bool summary = false,
  }) async {
    if (closing) return;
    if (!_active.add(id)) throw const FormatException('该录音正在处理中。');
    try {
      final requested =
          replacement != null || retry != null || speakers || summary;
      var meeting = store.get(id, unfinishedOnly: !requested);
      if (meeting == null) return;
      if (replacement != null) {
        final segments = await _scan(meeting, replacement);
        if (!_current(id)) return;
        final current = settings();
        store.transcribe(
          id,
          replacement,
          segments,
          identifySpeakers: identifiesSpeakers,
          autoSummary: current.autoSummarize,
        );
      }
      if (retry != null) {
        final part = meeting.segments.singleWhere(
          (part) => part.key == retry && part.error != null,
        );
        store.updateSegment(id, part.completed());
      }
      if (speakers) store.requestSpeakers(id);
      if (summary) store.requestSummary(id);
      if (requested) meeting = store.get(id)!;
      for (final segment in meeting.segments.where((item) => item.pending)) {
        if (!_current(id)) return;
        TranscriptSegment output;
        if (pending[segment.key] case final task?) {
          output = await task;
        } else {
          try {
            final pcm = await _read(meeting, segment);
            if (!_current(id)) return;
            final text = await recognize(meeting.options, pcm);
            output = segment.completed(text: text);
          } catch (error) {
            output = segment.completed(error: speechError(error));
          }
        }
        if (_current(id)) store.updateSegment(id, output);
      }
      if (!_current(id) ||
          (!meeting.speakersPending && !meeting.summaryPending)) {
        return;
      }
      meeting = store.get(id)!;
      if (!meeting.hasFailures && meeting.speakersPending) {
        await _speakers(meeting);
        if (!_current(id) || !meeting.summaryPending) return;
        meeting = store.get(id)!;
      }
      if (meeting.summaryPending && (summary || !meeting.hasFailures)) {
        try {
          final (:title, :text) = await generateMeetingSummary(
            meeting.transcript(),
            settings(),
            platform.readCredentials,
            () => _current(id),
          );
          if (_current(id)) store.saveSummary(id, text: text, title: title);
        } catch (error) {
          if (_current(id)) store.saveSummary(id, error: speechError(error));
        }
      }
    } finally {
      _active.remove(id);
    }
  }

  void remove(String? id) {
    if (id == null) {
      _active.clear();
    } else {
      _active.remove(id);
    }
    store.delete(id);
  }
}
