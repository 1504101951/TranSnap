import 'dart:async';
import 'dart:ui' show Rect;

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';

import '../../common/constants/translation/live_region.dart';
import '../../common/constants/translation/text_limits.dart';
import '../../common/preferences/app_settings.dart';
import '../../common/utils/han.dart';
import '../language/foreign_terms.dart';
import '../language/readings.dart';
import '../../common/preferences/language_direction.dart';
import 'live_block_cache.dart';
import '../providers/translation_http.dart';
import '../engine/translation_types.dart';

abstract final class LiveRegionSchedule {
  static const streamPublishInterval = Duration(milliseconds: 100);
  static const candidateCoalescingDelay = Duration(milliseconds: 200);
  static const requestStartInterval = Duration(milliseconds: 500);
  static const maxInflightBatches = 3;
  static const shortLatinWords = 3;
  static const cacheBudgetBytes = 100 * 1024 * 1024;
  static const transientRetryLimit = 3;
  static const rateLimitBackoff = [
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
  ];
  static const maxRetryAfter = Duration(seconds: 60);
}

abstract class LiveRegionClock {
  DateTime now();

  void schedule(Duration delay, void Function() fire);

  void cancelSchedule();
}

final class SystemLiveRegionClock implements LiveRegionClock {
  final Stopwatch _watch = Stopwatch()..start();
  Timer? _timer;

  @override
  DateTime now() =>
      DateTime.fromMillisecondsSinceEpoch(_watch.elapsedMilliseconds);

  @override
  void schedule(Duration delay, void Function() fire) {
    _timer?.cancel();
    _timer = Timer(delay, fire);
  }

  @override
  void cancelSchedule() {
    _timer?.cancel();
    _timer = null;
  }
}

class LiveTextSegment {
  const LiveTextSegment({
    required this.start,
    required this.end,
    required this.rect,
  });

  factory LiveTextSegment.fromMap(Map<Object?, Object?> map) => LiveTextSegment(
    start: map['start'] as int,
    end: map['end'] as int,
    rect: Rect.fromLTWH(
      map['x'] as double,
      map['y'] as double,
      map['width'] as double,
      map['height'] as double,
    ),
  );

  final int start;
  final int end;
  final Rect rect;
}

class LiveTextBlock {
  const LiveTextBlock({
    required this.text,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.segments = const [],
  });

  factory LiveTextBlock.fromMap(Map<Object?, Object?> map) => LiveTextBlock(
    text: map['text'] as String,
    x: map['x'] as double,
    y: map['y'] as double,
    width: map['width'] as double,
    height: map['height'] as double,
    segments: [
      for (final item in map['segments'] as List)
        LiveTextSegment.fromMap(item as Map),
    ],
  );

  final String text;
  final double x;
  final double y;
  final double width;
  final double height;
  final List<LiveTextSegment> segments;

  bool get placeable => width > 0 && height > 0;
}

class LiveOcrSample {
  const LiveOcrSample({
    required this.generation,
    this.failure,
    this.blocks = const [],
  });

  final int generation;
  final String? failure;
  final List<LiveTextBlock> blocks;
}

class LiveRegionView {
  const LiveRegionView({
    required this.generation,
    required this.phase,
    required this.status,
    this.failed = false,
    this.overlays = const [],
    this.metrics = const [],
  });

  static const idle = LiveRegionView(
    generation: 0,
    phase: LiveRegionPhase.idle,
    status: '',
  );

  final int generation;
  final LiveRegionPhase phase;
  final String status;

  final bool failed;

  final List<Map<String, Object>> overlays;

  final List<Map<String, Object>> metrics;

  Map<String, Object?> toMap() => {
    'generation': generation,
    'phase': phase.name,
    'status': status,
    'failed': failed,
    'overlays': overlays,
    'metrics': metrics,
  };
}

class ParagraphResult {
  const ParagraphResult(
    this.texts, {
    this.alreadyTarget = false,
    this.terms = const {},
  });

  final List<String> texts;
  final bool alreadyTarget;
  final Map<int, List<List<int>>> terms;
}

class _Paragraph {
  _Paragraph(this.text, this.observedAt, {required this.immediate});

  final String text;
  final DateTime observedAt;
  final bool immediate;
  var places = <LiveTextBlock>[];

