import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../common/constants/speech.dart';
import '../common/constants/translation/network_limits.dart';
import '../common/preferences/service_config.dart';
import '../history/recordings/meeting.dart';
import '../translation/engine/translation_types.dart';
import '../translation/providers/translation_http.dart';

String speechError(Object error) => switch (error) {
  PlatformException(:final message?) => message,
  TranslationFailure(:final message) => message,
  FormatException(:final message) => message,
  FileSystemException(:final message) => message,
  StateError(:final message) => message,
  _ => error.toString(),
};

class OpenAITranscriber {
  OpenAITranscriber(this.service, this.credentials);

  final ServiceConfig service;
  final Future<Map<String, String>> Function(String id) credentials;

  static Uint8List _wave(Uint8List pcm) {
    final data = Uint8List(44 + pcm.length);
    final header = ByteData.sublistView(data);
    data.setRange(0, 4, ascii.encode('RIFF'));
    header.setUint32(4, pcm.length + 36, Endian.little);
    data.setRange(8, 16, ascii.encode('WAVEfmt '));
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, SpeechDefaults.inputRate, Endian.little);
    header.setUint32(28, SpeechDefaults.inputRate * 2, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    data.setRange(36, 40, ascii.encode('data'));
    header.setUint32(40, pcm.length, Endian.little);
    data.setRange(44, data.length, pcm);
    return data;
  }

  Future<String> transcribe(Uint8List pcm, RecognitionOptions options) async {
    service.validate();
    if (service.kind != 'openai') {
      throw const FormatException(SpeechDefaults.noOpenAI);
    }
    final token = await credentials(service.id);
    service.validateCredentials(token);
    final base = service.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final url = Uri.parse('$base/audio/transcriptions');
    final boundary = 'TranSnap${DateTime.now().microsecondsSinceEpoch}';
    final request = await translationHttpClient.postUrl(url);
    request.followRedirects = false;
    request.headers.contentType = ContentType(
      'multipart',
      'form-data',
      parameters: {'boundary': boundary},
    );
    final key = token['apiKey'] ?? '';
    if (key.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    }
    void field(String name, String value) {
      request.add(
        utf8.encode(
          '--$boundary\r\nContent-Disposition: form-data; name="$name"\r\n\r\n$value\r\n',
        ),
      );
    }

    final model = options.model.trim();
    field('model', model);
    field(
      model == SpeechDefaults.model ? 'languages[]' : 'language',
      options.language.split('-').first,
    );
    request.add(
      ascii.encode(
        '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="speech.wav"\r\nContent-Type: audio/wav\r\n\r\n',
      ),
    );
    request.add(_wave(pcm));
    request.add(ascii.encode('\r\n--$boundary--\r\n'));
    try {
      final response = await request.close().timeout(NetworkLimits.idleTimeout);
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(NetworkLimits.idleTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('OpenAI 转录失败（HTTP ${response.statusCode}）。');
      }
      final data = jsonDecode(body);
      if (data is! Map || data['text'] is! String) {
        throw const FormatException('服务未返回转写文字。');
      }
      return (data['text'] as String).trim();
    } on TimeoutException {
      request.abort();
      throw const FormatException('语音转录超时，请重试。');
    }
  }
}

typedef SpeechClip = ({TranscriptSegment segment, Uint8List pcm});

class UtteranceBuffer {
  UtteranceBuffer(this.source);

  static const _sampleRate = SpeechDefaults.inputRate;
  static const _frameSamples = _sampleRate ~/ 50;
  static const _pauseSamples = _sampleRate * 3 ~/ 5;
  static const _maxSamples = _sampleRate * 20;
  static const _voicePower = 180 * 180;

  final SoundSource source;
  final _samples = BytesBuilder(copy: false);
  int _offset = 0;
  int _silence = 0;
  int _length = 0;
  bool _spoken = false;

  Iterable<SpeechClip> add(Uint8List pcm) sync* {
    final data = ByteData.sublistView(pcm);
    for (var first = 0; first < pcm.length; first += _frameSamples * 2) {
      final end = min(first + _frameSamples * 2, pcm.length);
      var energy = 0;
      for (var i = first; i < end; i += 2) {
        final sample = data.getInt16(i, Endian.little);
        energy += sample * sample;
      }
      final count = (end - first) ~/ 2;
      final voice = energy > _voicePower * count;
      if (!_spoken && !voice) {
        _offset += count;
        continue;
      }
      _spoken = true;
      _silence = voice ? 0 : _silence + count;
      _length += count;
      _samples.add(Uint8List.sublistView(pcm, first, end));
      if (_length >= _maxSamples || _silence >= _pauseSamples) {
        yield finish()!;
      }
    }
  }

  SpeechClip? finish() {
    if (!_spoken) return null;
    final segment = TranscriptSegment(
      source: source,
      start: _offset * 1000 ~/ _sampleRate,
      end: (_offset + _length) * 1000 ~/ _sampleRate,
    );
    _offset += _length;
    _length = 0;
    _spoken = false;
    _silence = 0;
    return (segment: segment, pcm: _samples.takeBytes());
  }
}

typedef SpeakerInterval = ({
  SoundSource source,
  int start,
  int end,
  String speaker,
});

Map<TranscriptSegment, int> alignSpeakers(
  List<TranscriptSegment> transcript,
  List<SpeakerInterval> intervals,
) {
  final ordered = intervals.toList()
    ..sort((a, b) {
      final order = a.start.compareTo(b.start);
      return order == 0 ? a.source.index.compareTo(b.source.index) : order;
    });
  final order = <(SoundSource, String), int>{};
  final matches = <TranscriptSegment, (SoundSource, String)>{};
  for (final range in ordered) {
    order.putIfAbsent((range.source, range.speaker), () => order.length);
  }
  final cursors = <SoundSource, int>{};
  final bySource = {
    for (final source in SoundSource.values)
      source: ordered.where((r) => r.source == source).toList(),
  };
  final segments = transcript.where((item) => item.spoken).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  for (final item in segments) {
    final ranges = bySource[item.source]!;
    var index = cursors[item.source] ?? 0;
    while (index < ranges.length && ranges[index].end <= item.start) {
      index++;
    }
    cursors[item.source] = index;
    final duration = <String, int>{};
    for (; index < ranges.length && ranges[index].start < item.end; index++) {
      final range = ranges[index];
      final shared =
          min<int>(item.end, range.end) - max<int>(item.start, range.start);
      if (shared > 0) {
        duration[range.speaker] = (duration[range.speaker] ?? 0) + shared;
      }
    }
    if (duration.isEmpty) continue;
    final best = duration.entries.reduce((a, b) => a.value >= b.value ? a : b);
    matches[item] = (item.source, best.key);
  }
  final present = matches.values.toSet().toList()
    ..sort((a, b) => order[a]!.compareTo(order[b]!));
  final numbers = {for (final (index, key) in present.indexed) key: index + 1};
  return {
    for (final entry in matches.entries) entry.key: numbers[entry.value]!,
  };
}
