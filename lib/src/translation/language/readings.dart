import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:pinyin/pinyin.dart';
import 'package:pinyin/data/phrase_map.dart' show maxPhraseLengthPy;

import '../../common/utils/han.dart';

typedef Reading = ({int start, int end, String label});

class _ReadingTable {
  _ReadingTable(this._data) : _bytes = Uint8List.sublistView(_data);

  final ByteData _data;
  final Uint8List _bytes;

  int _offset(int index) =>
      _data.getUint32(index * Uint32List.bytesPerElement, Endian.little);

  String? operator [](List<int> key) {
    var low = 0;
    var high = _offset(0) ~/ Uint32List.bytesPerElement - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final start = _offset(mid);
      var i = 0;
      while (i < key.length && _bytes[start + i] == key[i]) {
        i++;
      }
      final current = _bytes[start + i];
      final desired = i < key.length ? key[i] : 0;
      if (current == desired) {
        return utf8.decode(
          Uint8List.sublistView(_bytes, start + i + 1, _offset(mid + 1)),
        );
      }
      if (current < desired) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return null;
  }
}

class Readings {
  Readings._(this._mandarin, this._english);

  final _ReadingTable _mandarin;
  final _ReadingTable _english;

  static final _words = RegExp(r"[a-zA-Z]+(?:['’][a-zA-Z]+)*");
  static final Future<Readings> shared = load();

  static Future<Readings> load() async {
    final (mandarin, english) = await (
      rootBundle.load('assets/pronunciation/mandarin.bin'),
      rootBundle.load('assets/pronunciation/english.bin'),
    ).wait;
    return Readings._(_ReadingTable(mandarin), _ReadingTable(english));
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

  String? word(String text) =>
      _english[text.toLowerCase().replaceAll('’', "'").codeUnits];

  Iterable<Reading> of(String text, String? language) sync* {
    final base = language?.split('-').first;
    if (base == 'en') {
      for (final word in _words.allMatches(text)) {
        final label = this.word(word[0]!);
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
            _mandarin[utf8.encode(char)];
        if (syllable != null && syllable.isNotEmpty) {
          yield (start: position, end: position + char.length, label: syllable);
        }
        position += char.length;
      }
    }
  }
}