  var shown = '';

  var done = false;
  var sameLanguage = false;

  var alone = false;
  var term = false;

  String? fallbackLanguage;

  List<ForeignSpan>? spans;
}

class _Batch {
  _Batch(
    this.texts,
    this.keys,
    this.startedAt,
    this.wait, {
    this.screenLanguage,
  }) : partial = [for (final _ in texts) StringBuffer()];

  final List<String> texts;
  final List<String> keys;
  final List<StringBuffer> partial;
  final DateTime startedAt;
  final Duration wait;
  final String? screenLanguage;

  DateTime? firstAt;
  String? source;
  StreamSubscription<BatchTranslationEvent>? subscription;
  var cancelled = false;
}

class LiveRegionSession {
  LiveRegionSession({
    required this.providerFor,
    required this.detectLanguage,
    required this.clock,
    this.onView,
    this.inputLimit = TextLimits.translationInput,
  });

  final BatchTranslationProvider Function(AppSettings settings) providerFor;
  final Future<String?> Function(String text) detectLanguage;
  final LiveRegionClock clock;
  final void Function(LiveRegionView view)? onView;
  final int inputLimit;

  LiveRegionView view = LiveRegionView.idle;

  final _cache = LiveBlockCache(
    budgetBytes: LiveRegionSchedule.cacheBudgetBytes,
  );
  final _inflight = <_Batch>[];
  var _metrics = <Map<String, Object>>[];
  var _paragraphs = <String, _Paragraph>{};
  var _generation = 0;
  var _phase = LiveRegionPhase.idle;
  var _notice = '';
  String? _halt;
  String? _lastError;
  AppSettings? _latestSettings;
  var _firstNonEmpty = true;

  LiveRegionView? _sent;

  Timer? _streamTimer;
  var _streamPending = false;
  DateTime? _lastBatchStart;

  DateTime? _rateLimitedUntil;
  var _rateLimitStreak = 0;
  var _epoch = 0;
  var _pending = 0;
  Completer<void>? _textCompletion;
  var _textTerms = false;
  Readings? _readings;
  final List<Completer<void>> _waiters = [];

  void start(AppSettings settings, int generation) {
    if (generation <= _generation && _phase != LiveRegionPhase.idle) return;
    _epoch += 1;
    _pending = 0;
    for (final waiter in List<Completer<void>>.of(_waiters)) {
      if (!waiter.isCompleted) waiter.complete();
    }
    _waiters.clear();
    _release();
    _generation = generation;
    _phase = LiveRegionPhase.running;
    _latestSettings = settings;
    _paragraphs = {};
    _sent = null;
    _firstNonEmpty = true;
    _lastBatchStart = null;
    _rateLimitedUntil = null;
    _rateLimitStreak = 0;
    _halt = null;
    _lastError = null;
    _notice = '正在识别';
    _publish();
  }

  void pause(int generation) {
    if (_phase != LiveRegionPhase.running || generation <= _generation) return;
    _generation = generation;
    clock.cancelSchedule();
    _phase = LiveRegionPhase.paused;
    _cancelAll();
    _publish();
  }

  void resume(int generation) {
    if (_phase != LiveRegionPhase.paused || generation <= _generation) return;
    _generation = generation;
    _phase = LiveRegionPhase.running;
    _publish();
    if (_textCompletion != null) _evaluate();
  }

  void end(int generation) {
    if (_phase == LiveRegionPhase.idle ||
        _phase == LiveRegionPhase.discarded ||
        generation <= _generation) {
      return;
    }
    _generation = generation;
    _phase = LiveRegionPhase.ended;
    _release();
    _publish();
  }

  void discard(int generation) {
    if (generation <= _generation && _phase != LiveRegionPhase.idle) return;
    _generation = generation;
    _phase = LiveRegionPhase.discarded;
    _paragraphs = {};
    _notice = '';
    _halt = null;
    _lastError = null;
    _release();
    _publish();
  }

  void captureUnavailable(int generation, String message) {
    if (_phase != LiveRegionPhase.running && _phase != LiveRegionPhase.paused) {
      return;
    }
    if (generation <= _generation) return;
    _generation = generation;
    _phase = LiveRegionPhase.ended;
    _paragraphs = {};
    _notice = message;
    _halt = null;
    _lastError = null;
    _release();
    _publish();
  }

