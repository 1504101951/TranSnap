import 'dart:async';

import '../common/constants/speech.dart';
import '../common/preferences/app_settings.dart';
import '../common/utils/han.dart';
import '../translation/live/live_region_session.dart';
import 'transcription.dart';

class _CaptionLine {
  _CaptionLine(this.original);

  final String original;
  String translation = '';
  String? failure;

  Map<String, Object> get view => {
    'original': original,
    'translation': translation,
    'failure': ?failure,
  };

  String get transcript =>
      translation.isEmpty ? original : '$original\n$translation';
}

class CaptionSession {
  CaptionSession(this._translator, this.publish);

  static const _single =
      '[${Han.ranges}'
      r'\p{Script=Hiragana}\p{Script=Katakana}ーｰ]';
  static const _letterOrNumber =
      '(?!$_single)'
      r'[\p{L}\p{N}]\p{M}*';
  static final _unit = RegExp(
    "$_single|$_letterOrNumber(?:['’]?$_letterOrNumber)*",
    unicode: true,
  );

  final LiveRegionSession _translator;
  final void Function() publish;
  final _history = <_CaptionLine>[];
  final _pending = <_CaptionLine, Completer<void>>{};
  int _generation = 0;
  int _visibleFrom = 0;
  int _revision = 0;
  int _consumedUnits = 0;
  _CaptionLine? _draft;
  Timer? _timer;
  bool _paused = false;
  CaptionMode mode = CaptionMode.bilingual;

  int get _index => _draft == null ? _history.length - 1 : _history.length;
  _CaptionLine? get _current =>
      _index < _visibleFrom ? null : _draft ?? _history.last;
  _CaptionLine? get _previous =>
      _index > _visibleFrom ? _history[_index - 1] : null;
  String get original => _current?.original ?? '';
  String get translation => _current?.translation ?? '';
  String? get failure => _current?.failure;
  bool get paused => _paused;

  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    _timer?.cancel();
    _timer = null;
    if (!_paused && _draft != null) _scheduleCut();
  }

  String get transcript => _history.map((line) => line.transcript).join('\n\n');
  Map<String, Object> get view => {
    ...?_current?.view,
    'previous': ?_previous?.view,
    'index': _index,
    if (_draft != null && !paused) 'draft': _revision,
    'mode': mode.name,
    'paused': paused,
  };

  void start(AppSettings settings) {
    close();
    mode = settings.speech.captionMode;
    _translator.start(_translationSettings(settings), ++_generation);
  }

  void noteSettings(AppSettings settings) {
    _translator.noteSettings(_translationSettings(settings));
  }

  AppSettings _translationSettings(AppSettings settings) {
    final snapshot = AppSettings.fromMap(settings.toMap());
    if (snapshot.secondaryLanguage?.isNotEmpty != true) {
      snapshot.secondaryLanguage = settings.defaultCaptionTarget;
    }
    return snapshot;
  }

  void close() {
    _translator.discard(++_generation);
    _history.clear();
    for (final item in _pending.values) {
      item.complete();
    }
    _pending.clear();
    _paused = false;
    clearLine();
  }

  void clearLine() {
    _visibleFrom = _history.length;
    _consumedUnits = 0;
    _clearDraft();
  }

  void _clearDraft() {
    _timer?.cancel();
    _timer = null;
    _draft = null;
  }

  void _scheduleCut() {
    _timer ??= Timer(const Duration(seconds: 5), () => cut(_revision));
  }

  Future<void> cut(int revision) {
    final draft = _draft;
    if (draft == null || paused || revision != _revision) return Future.value();
    _consumedUnits += _unit.allMatches(draft.original).length;
    return _finalize(draft);
  }

  Future<void> accept(String value, {required bool finalized}) {
    final skipped = _consumedUnits;
    if (finalized) _consumedUnits = 0;
    if (paused) {
      final draft = _draft;
      return finalized && draft != null ? _finalize(draft) : Future.value();
    }
    final next = _unit.allMatches(value).skip(skipped).firstOrNull;
    if (next == null) {
      if (_draft != null) {
        _clearDraft();
        publish();
      }
      return Future.value();
    }
    final text = skipped == 0
        ? value.trim()
        : value.substring(next.start).trimRight();
    if (finalized) return _finalize(_CaptionLine(text));
    if (_draft?.original == text) return Future.value();
    _draft = _CaptionLine(text);
    _revision++;
    _scheduleCut();
    publish();
    return Future.value();
  }

  Future<void> _finalize(_CaptionLine line) {
    _clearDraft();
    _history.add(line);
    final done = _pending[line] = Completer<void>();
    publish();
    if (_pending.length == 1) unawaited(_translate(_generation));
    return done.future;
  }

  Future<void> _translate(int generation) async {
    while (generation == _generation && _pending.isNotEmpty) {
      final line = _pending.containsKey(_current)
          ? _current!
          : _pending.containsKey(_previous)
          ? _previous!
          : _pending.keys.first;
      try {
        final result = (await _translator.translateParagraphs([line.original]))
            .texts
            .single;
        if (generation != _generation) return;
        if (result != line.original) line.translation = result;
      } catch (error) {
        line.failure = speechError(error);
      } finally {
        if (generation == _generation) {
          _pending.remove(line)!.complete();
          if (line == _current || line == _previous) publish();
        }
      }
    }
  }
}
