import 'dart:async';

import '../common/constants/speech.dart';
import '../common/preferences/app_settings.dart';
import '../translation/live/live_region_session.dart';
import 'transcription.dart';

class CaptionSession {
  CaptionSession(this.translator, this.publish);

  final LiveRegionSession translator;
  final void Function() publish;
  final _history = <String>[];
  Future<void> _queue = Future.value();
  int _generation = 0;
  int? _current;
  String original = '';
  String translation = '';
  String? failure;
  bool paused = false;
  CaptionMode mode = CaptionMode.bilingual;

  String get transcript => _history.join('\n\n');
  Map<String, Object> get view => {
    'original': original,
    'translation': translation,
    'failure': ?failure,
    'mode': mode.name,
    'paused': paused,
  };

  void start(AppSettings settings) {
    close();
    mode = settings.speech.captionMode;
    translator.start(AppSettings.fromMap(settings.toMap()), ++_generation);
  }

  void close() {
    translator.discard(++_generation);
    _history.clear();
    _queue = Future.value();
    paused = false;
    clearLine();
  }

  void clearLine() {
    _current = null;
    original = '';
    translation = '';
    failure = null;
  }

  Future<void> accept(String value, {required bool finalized}) {
    final text = value.trim();
    if (text.isEmpty || paused) return Future.value();
    if (!finalized && _current != null && mode != CaptionMode.original) {
      return Future.value();
    }
    if (!finalized && text == original) return Future.value();
    clearLine();
    original = text;
    final index = _history.length;
    if (finalized) {
      _current = index;
      _history.add(text);
    }
    publish();
    if (!finalized) return Future.value();
    final generation = _generation;
    return _queue = _queue.then((_) async {
      if (generation != _generation) return;
      try {
        final result = (await translator.translateParagraphs([text])).single;
        if (generation != _generation) return;
        if (result == text) {
          if (_current == index) _current = null;
          return;
        }
        _history[index] = '$text\n$result';
        if (_current == index) translation = result;
      } catch (error) {
        if (generation == _generation && _current == index) {
          failure = speechError(error);
        }
      } finally {
        if (generation == _generation && _current == index) publish();
      }
    });
  }
}
