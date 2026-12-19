import 'dart:async';
import 'dart:io';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/translation/engine/paragraph_translation.dart';
import 'package:transnap/src/translation/engine/segmented_translation.dart';
import 'package:transnap/src/translation/engine/translation_types.dart';

class _Provider implements TranslationProvider {
  _Provider(this.responses);

  final Map<String, Stream<TranslationEvent>> responses;

  @override
  String get id => 'paragraph-test';
  @override
  bool get usesSlidingContext => false;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) =>
      responses[request.sourceText] ??
      (throw StateError('Unexpected paragraph: ${request.sourceText}'));
}

class _BatchProvider implements BatchTranslationProvider {
  _BatchProvider([this.reply]);

  final List<BatchTranslationEvent> Function(BatchTranslationRequest request)?
  reply;
  final requests = <BatchTranslationRequest>[];

  @override
  String get id => 'batch-test';
  @override
  bool get usesSlidingContext => false;
  @override
  bool get allowsParallelBatches => false;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) =>
      throw StateError('single request is not expected');

  @override
  Stream<BatchTranslationEvent> translateBatch(
    BatchTranslationRequest request, {
    required HttpClient client,
  }) {
    requests.add(request);
    return Stream.fromIterable(
      reply?.call(request) ??
          [
            for (final (index, text) in request.texts.indexed)
              BatchItemUpdate(index, '译$text'),
            const BatchCompleted(),
          ],
    );
  }
}

