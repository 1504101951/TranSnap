import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pinyin/pinyin.dart';
import 'package:pinyin/data/phrase_map.dart' show maxPhraseLengthPy;

import '../../common/utils/han.dart';

typedef Reading = ({int start, int end, String label});

class Readings {
  Readings(this.mandarin, this.english);

  final Map<String, String> mandarin;
  final Map<String, String> english;

  static final _words = RegExp(r"[a-zA-Z]+(?:['’][a-zA-Z]+)*");
  static final Future<Readings> shared = load();

  static Future<Readings> load() async {
    final mandarin = await rootBundle.load(
      'assets/pronunciation/mandarin.json.gz',
    );
    final english = await rootBundle.load(
      'assets/pronunciation/english.json.gz',
    );
    return compute(_decode, (mandarin, english));
  }

  static Readings _decode((ByteData, ByteData) data) {
    Map<String, String> table(ByteData bytes) {
      final decoded = utf8.decode(gzip.decode(Uint8List.sublistView(bytes)));
      return (jsonDecode(decoded) as Map).cast<String, String>();
    }

    return Readings(table(data.$1), table(data.$2));
  }

  static const _phrases = {
    '银行': 'yín háng',
    '銀行': 'yín háng',
    '步行': 'bù xíng',
    '行长': 'háng zhǎng',
    '行長': 'háng zhǎng',
    '行业': 'háng yè',
    '行業': 'háng yè',
    '重庆': 'chóng qìng',
    '重慶': 'chóng qìng',
    '音乐': 'yīn yuè',
    '音樂': 'yīn yuè',
  };

  Iterable<Reading> of(String text, String? language) sync* {
    final base = language?.split('-').first;
    if (base == 'en') {
      for (final word in _words.allMatches(text)) {
        final key = word[0]!.toLowerCase().replaceAll('’', "'");
        final label = english[key];
        if (label != null) {
          yield (start: word.start, end: word.end, label: label);
        }
      }
    }
    if (base != 'zh') return;
    for (final run in Han.run.allMatches(text)) {
      final chars = run[0]!.runes.toList();
      var position = run.start;
      for (var index = 0; index < chars.length;) {
        final end = (index + maxPhraseLengthPy).clamp(0, chars.length);
        final prefix = String.fromCharCodes(chars, index, end);
        final override = _phrases.keys.where(prefix.startsWith).firstOrNull;
        final phrase = override == null
            ? PinyinHelper.convertToPinyinForPhrase(
                prefix,
                ' ',
                PinyinFormat.WITH_TONE_MARK,
              )
            : null;
        final labels = (override == null ? phrase?.result : _phrases[override])
            ?.trim()
            .split(' ');
        final count = (override ?? phrase?.word)?.runes.length;
        if (labels != null && count == labels.length && count! > 0) {
          for (final label in labels) {
            final next = position + String.fromCharCode(chars[index++]).length;
            yield (start: position, end: next, label: label);
            position = next;
          }
          continue;
        }
        final char = String.fromCharCode(chars[index++]);
        final syllable =
            PinyinHelper.convertToPinyinArray(
              char,
              PinyinFormat.WITH_TONE_MARK,
            ).firstOrNull ??
            mandarin[char];
        if (syllable != null && syllable.isNotEmpty) {
          yield (start: position, end: position + char.length, label: syllable);
        }
        position += char.length;
      }
    }
  }
}
