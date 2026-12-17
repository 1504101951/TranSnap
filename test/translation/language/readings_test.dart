import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/translation/overlay/reading_text.dart';
import 'package:transnap/src/translation/language/readings.dart';
import 'package:transnap/src/common/constants/translation/pronunciation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('两行音标分别位于对应正文字形上方，文本只含正文', (tester) async {
    const value = 'hi\nhi';
    final boundary = GlobalKey();
    final dictionary = await tester.runAsync(() => Readings.shared);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: boundary,
            child: Builder(
              builder: (context) => ReadingText(
                context,
                value,
                const TextStyle(
                  fontSize: 16,
                  color: Color(0xFFFF0000),
                  decoration: TextDecoration.none,
                ),
                dictionary!,
                'en',
              ).build(),
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<RichText>(find.text(value, findRichText: true))
          .text
          .toPlainText(),
      value,
    );
    final layer =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    expect(layer.size.height, 76);
    final image = layer.toImageSync();
    final pixels = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final labels = <int>{};
    final body = <int>{};
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        final offset = (y * image.width + x) * 4;
        if (pixels!.getUint8(offset + 3) == 0) continue;
        if (pixels.getUint8(offset + 1) > 0) {
          labels.add(y);
        } else {
          body.add(y);
        }
      }
    }
    image.dispose();
    for (final line in [0, 38]) {
      final ruby = labels.where((y) => y >= line && y < line + 38).toList();
      final text = body.where((y) => y >= line && y < line + 38).toList();
      expect(ruby, isNotEmpty, reason: '$labels / $body');
      expect(ruby.last, lessThan(text.first), reason: '$labels / $body');
    }
  });
  test('注音按原文决定两栏范围，以词组区分多音字，扩展字回退到 Unihan，未知读音留白', () async {
    expect(Pronunciation.words.enabled(true), isTrue);
    expect(Pronunciation.words.enabled(false), isFalse);
    expect(Pronunciation.off.enabled(true), isFalse);
    expect(Pronunciation.all.enabled(false), isTrue);
    final lexicon = await Readings.shared;
    const chinese = '银行、步行𰻞\u{2EBF4}\u{323AF}';
    final labels = lexicon.of(chinese, 'zh-CN').toList();
    expect(labels.map((e) => e.label), [
      'yín',
      'háng',
      'bù',
      'xíng',
      'biáng',
      'ní',
    ]);
    expect(
      labels.map((e) => chinese.substring(e.start, e.end)).join(),
      '银行步行𰻞\u{2EBF4}',
    );
    expect(lexicon.of('Hello, cats xqxyzzy', 'en-US').map((e) => e.label), [
      '/həˈloʊ/',
      '/kæts/',
    ]);
    expect(lexicon.of('銀行', 'ja'), isEmpty);
    expect(lexicon.of('chat', 'fr'), isEmpty);
  });
}