  void noteSettings(AppSettings settings) {
    _latestSettings = settings;
    for (final paragraph in _paragraphs.values) {
      if (paragraph.spans == null) continue;
      paragraph.spans = null;
      _spans(paragraph);
    }
  }

  Future<ParagraphResult> translateParagraphs(
    List<String> texts, {
    bool terms = false,
  }) async {
    if (_phase != LiveRegionPhase.running || _textCompletion != null) {
      throw StateError('翻译会话未就绪');
    }
    final completion = _textCompletion = Completer<void>();
    _textTerms = terms;
    final settings = _latestSettings!;
    final now = clock.now();
    _halt = null;
    _lastError = null;
    _cache.clear();
    _paragraphs = {
      for (final text in texts)
        if (_meaningful.hasMatch(text))
          text: _appear(text, now, settings, immediate: true),
    };
    _evaluate();
    try {
      await completion.future;
      final matches = <int, List<List<int>>>{};
      final translated = [
        for (final (index, text) in texts.indexed)
          switch (_paragraphs[text]) {
            _Paragraph(done: true, :final shown)
                when !terms || shown.trim() != text.trim() =>
              shown,
            _Paragraph(done: true) => _replaceTerms(
              _paragraphs[text]!,
              matches[index] = [],
            ),
            _ => text,
          },
      ];
      matches.removeWhere((_, spans) => spans.isEmpty);
      final body = _paragraphs.values.where((paragraph) => !paragraph.term);
      return ParagraphResult(
        translated,
        alreadyTarget:
            body.isNotEmpty &&
            matches.isEmpty &&
            body.every((paragraph) => paragraph.sameLanguage),
        terms: matches,
      );
    } finally {
      if (_textCompletion == completion) {
        _textCompletion = null;
        _textTerms = false;
      }
    }
  }

  List<ForeignSpan> _spans(_Paragraph paragraph) {
    final settings = _latestSettings!;
    return paragraph.spans ??= ForeignTerms.spans(
      paragraph.text,
      settings.direction.primaryCode,
      glossary: settings.glossary,
      readings: _readings,
    );
  }

  String _termText(ForeignSpan span) {
    if (span.fixed case final fixed?) return fixed;
    final entry = _paragraphs[span.text];
    final text = entry != null && entry.done ? entry.shown.trim() : '';
    return text == span.text ? '' : text;
  }

  String _replaceTerms(_Paragraph paragraph, List<List<int>> matches) {
    final text = paragraph.text;
    final output = StringBuffer();
    var end = 0;
    for (final span in _spans(paragraph)) {
      final translation = _termText(span);
      if (translation.isEmpty) continue;
      output.write(text.substring(end, span.start));
      final start = output.length;
      output.write(translation);
      matches.add([span.start, span.end, start, output.length]);
      end = span.end;
    }
    output.write(text.substring(end));
    return output.toString();
  }

  void _finishText() {
    final completion = _textCompletion;
    if (completion == null || completion.isCompleted || _inflight.isNotEmpty) {
      return;
    }
    final paragraphs = _paragraphs.values;
    final settings = _latestSettings!;
    if (paragraphs.every(
          (paragraph) =>
              paragraph.done ||
              (paragraph.term &&
                  _cache.rejected(_key(settings, paragraph.text))),
        ) ||
        (_halt == null &&
            paragraphs.any(
              (paragraph) => paragraph.done && !paragraph.sameLanguage,
            ))) {
      completion.complete();
    } else {
      completion.completeError(
        TranslationFailure(_halt ?? _lastError ?? incompleteTranslationMessage),
      );
    }
  }

  Future<void> onOcr(LiveOcrSample sample) async {
    _applyOcr(sample);
    await settle();
  }

  Future<void> settle() {
    if (_pending == 0) return Future<void>.value();
    final waiter = Completer<void>();
    _waiters.add(waiter);
    return waiter.future;
  }

