import '../../common/preferences/glossary.dart';
import '../../common/preferences/language_direction.dart';
import '../../common/utils/han.dart';
import 'readings.dart';

typedef ForeignSpan = ({int start, int end, String text, String? fixed});

class _Phrase {
  _Phrase(this.start, this.end);

  final int start;
  int end;
  final words = <String>[];
}

abstract final class ForeignTerms {
  static const _latinTargets = {
    'en',
    'fr',
    'de',
    'es',
    'pt',
    'it',
    'vi',
    'id',
    'nl',
    'tr',
  };

  static const _cjkRange =
      r'\u3040-\u30FF\uAC00-\uD7AF'
      '${Han.ranges}';
  static const _latinLetter =
      r'A-Za-z\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u024F\u1E00-\u1EFF';

  static final _cjkRun = RegExp('[$_cjkRange]{2,}', unicode: true);
  static final _run = RegExp(
    '[^\\n$_cjkRange\\u3000-\\u303F\\uFF00-\\uFFEF]+',
    unicode: true,
  );
  static final _chunk = RegExp(r'\S+');
  static final _edges = RegExp(r'^[\p{P}\p{S}]+|[\p{P}\p{S}]+$', unicode: true);
  static final _codeLike = RegExp(r'[0-9_./@]');
  static final _word = RegExp(
    "[$_latinLetter]+(?:['’-][$_latinLetter]+)*",
    unicode: true,
  );
  static final _spaces = RegExp(r'^[ \t]+$');
  static final _repeated = RegExp(r'^(\p{L})\1+$', unicode: true);
  static final _innerCapital = RegExp(r'\p{Ll}\p{Lu}', unicode: true);
  static final _abbreviation = RegExp(r'\b([A-Z]{2,5})s?\b');
  static final _marks = RegExp('[/ˈˌ]');

  static const _wordLikeAbbreviations = {
    'AI',
    'BIC',
    'CRUD',
    'DAU',
    'GPS',
    'ID',
    'IDE',
    'OS',
    'POS',
    'RAG',
    'RAM',
    'ROI',
    'ROM',
    'WIFI',
  };

  static const _letterNames = {
    'A': 'eɪ',
    'B': 'bi',
    'C': 'si',
    'D': 'di',
    'E': 'i',
    'F': 'ɛf',
    'G': 'dʒi',
    'H': 'eɪtʃ',
    'I': 'aɪ',
    'J': 'dʒeɪ',
    'K': 'keɪ',
    'L': 'ɛl',
    'M': 'ɛm',
    'N': 'ɛn',
    'O': 'oʊ',
    'P': 'pi',
    'Q': 'kju',
    'R': 'ɑɹ',
    'S': 'ɛs',
    'T': 'ti',
    'U': 'ju',
    'V': 'vi',
    'W': 'dʌbəlju',
    'X': 'ɛks',
    'Y': 'waɪ',
    'Z': 'zi',
  };

  static const _wordsPerPhrase = 2;

  static bool needsReadings(String text) => _abbreviation.hasMatch(text);

  static List<ForeignSpan> spans(
    String text,
    String target, {
    List<GlossaryEntry> glossary = const [],
    Readings? readings,
  }) {
    final language = LanguageDirection.normalize(target);
    final spans = _latinTargets.contains(language)
        ? [
            for (final match in _cjkRun.allMatches(text))
              (start: match.start, end: match.end, kept: false),
          ]
        : [
            for (final run in _run.allMatches(text))
              ..._latinSpans(run[0]!, run.start, readings),
          ];
    final result = <ForeignSpan>[];
    for (final (:start, :end, :kept) in spans) {
      final source = text.substring(start, end);
      final fixed = glossaryTranslation(glossary, source, language);
      if (fixed == null ? kept : fixed == source) continue;
      result.add((start: start, end: end, text: source, fixed: fixed));
    }
    return result;
  }

  static Iterable<({int start, int end, bool kept})> _latinSpans(
    String run,
    int offset,
    Readings? readings,
  ) sync* {
    final phrases = <_Phrase>[];
    int? previous;
    for (final chunk in _chunk.allMatches(run)) {
      if (_codeLike.hasMatch(chunk[0]!.replaceAll(_edges, ''))) {
        previous = null;
        continue;
      }
      for (final word in _word.allMatches(chunk[0]!)) {
        final start = chunk.start + word.start;
        if (previous == null ||
            !_spaces.hasMatch(run.substring(previous, start))) {
          phrases.add(_Phrase(start, start));
        }
        previous = phrases.last.end = chunk.start + word.end;
        phrases.last.words.add(word[0]!);
      }
    }
    phrases.removeWhere(
      (phrase) => phrase.words.fold(0, (sum, word) => sum + word.length) < 2,
    );
    if (phrases.isEmpty) return;
    final ordinary = [
      for (final phrase in phrases)
        phrase.words.where((word) => !_kept(word, readings)).length,
    ];
    if (phrases.length > 1 &&
        ordinary.reduce((sum, count) => sum + count) >=
            phrases.length * _wordsPerPhrase) {
      yield (
        start: offset + phrases.first.start,
        end: offset + phrases.last.end,
        kept: false,
      );
      return;
    }
    for (final (index, phrase) in phrases.indexed) {
      yield (
        start: offset + phrase.start,
        end: offset + phrase.end,
        kept: ordinary[index] == 0,
      );
    }
  }

  static bool _kept(String word, Readings? readings) {
    if (_repeated.hasMatch(word) || _innerCapital.hasMatch(word)) return true;
    final match = _abbreviation.matchAsPrefix(word);
    if (match == null || match.end != word.length) return false;
    final letters = match[1]!;
    if (_wordLikeAbbreviations.contains(letters)) return true;
    final reading = readings?.word(letters)?.replaceAll(_marks, '');
    return reading == null ||
        reading ==
            letters.split('').map((letter) => _letterNames[letter]).join();
  }
}