void main() {
  test('按段落分批：段落数与字符数上限先到为准，超长段自成一批，分隔符与配对保持原文顺序（#113）', () async {
    final lines = [
      for (var i = 0; i < 25; i++) 'line-${i.toString().padLeft(4, '0')}',
    ];
    final source =
        '${lines.take(2).join('\n\n')}\n${lines.skip(2).join('\n')}\n';
    final byCount = _BatchProvider();
    final events = await translateParagraphBatches(
      byCount,
      TranslationRequest(
        sourceText: source,
        detectedLanguage: 'en',
        targetLanguage: 'zh-CN',
        previousSourceTail: '前一片原文',
        previousTranslationTail: '前一片译文',
      ),
      maxItems: 20,
      maxChars: 5000,
    ).toList();
    expect(byCount.requests.map((request) => request.texts.length), [20, 5]);
    expect(
      byCount.requests.map((request) => request.previousSourceTail).toSet(),
      {'前一片原文'},
    );
    final expected =
        '${lines.take(2).map((line) => '译$line').join('\n\n')}\n'
        '${lines.skip(2).map((line) => '译$line').join('\n')}\n';
    expect(
      events
          .whereType<TranslationUpdate>()
          .map((event) => event.addition)
          .join(),
      expected,
    );
    final pairs = (events.last as TranslationCompleted).pairs;
    expect(pairs.map((pair) => pair.source).join(), source);
    expect(pairs.map((pair) => pair.translation).join(), expected);

    final byChars = _BatchProvider();
    await translateParagraphBatches(
      byChars,
      TranslationRequest(
        sourceText:
            'aaaaaaaaaa\nbbbbbbbbbb\ncccccccccc\n${'d' * 30}\neeeeeeeeee',
        detectedLanguage: 'en',
        targetLanguage: 'zh-CN',
      ),
      maxItems: null,
      maxChars: 25,
    ).toList();
    expect(byChars.requests.map((request) => request.texts.length), [
      2,
      1,
      1,
      1,
    ]);
  });

  test('批量有段落没有译文或整批失败时整片失败，后续批次不再请求；同语言不发请求（#113）', () async {
    const request = TranslationRequest(
      sourceText: 'A\nB\nC',
      detectedLanguage: 'en',
      targetLanguage: 'zh-CN',
    );
    final missing = _BatchProvider(
      (_) => [const BatchItemUpdate(0, '甲'), const BatchCompleted()],
    );
    final mismatched = await translateParagraphBatches(
      missing,
      request,
      maxItems: 2,
      maxChars: 100,
    ).toList();
    expect(
      (mismatched.single as TranslationFailure).message,
      '服务返回的段落数与原文不一致，请重试。',
    );
    expect(missing.requests, hasLength(1));
    final failing = _BatchProvider(
      (_) => [const BatchFailure('认证失败', TranslationFailureKind.service)],
    );
    final failed = await translateParagraphBatches(
      failing,
      request,
      maxItems: 2,
      maxChars: 100,
    ).toList();
    expect((failed.single as TranslationFailure).message, '认证失败');
    expect(failing.requests, hasLength(1));
    final same = _BatchProvider();
    final passthrough = await translateParagraphBatches(
      same,
      const TranslationRequest(
        sourceText: '你好\n世界',
        detectedLanguage: 'zh-CN',
        targetLanguage: 'zh-CN',
      ),
      maxItems: 2,
      maxChars: 100,
    ).toList();
    expect(same.requests, isEmpty);
    expect(
      passthrough
          .whereType<TranslationUpdate>()
          .map((event) => event.addition)
          .join(),
      '你好\n世界',
    );
  });

  test(
    'semantic models retain full source context and validated pairs',
    () async {
      const source = 'First.\nSecond.';
      final events = await translateParagraphs(
        _Provider({
          source: Stream.fromIterable([
            const TranslationUpdate('第一段。\n第二段。'),
            const TranslationCompleted(
              pairs: [
                TranslationPair('First.', '第一段。'),
                TranslationPair('\nSecond.', '\n第二段。'),
              ],
            ),
          ]),
        }).translate,
        const TranslationRequest(
          sourceText: source,
          detectedLanguage: 'en',
          targetLanguage: 'zh-CN',
        ),
      ).toList();
      expect(
        (events.last as TranslationCompleted).pairs.map((e) => e.source).join(),
        source,
      );
      expect((events.last as TranslationCompleted).pairs, hasLength(2));
    },
  );
  test('整片请求保留 CRLF、空段与末尾换行，服务未给配对时整片作为一组对照', () async {
    const source = 'First one. First two.\r\n\r\nSecond.\n';
    final events = await translateParagraphs(
      _Provider({
        source: Stream.fromIterable([
          const TranslationUpdate('第一句。第二句。\r\n\r\n'),
          const TranslationUpdate('第二段。\n'),
          const TranslationCompleted(),
        ]),
      }).translate,
      const TranslationRequest(
        sourceText: source,
        detectedLanguage: 'en',
        targetLanguage: 'zh-CN',
      ),
    ).toList();
    expect(
      events.whereType<TranslationUpdate>().map((e) => e.addition).join(),
      '第一句。第二句。\r\n\r\n第二段。\n',
    );
    final pairs = (events.last as TranslationCompleted).pairs;
    expect(pairs.map((e) => (e.source, e.translation)), [
      (source, '第一句。第二句。\r\n\r\n第二段。\n'),
    ]);
  });

  test('整片请求先给出部分译文后失败时以失败结束，不标记完成', () async {
    final events = await translateParagraphs(
      _Provider({
        'First.\nSecond.': Stream.fromIterable([
          const TranslationUpdate('第一段。'),
          const TranslationFailure('服务不可用'),
        ]),
      }).translate,
      const TranslationRequest(
        sourceText: 'First.\nSecond.',
        targetLanguage: 'zh-CN',
      ),
    ).toList();
    expect((events.last as TranslationFailure).message, '服务不可用');
    expect(events.whereType<TranslationCompleted>(), isEmpty);
    expect(
      events.whereType<TranslationUpdate>().map((e) => e.addition).join(),
      '第一段。',
    );
  });

  test('text already in the target language keeps exact content', () async {
    const source = '  第一段。\n\n第二段。\n ';
    final events = await translateParagraphs(
      _Provider({}).translate,
      const TranslationRequest(
        sourceText: source,
        detectedLanguage: 'zh-CN',
        targetLanguage: 'zh-CN',
      ),
    ).toList();
    expect(
      events.whereType<TranslationUpdate>().map((e) => e.addition).join(),
      source,
    );
    expect((events.last as TranslationCompleted).pairs, hasLength(2));
  });

  test(
    'cancellation stops the in-flight request without waiting for it',
    () async {
      final pending = StreamController<TranslationEvent>();
      final received = Completer<void>();
      final output = <TranslationEvent>[];
      final subscription =
          translateParagraphs(
            _Provider({'First.\nSecond.': pending.stream}).translate,
            const TranslationRequest(
              sourceText: 'First.\nSecond.',
              targetLanguage: 'zh-CN',
            ),
          ).listen((event) {
            output.add(event);
            received.complete();
          });
      pending.add(const TranslationUpdate('部分译文'));
      await received.future;
      await subscription.cancel().timeout(const Duration(seconds: 3));
      await pending.close();
      expect(output, hasLength(1));
      expect((output.single as TranslationUpdate).addition, '部分译文');
    },
  );

  test('句末标点与组合符号组成的第 6000 个字素、连续标点和无断点表情都保持完整', () {
    for (final end in ['。\u0301', '!\u0308', '?。\u0301', '👩🏽‍💻']) {
      final first = '${'a' * (6000 - end.characters.length)}$end';
      final source = '${first}bc';
      expect(splitTranslationSegments(source), [first, 'bc']);
    }
    final sentence = '${'a' * 3999}。\u0301';
    final next = 'b' * 3000;
    expect(splitTranslationSegments('$sentence$next'), [sentence, next]);
  });

  for (final separator in ['\n', '\r\n']) {
    test(
      '4000 字、${separator.length} 个换行码元、6000 字在续翻时保留换行和前片 1000 字上下文',
      () async {
        final first = '甲' * 4000;
        final last = '乙' * 6000;
        final request = TranslationRequest(
          sourceText: '$first$separator$last',
          targetLanguage: 'en',
        );
        final checkpoint = TranslationProgress(request);
        final failed = await translateSegmented(
          (part) => part.sourceText == first
              ? Stream.fromIterable([
                  TranslationUpdate('A' * 1500),
                  const TranslationCompleted(),
                ])
              : Stream.value(const TranslationFailure('未完成')),
          request,
          progress: checkpoint,
          usesSlidingContext: true,
        ).toList();
        expect(failed.last, isA<TranslationFailure>());
        expect(
          failed.whereType<TranslationUpdate>().map((e) => e.addition).join(),
          '${'A' * 1500}$separator',
        );
        expect(checkpoint.nextIndex, 2);
        expect(checkpoint.sourceTail, '甲' * 1000);
        expect(checkpoint.translationTail, 'A' * 1000);
        final resumed = await translateSegmented(
          (part) => Stream.fromIterable([
            TranslationUpdate(
              '${part.previousSourceTail}:${part.previousTranslationTail}',
            ),
            const TranslationCompleted(),
          ]),
          request,
          progress: checkpoint,
          usesSlidingContext: true,
        ).toList();
        final pairs = (resumed.last as TranslationCompleted).pairs;
        expect(pairs.map((p) => p.source).join(), request.sourceText);
        expect(pairs[1].translation, separator);
        expect(pairs.last.translation, '${'甲' * 1000}:${'A' * 1000}');
        expect(
          checkpoint.completedText,
          pairs.map((p) => p.translation).join(),
        );
      },
    );
  }

  test('3999 字可与下段合并到 6000 字，4000 字独立成片，合计 6001 字时整段后移', () {
    final short = '甲' * 3999;
    final paragraph = '乙' * 2000;
    final rest = '丙' * 4000;
    expect(splitTranslationSegments('$short\n$paragraph\n$rest'), [
      '$short\n$paragraph',
      '\n$rest',
    ]);
    final target = '甲' * 4000;
    expect(splitTranslationSegments('$target\n$paragraph\n$rest'), [
      target,
      '\n$paragraph\n',
      rest,
    ]);
    final overflow = '乙' * 2001;
    expect(splitTranslationSegments('$short\n$overflow\n$rest'), [
      '$short\n',
      '$overflow\n',
      rest,
    ]);
  });

  test('第三片只取紧邻前片的原译文各 1000 个字素，短译文不从首片补齐', () async {
    final first = '甲' * 4000;
    final second = '乙' * 4000;
    final third = '丙' * 4000;
    for (final translated in ['短译文', '👨‍👩‍👧' * 1001]) {
      Stream<TranslationEvent> translate(TranslationRequest request) async* {
        final text = request.sourceText.trim();
        if (text == first) {
          yield TranslationUpdate('首' * 2000);
        } else if (text == second) {
          yield TranslationUpdate(translated);
        } else {
          yield TranslationUpdate(
            '${request.previousSourceTail}|${request.previousTranslationTail}',
          );
        }
        yield const TranslationCompleted();
      }

      final events = await translateSegmented(
        translate,
        TranslationRequest(
          sourceText: '$first\n$second\n$third',
          targetLanguage: 'en',
        ),
        usesSlidingContext: true,
      ).toList();
      final pairs = (events.last as TranslationCompleted).pairs;
      expect(
        pairs.last.translation,
        '${'乙' * 1000}|${translated.characters.take(1000)}',
      );
    }
  });

  test('长文按 4000/6000 分包，超长段先句再硬切', () {
    final short = 'a' * 5000;
    expect(splitTranslationSegments(short), [short]);
    final packed = '${'p' * 3500}\n${'q' * 2000}';
    expect(splitTranslationSegments(packed), [packed]);
    final two = '${'a' * 4000}\n${'b' * 4000}';
    expect(splitTranslationSegments(two).length, 2);
    final hugeSentence = 'word ' * 2000;
    final chunks = splitTranslationSegments(hugeSentence);
    expect(chunks.length, greaterThan(1));
    expect(chunks.every((c) => c.characters.length <= 6000), isTrue);
    expect(chunks.join(), hugeSentence);
  });

  test('第二片失败仅保留第一片，续翻时带上 1000 字原文和短译文，Google 不带上下文', () async {
    final first = 'A' * 4000;
    final source = '$first\n${'B' * 4000}';
    final request = TranslationRequest(
      sourceText: source,
      targetLanguage: 'zh-CN',
    );
    final progress = TranslationProgress(request);
    final failed = await translateSegmented(
      (part) => part.sourceText == first
          ? Stream.fromIterable([
              const TranslationUpdate('T-A'),
              const TranslationCompleted(),
            ])
          : Stream.value(const TranslationFailure('第二片失败')),
      request,
      progress: progress,
      usesSlidingContext: true,
    ).toList();
    expect(failed.last, isA<TranslationFailure>());
    expect(failed.whereType<TranslationUpdate>().map((e) => e.addition), [
      'T-A',
    ]);
    expect(progress.completedText, 'T-A');
    expect(progress.nextIndex, 1);

    Stream<TranslationEvent> withContext(TranslationRequest part) async* {
      final text = part.sourceText.trimLeft()[0];
      final before = part.previousSourceTail ?? '';
      final translated = part.previousTranslationTail ?? '';
      yield TranslationUpdate('$text[$before|$translated]');
      yield const TranslationCompleted();
    }

    final resumed = await translateSegmented(
      withContext,
      request,
      usesSlidingContext: true,
      progress: progress,
    ).toList();
    final pairs = (resumed.last as TranslationCompleted).pairs;
    expect(progress.completedText, 'T-AB[${'A' * 1000}|T-A]');
    expect(pairs.map((p) => p.source).join(), source);
    final google = await translateSegmented(withContext, request).toList();
    expect(google.whereType<TranslationUpdate>().map((e) => e.addition), [
      'A[|]',
      'B[|]',
    ]);
  });

  test('批量段落翻译取消订阅后不挂起且关闭底层批次流', () async {
    final cancelled = Completer<void>();
    final started = Completer<void>();
    final provider = _HangingBatchProvider(
      onListen: () {
        if (!started.isCompleted) started.complete();
      },
      onCancel: () {
        if (!cancelled.isCompleted) cancelled.complete();
      },
    );
    final subscription = translateParagraphBatches(
      provider,
      const TranslationRequest(
        sourceText: 'Hello\nWorld',
        detectedLanguage: 'en',
        targetLanguage: 'zh-CN',
      ),
      maxChars: 4000,
      maxItems: 10,
    ).listen((_) {});
    await started.future.timeout(const Duration(seconds: 2));
    await subscription.cancel().timeout(const Duration(seconds: 2));
    await cancelled.future.timeout(const Duration(seconds: 2));
  });
}

class _HangingBatchProvider implements BatchTranslationProvider {
  _HangingBatchProvider({required this.onListen, required this.onCancel});

  final void Function() onListen;
  final void Function() onCancel;

  @override
  String get id => 'hanging-batch';
  @override
  bool get usesSlidingContext => false;
  @override
  bool get allowsParallelBatches => false;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) =>
      const Stream.empty();

  @override
  Stream<BatchTranslationEvent> translateBatch(
    BatchTranslationRequest request, {
    required HttpClient client,
  }) {
    late StreamController<BatchTranslationEvent> controller;
    controller = StreamController<BatchTranslationEvent>(
      onListen: onListen,
      onCancel: () {
        onCancel();
        return controller.close();
      },
    );
    return controller.stream;
  }
}