  void _applyOcr(LiveOcrSample sample) {
    if (sample.generation != _generation || _phase != LiveRegionPhase.running) {
      return;
    }
    if (sample.failure != null) {
      _clearScreen(sample.failure!);
      return;
    }
    final blocks = [
      for (final block in sample.blocks)
        if (_meaningful.hasMatch(block.text)) block,
    ];
    if (blocks.isEmpty) {
      _clearScreen('未识别到文字');
      return;
    }
    final now = clock.now();
    final immediate = _firstNonEmpty;
    _firstNonEmpty = false;
    final settings = _latestSettings!;
    final next = <String, _Paragraph>{};
    for (final block in blocks) {
      var paragraph = next[block.text];
      if (paragraph == null) {
        paragraph =
            _paragraphs[block.text] ??
            _appear(block.text, now, settings, immediate: immediate);
        paragraph.places = [];
        next[block.text] = paragraph;
      }
      paragraph.places.add(block);
    }
    _attachTerms(next, settings, now);
    _paragraphs = next;
    for (final batch in List<_Batch>.of(_inflight)) {
      if (!batch.texts.any(next.containsKey)) _cancel(batch);
    }
    _publish();
    _evaluate();
  }

  _Paragraph _appear(
    String text,
    DateTime now,
    AppSettings settings, {
    required bool immediate,
  }) {
    final paragraph = _Paragraph(text, now, immediate: immediate);
    final hit = _cache.translation(_key(settings, text));
    if (hit != null) {
      paragraph
        ..shown = hit
        ..done = true;
    }
    return paragraph;
  }

  void _attachTerms(
    Map<String, _Paragraph> paragraphs,
    AppSettings settings,
    DateTime now,
  ) {
    for (final paragraph in List<_Paragraph>.of(paragraphs.values)) {
      if ((paragraph.places.isEmpty && !_textTerms) ||
          !paragraph.done ||
          paragraph.shown.trim() != paragraph.text.trim()) {
        continue;
      }
      for (final span in _spans(paragraph)) {
        final term = span.text;
        if (span.fixed != null || paragraphs.containsKey(term)) continue;
        paragraphs[term] =
            (_paragraphs[term] ?? _appear(term, now, settings, immediate: true))
              ..places = []
              ..term = true;
      }
    }
  }

  Iterable<Map<String, Object>> _termPlates(_Paragraph paragraph) sync* {
    for (final place in paragraph.places) {
      for (final span in _spans(paragraph)) {
        final text = _termText(span);
        if (text.isEmpty) continue;
        final lines = <Rect>[];
        for (final segment in place.segments) {
          if (segment.start >= span.end || segment.end <= span.start) continue;
          final rect = segment.rect;
          if (lines.isNotEmpty &&
              lines.last.top < rect.center.dy &&
              rect.center.dy < lines.last.bottom) {
            lines.last = lines.last.expandToInclude(rect);
          } else {
            lines.add(rect);
          }
        }
        lines.removeWhere((rect) => rect.isEmpty);
        final parts = _divide(text, [for (final rect in lines) rect.width]);
        for (final (index, rect) in lines.indexed) {
          yield {
            'text': parts[index],
            'x': rect.left,
            'y': rect.top,
            'width': rect.width,
            'height': rect.height,
          };
        }
      }
    }
  }

  List<String> _divide(String text, List<double> widths) {
    if (widths.length < 2) return [text];
    final units = text.contains(' ')
        ? [for (final word in text.split(' ')) '$word ']
        : text.characters.toList();
    final parts = <String>[];
    var remaining = units;
    for (final (index, width) in widths.indexed) {
      final rest = widths.skip(index).reduce((a, b) => a + b);
      final length = remaining.join().length * width / rest;
      var count = 0;
      var used = 0;
      while (count < remaining.length &&
          (index == widths.length - 1 ||
              used + remaining[count].length / 2 <= length)) {
        used += remaining[count++].length;
      }
      parts.add(remaining.take(count).join().trim());
      remaining = remaining.sublist(count);
    }
    return parts;
  }

  void _clearScreen(String notice) {
    _paragraphs = {};
    _notice = notice;
    clock.cancelSchedule();
    _cancelAll();
    _publish();
  }

  void _evaluate() {
    if (_phase != LiveRegionPhase.running || _halt != null) {
      clock.cancelSchedule();
      if (_phase == LiveRegionPhase.running) _finishText();
      return;
    }
    final settings = _latestSettings!;
    final now = clock.now();
    final ready = <_Paragraph>[];
    DateTime? nextDue;
    var rejected = false;
    for (final paragraph in _paragraphs.values) {
      if (paragraph.done || _sending(paragraph.text)) continue;
      final key = _key(settings, paragraph.text);
      if (_blocked(key)) continue;
      if (paragraph.text.characters.length > inputLimit) {
        _cache.reject(key);
        _lastError = '文字超过 50,000 个字符，未发送翻译请求。';
        rejected = true;
        continue;
      }
      final due = paragraph.immediate
          ? paragraph.observedAt
          : paragraph.observedAt.add(
              LiveRegionSchedule.candidateCoalescingDelay,
            );
      if (now.isBefore(due)) {
        if (nextDue == null || due.isBefore(nextDue)) nextDue = due;
        continue;
      }
      ready.add(paragraph);
    }
    if (rejected) _publish();
    if (ready.isEmpty) {
      if (nextDue == null) {
        clock.cancelSchedule();
        _finishText();
      } else {
        clock.schedule(nextDue.difference(now), _evaluate);
      }
      return;
    }
    final parallel = providerFor(settings).allowsParallelBatches;
    final limit = parallel ? LiveRegionSchedule.maxInflightBatches : 1;
    if (_inflight.length >= limit) {
      clock.cancelSchedule();
      return;
    }
    final limitedUntil = _rateLimitedUntil;
    if (limitedUntil != null && now.isBefore(limitedUntil)) {
      clock.schedule(limitedUntil.difference(now), _evaluate);
      return;
    }
    final lastStart = _lastBatchStart;
    if (parallel && lastStart != null) {
      final allowed = lastStart.add(LiveRegionSchedule.requestStartInterval);
      if (now.isBefore(allowed)) {
        clock.schedule(allowed.difference(now), _evaluate);
        return;
      }
    }
    final items = <_Paragraph>[];
    var chars = 0;
    for (final paragraph in ready) {
      if (paragraph.alone) {
        if (items.isEmpty) items.add(paragraph);
        break;
      }
      final length = paragraph.text.characters.length;
      if (items.isNotEmpty &&
          (items.length >= batchItemLimit || chars + length > batchCharLimit)) {
        break;
      }
      items.add(paragraph);
      chars += length;
    }
    _startBatch(items, settings, limit);
    if (ready.length > items.length) {
      clock.schedule(LiveRegionSchedule.requestStartInterval, _evaluate);
    } else if (nextDue != null) {
      clock.schedule(nextDue.difference(now), _evaluate);
    } else {
      clock.cancelSchedule();
    }
  }

  void _startBatch(List<_Paragraph> items, AppSettings latest, int limit) {
    final settings = AppSettings.fromMap(latest.toMap());
    final texts = [for (final item in items) item.text];
    final now = clock.now();
    var wait = Duration.zero;
    for (final item in items) {
      final waited = now.difference(item.observedAt);
      if (waited > wait) wait = waited;
    }
    final batch = _Batch(
      texts,
      [for (final text in texts) _key(settings, text)],
      now,
      wait,
    );
    _inflight.add(batch);
    _lastBatchStart = now;
    _publish();
    final epoch = _epoch;
    _beginWork();
    unawaited(() async {
      try {
        final (detected, screenLanguage) = await _detectEach(texts);
        if (epoch != _epoch) return;
        if (batch.cancelled) {
          _inflight.remove(batch);
          return;
        }
        bool isTarget(String? language) {
          final direction = settings.direction.resolve(language);
          return LanguageDirection.isTarget(
            direction.detectedLanguage,
            direction.targetLanguage,
          );
        }

        if (_readings == null &&
            detected.indexed.any(
              (item) =>
                  isTarget(item.$2) &&
                  ForeignTerms.needsReadings(texts[item.$1]),
            )) {
          _readings = await Readings.shared;
          if (epoch != _epoch) return;
          if (batch.cancelled) {
            _inflight.remove(batch);
            return;
          }
        }
        final same = <int>[];
        final groups = <(String, String?), List<int>>{};
        for (final (index, language) in detected.indexed) {
          final direction = settings.direction.resolve(language);
          if (isTarget(language)) {
            _paragraphs[texts[index]]?.sameLanguage = true;
            same.add(index);
            continue;
          }
          (groups[(direction.targetLanguage, direction.detectedLanguage)] ??=
                  [])
              .add(index);
        }

        _Batch part(List<int> indexes) => _Batch(
          [for (final index in indexes) batch.texts[index]],
          [for (final index in indexes) batch.keys[index]],
          batch.startedAt,
          batch.wait,
          screenLanguage: screenLanguage,
        );
        _inflight.remove(batch);
        final passthrough = same.isEmpty ? null : part(same);
        final capacity = (limit - _inflight.length).clamp(0, limit);
        final requests = {
          for (final entry in groups.entries.take(capacity))
            entry.key: part(entry.value),
        };
        _inflight.addAll([?passthrough, ...requests.values]);
        if (passthrough != null) {
          for (final (index, text) in passthrough.texts.indexed) {
            passthrough.partial[index].write(text);
          }
          _complete(passthrough);
        }
        for (final MapEntry(key: (target, source), value: request)
            in requests.entries) {
          _request(request, settings, source, target);
        }
      } catch (_) {
        if (epoch != _epoch) return;
        if (batch.cancelled) {
          _inflight.remove(batch);
          return;
        }
        _fail(batch, '翻译准备失败，将自动重试。', TranslationFailureKind.transient);
      } finally {
        if (epoch == _epoch) _evaluate();
        _endWork(epoch);
      }
    }());
  }

  void _request(
    _Batch batch,
    AppSettings settings,
    String? detected,
    String target,
  ) {
    batch.source = detected;
    try {
      batch.subscription = providerFor(settings)
          .translateBatch(
            BatchTranslationRequest(
              texts: batch.texts,
              detectedLanguage: detected,
              targetLanguage: target,
            ),
            client: translationHttpClient,
          )
          .listen(
            (event) => _onEvent(batch, event),
            onError: (Object error) {
              _onEvent(
                batch,
                BatchFailure('$error', TranslationFailureKind.transient),
              );
            },
          );
    } catch (_) {
      _fail(batch, '翻译准备失败，将自动重试。', TranslationFailureKind.transient);
    }
  }

  void _onEvent(_Batch batch, BatchTranslationEvent event) {
    if (batch.cancelled || !_inflight.contains(batch)) return;
    switch (event) {
      case BatchItemUpdate(:final index, :final addition):
        batch.firstAt ??= clock.now();
        batch.partial[index].write(addition);
        final paragraph = _paragraphs[batch.texts[index]];
        if (paragraph == null || paragraph.done) return;
        paragraph.shown = batch.partial[index].toString();
        _publishStreaming();
      case BatchCompleted():
        _complete(batch);
      case BatchFailure(:final message, :final kind, :final retryAfter):
        _fail(batch, message, kind, retryAfter: retryAfter);
    }
  }

  void _complete(_Batch batch) {
    _rateLimitStreak = 0;
    for (final (index, text) in batch.texts.indexed) {
      final translation = batch.partial[index].toString().trim();
      final paragraph = _paragraphs[text];
      if (translation.isEmpty) {
        if (paragraph != null && !paragraph.done) paragraph.shown = '';
        if (batch.texts.length == 1) {
          _cache.reject(batch.keys[index]);
          _lastError = '服务未返回该段译文。';
        } else {
          paragraph?.alone = true;
        }
        continue;
      }
      _cache.store(batch.keys[index], translation);
      if (paragraph == null) continue;
      paragraph
        ..shown = translation
        ..done = true;
    }
    _attachTerms(_paragraphs, _latestSettings!, clock.now());
    _measure(batch, 'completed');
    _finish(batch);
  }

  void _fail(
    _Batch batch,
    String message,
    TranslationFailureKind kind, {
    Duration? retryAfter,
  }) {
    for (final text in batch.texts) {
      final paragraph = _paragraphs[text];
      if (paragraph != null && !paragraph.done) paragraph.shown = '';
    }
    switch (kind) {
      case TranslationFailureKind.service:
        _halt = message;
      case TranslationFailureKind.paragraph:
        if (batch.texts.length > 1) {
          batch.keys.forEach(_cache.noteFailure);
          for (final text in batch.texts) {
            _paragraphs[text]?.alone = true;
          }
          break;
        }
        final paragraph = _paragraphs[batch.texts.single];
        final screen = batch.screenLanguage;
        final fallback = screen != null && screen != batch.source
            ? screen
            : 'en';
        if (paragraph != null &&
            paragraph.fallbackLanguage == null &&
            fallback != batch.source &&
            _latinOnly.hasMatch(paragraph.text)) {
          paragraph.fallbackLanguage = fallback;
          break;
        }
        _cache.reject(batch.keys.single);
        _lastError = message;
      case TranslationFailureKind.rateLimited:
        batch.keys.forEach(_cache.noteFailure);
        _lastError = message;
        const backoff = LiveRegionSchedule.rateLimitBackoff;
        final wait = retryAfter == null
            ? _rateLimitStreak < backoff.length
                  ? backoff[_rateLimitStreak]
                  : backoff.last
            : retryAfter > LiveRegionSchedule.maxRetryAfter
            ? LiveRegionSchedule.maxRetryAfter
            : retryAfter;
        _rateLimitStreak++;
        _rateLimitedUntil = clock.now().add(wait);
      case TranslationFailureKind.transient:
        batch.keys.forEach(_cache.noteFailure);
        _lastError = message;
    }
    _measure(batch, kind.name);
    _finish(batch);
  }

  void _finish(_Batch batch) {
    _inflight.remove(batch);
    unawaited(batch.subscription?.cancel());
    _publish();
    _evaluate();
  }

  void _cancel(_Batch batch) {
    if (batch.cancelled) return;
    batch.cancelled = true;
    _measure(batch, 'cancelled');
    final subscription = batch.subscription;
    if (subscription == null) return;
    final epoch = _epoch;
    _beginWork();
    unawaited(
      subscription.cancel().whenComplete(() {
        if (epoch != _epoch) return;
        _inflight.remove(batch);
        _evaluate();
        _endWork(epoch);
      }),
    );
  }

  void _cancelAll() {
    for (final batch in List<_Batch>.of(_inflight)) {
      _cancel(batch);
    }
  }

  void _release() {
    final completion = _textCompletion;
    _textCompletion = null;
    if (completion != null && !completion.isCompleted) {
      completion.completeError(const TranslationFailure('翻译已取消。'));
    }
    clock.cancelSchedule();
    for (final batch in _inflight) {
      batch.cancelled = true;
      unawaited(batch.subscription?.cancel());
    }
    _inflight.clear();
    _cache.clear();
  }

  void _measure(_Batch batch, String outcome) {
    final now = clock.now();
    _metrics.add({
      'blocks': batch.texts.length,
      'chars': batch.texts.fold<int>(0, (sum, text) => sum + text.length),
      'waitMs': batch.wait.inMilliseconds,
      'firstMs':
          batch.firstAt?.difference(batch.startedAt).inMilliseconds ?? -1,
      'totalMs': now.difference(batch.startedAt).inMilliseconds,
      'inflight': _inflight.length,
      'outcome': outcome,
    });
  }

  void _beginWork() => _pending += 1;

  void _endWork(int epoch) {
    if (epoch != _epoch) return;
    _pending -= 1;
    if (_pending > 0) return;
    final waiters = List<Completer<void>>.of(_waiters);
    _waiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }

  String _key(AppSettings settings, String text) {
    final direction = settings.direction;
    return '${settings.defaultServiceId}\n${direction.primaryCode}\n'
        '${direction.secondaryCode ?? ''}\n$text';
  }

  bool _blocked(String key) =>
      _cache.rejected(key) ||
      _cache.failures(key) > LiveRegionSchedule.transientRetryLimit;

  bool _sending(String text) =>
      _inflight.any((batch) => !batch.cancelled && batch.texts.contains(text));

  static final _meaningful = RegExp(
    r'\p{L}{2,}|'
    '[${Han.ranges}぀-ヿ가-힯]',
    unicode: true,
  );
  static final _latinOnly = RegExp(
    r'^[\p{Script=Latin}\P{L}]*$',
    unicode: true,
  );
  static final _latinWord = RegExp(r'\p{Script=Latin}+', unicode: true);

  bool _shortLatin(String text) {
    if (!_latinOnly.hasMatch(text)) return false;
    final words = _latinWord.allMatches(text).length;
    return words > 0 && words <= LiveRegionSchedule.shortLatinWords;
  }

  Future<(List<String?>, String?)> _detectEach(List<String> texts) async {
    final hanzi = texts.where(Han.character.hasMatch).toList();
    final others = [
      for (final text in texts)
        if (!Han.character.hasMatch(text)) text,
    ];
    final latin = [
      if (others.any(_latinOnly.hasMatch))
        for (final text in _paragraphs.keys)
          if (_latinOnly.hasMatch(text) && _latinWord.hasMatch(text)) text,
    ];
    final hanziLanguage = hanzi.isEmpty
        ? null
        : await detectLanguage(hanzi.join('\n')) ?? 'zh-Hans';
    final languages = Map<String, String?>.fromIterables(
      others,
      await Future.wait(others.map(detectLanguage)),
    );

    Future<String?> combinedLanguage(List<String> group) async {
      final text = group.join('\n');
      if (languages.containsKey(text)) return languages[text];
      final language = await detectLanguage(text);
      languages[text] = language;
      return language;
    }

    final merged = languages.containsValue(null)
        ? await combinedLanguage(others)
        : null;
    final screen = latin.isEmpty ? null : await combinedLanguage(latin);
    return (
      [
        for (final text in texts)
          Han.character.hasMatch(text)
              ? hanziLanguage
              : _paragraphs[text]?.fallbackLanguage ??
                    (_shortLatin(text) ? screen : null) ??
                    languages[text] ??
                    merged,
      ],
      screen,
    );
  }

  bool _isFailure(String status) => status == _halt || status == _lastError;

  String _status() {
    if (_halt != null) return _halt!;
    if (_paragraphs.isEmpty) return _notice;
    if (_inflight.any((batch) => !batch.cancelled)) return '正在翻译';
    final settings = _latestSettings!;
    final unfinished = [
      for (final paragraph in _paragraphs.values)
        if (!paragraph.done) paragraph,
    ];
    if (unfinished.isEmpty) return '已完成';
    final waiting = unfinished.any(
      (paragraph) => !_blocked(_key(settings, paragraph.text)),
    );
    if (waiting) return '等待翻译';
    return unfinished.length * 2 > _paragraphs.length
        ? _lastError ?? '等待翻译'
        : '已完成';
  }

  List<Map<String, Object>> _overlayMaps() {
    if (_phase != LiveRegionPhase.running) return const [];
    final maps = <Map<String, Object>>[];
    for (final paragraph in _paragraphs.values) {
      if (paragraph.spans?.isNotEmpty ?? false) {
        maps.addAll(_termPlates(paragraph));
        continue;
      }
      final text = paragraph.shown;
      if (text.isEmpty || text.trim() == paragraph.text.trim()) continue;
      for (final place in paragraph.places) {
        if (!place.placeable) continue;
        maps.add({
          'text': text,
          'x': place.x,
          'y': place.y,
          'width': place.width,
          'height': place.height,
        });
      }
    }
    return maps;
  }

  void _publish() {
    _streamTimer?.cancel();
    _streamTimer = null;
    _streamPending = false;
    _send();
  }

  void _publishStreaming() {
    if (_streamTimer != null) {
      _streamPending = true;
      final status = _status();
      view = LiveRegionView(
        generation: _generation,
        phase: _phase,
        status: status,
        failed: _isFailure(status),
        overlays: _overlayMaps(),
      );
      return;
    }
    _send();
    _streamTimer = Timer(LiveRegionSchedule.streamPublishInterval, () {
      _streamTimer = null;
      if (_streamPending) _publish();
    });
  }

  void _send() {
    final metrics = _metrics;
    _metrics = [];
    final previous = _sent;
    final status = _status();
    view = LiveRegionView(
      generation: _generation,
      phase: _phase,
      status: status,
      failed: _isFailure(status),
      overlays: _overlayMaps(),
      metrics: metrics,
    );
    if (previous != null &&
        metrics.isEmpty &&
        previous.phase == view.phase &&
        previous.status == view.status &&
        _sameOverlays(previous.overlays, view.overlays)) {
      return;
    }
    _sent = view;
    onView?.call(view);
  }

  static bool _sameOverlays(
    List<Map<String, Object>> a,
    List<Map<String, Object>> b,
  ) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (!mapEquals(a[index], b[index])) return false;
    }
    return true;
  }
}
