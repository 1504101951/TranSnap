import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/widgets/motion/app_motion.dart';
import 'package:transnap/src/translation/document/document_app.dart';
import 'package:transnap/src/translation/document/document_images.dart';
import 'package:transnap/src/translation/document/document_view.dart';
import 'package:transnap/src/common/constants/translation/document.dart';
import 'package:transnap/src/translation/document/document_session.dart';
import 'package:transnap/src/translation/live/live_region_session.dart';

import '../../support/capture_pixels.dart';
import '../../support/mock_channel.dart';
import '../../support/window_harness.dart';

ui.Image _image(int width, int height) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.white, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width, height);
  picture.dispose();
  return image;
}

Future<Uint8List> _png(int width, int height) async {
  final image = _image(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await awaitCaptureSource(tester);
  await tester.pumpAndSettle();
}

DocumentLayout _layout(List<String> texts) => DocumentLayout.fromMap({
  'width': 320,
  'height': 480,
  'blocks': [
    for (final (index, text) in texts.indexed)
      {'text': text, 'x': 20, 'y': 20 + index * 32, 'width': 280, 'height': 24},
  ],
});

Future<Map<int, DocumentRegion>> _locate(DocumentPage page) async => const {};

void main() {
  testWidgets('打开后直接翻译全部页，只能导出已完成页，重试成功后可导出全部译文', (tester) async {
    setTestWindowSize(tester, const Size(760, 640));
    final folder = Directory.systemTemp.createTempSync('translation-output-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final bytes = await tester.runAsync(() => _png(320, 480));
    var offline = true;
    final translated = <int, Map>{};
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case MethodNames.documentInfo:
          return {'id': 'book', 'name': '示例.pdf', 'count': 2};
        case DartEngineMethodNames.prepareDocument:
          return null;
        case MethodNames.readDocumentPage:
          return {
            'width': 320,
            'height': 480,
            'blocks': [
              {
                'text': 'page ${args!['number']}',
                'x': 20,
                'y': 20,
                'width': 280,
                'height': 24,
              },
            ],
          };
        case MethodNames.renderDocumentPage:
          if (args!['texts'] case final Map texts) {
            translated[args['number'] as int] = texts;
          }
          return bytes;
        case MethodNames.locateDocumentText:
          return <int, Object>{};
        case MethodNames.exportDocument:
          final file = File('${folder.path}/${args!['suggestedName']}');
          file.writeAsStringSync('${args['pages']}');
          return file.path;
        case DartEngineMethodNames.translateDocumentPage:
          final text = (args!['texts'] as List).single;
          if (offline && text == 'page 2') {
            throw PlatformException(code: 'offline', message: '连接已中断');
          }
          return {
            'texts': [text == 'page 2' ? '尾页' : '首页'],
            'alreadyTarget': false,
            'terms': <int, Object>{},
          };
        case MethodNames.saveTextFile:
          final file = File('${folder.path}/${args!['suggestedName']}');
          file.writeAsStringSync(args['text'] as String);
          return file.path;
      }
      return null;
    });
    await tester.pumpWidget(const DocumentApp());
    await _settle(tester);
    expect(find.text('第 1 / 2 页'), findsOneWidget);
    expect(find.text('连接已中断'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 2 页'), findsOneWidget);
    expect(find.text('连接已中断'), findsOneWidget);
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('双语 Markdown'));
    await tester.pumpAndSettle();
    expect(find.text('只导出已完成的页。'), findsOneWidget);
    await tester.tap(find.text('导出').last);
    await tester.pumpAndSettle();
    expect(
      File('${folder.path}/示例-译文.md').readAsStringSync(),
      '## 第 1 页\n\npage 1\n\n首页',
    );
    offline = false;
    await tester.tap(find.text('重试失败的页'));
    await _settle(tester);
    expect(find.text('连接已中断'), findsNothing);
    expect(translated, {
      1: {0: '首页'},
      2: {0: '尾页'},
    });
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 2 页'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('第 1 / 2 页'), findsOneWidget);
    final pictures = find.descendant(
      of: find.byType(DocumentView),
      matching: find.byType(RawImage),
    );
    expect(pictures, findsNWidgets(2));
    final original = tester.getSize(pictures.first);
    expect(
      tester.widget<RawImage>(pictures.first).image,
      isNot(same(tester.widget<RawImage>(pictures.last).image)),
    );
    Future<void> shortcut(LogicalKeyboardKey key, {bool ctrl = false}) async {
      final modifier = ctrl
          ? LogicalKeyboardKey.controlLeft
          : LogicalKeyboardKey.metaLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
    }

    await shortcut(LogicalKeyboardKey.minus);
    expect(tester.getSize(pictures.first), original);
    await shortcut(LogicalKeyboardKey.equal, ctrl: true);
    expect(
      tester.getSize(pictures.first).height,
      closeTo(original.height * 1.25, 0.01),
    );
    for (var i = 0; i < 7; i++) {
      await shortcut(LogicalKeyboardKey.equal);
    }
    expect(tester.getSize(pictures.first), original * 4);
    expect(tester.getSize(pictures.last), original * 4);
    final y = tester.getTopLeft(pictures.first).dy;
    await tester.drag(pictures.last, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(pictures.first).dy, lessThan(y));
    expect(
      tester.getTopLeft(pictures.first).dy,
      tester.getTopLeft(pictures.last).dy,
    );
    await shortcut(LogicalKeyboardKey.digit0);
    expect(tester.getSize(pictures.first), original);
    expect(tester.getSize(pictures.last), original);
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('纯文本（仅译文）'));
    await tester.pumpAndSettle();
    expect(File('${folder.path}/示例-译文.txt').readAsStringSync(), '首页\n\n尾页');
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('译文 PDF'));
    await tester.pumpAndSettle();
    expect(
      File('${folder.path}/示例-译文.pdf').readAsStringSync(),
      '[{number: 1, texts: {0: 首页}, terms: {}}, {number: 2, texts: {0: 尾页}, terms: {}}]',
    );
  });
  testWidgets('未完成显示原页与等待环，悬停两侧对应高亮，目标语言页不盖住原文', (tester) async {
    setTestWindowSize(tester, const Size(1120, 760));
    final bytes = await tester.runAsync(() => _png(320, 480));
    final translation = Completer<Map<String, Object>>();
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      switch (call.method) {
        case MethodNames.documentInfo:
          return {'id': 'single', 'name': '正文.pdf', 'count': 1};
        case DartEngineMethodNames.prepareDocument:
          return null;
        case MethodNames.renderDocumentPage:
          return bytes;
        case MethodNames.readDocumentPage:
          return {
            'width': 320,
            'height': 480,
            'blocks': [
              {'text': '正文', 'x': 20, 'y': 20, 'width': 280, 'height': 24},
            ],
          };
        case DartEngineMethodNames.translateDocumentPage:
          return translation.future;
      }
      return null;
    });
    await tester.pumpWidget(const DocumentApp());
    await tester.pump();
    await awaitCaptureSource(tester);
    final ring = find.byWidgetPredicate(
      (widget) => widget is BusyRing && widget.active,
    );
    expect(ring, findsOneWidget);
    final images = find.descendant(
      of: find.byType(DocumentView),
      matching: find.byType(RawImage),
    );
    expect(images, findsNWidgets(2));
    expect(tester.getCenter(ring), tester.getCenter(images.last));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final highlights = find.descendant(
      of: find.byType(DocumentView),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color?.a == 0.12,
      ),
    );
    for (final image in [images.first, images.last]) {
      final page = tester.getRect(image);
      await mouse.moveTo(
        Offset(page.center.dx, page.top + page.height * 32 / 480),
      );
      await tester.pump();
      expect(highlights, findsNWidgets(2));
      await mouse.moveTo(page.center);
      await tester.pump();
      expect(highlights, findsNothing);
    }
    translation.complete({
      'texts': ['正文'],
      'alreadyTarget': true,
      'terms': <int, Object>{},
    });
    await tester.pumpAndSettle();
    expect(find.text('本页已是目标语言'), findsOneWidget);
    expect(
      tester.widget<RawImage>(images.first).image,
      same(tester.widget<RawImage>(images.last).image),
    );
    expect(ring, findsNothing);
  });

  test('识别矩形在图内裁剪，图外、空内容和无效坐标不进入译文盖层', () {
    final layout = DocumentLayout.fromMap({
      'width': 100,
      'height': 200,
      'blocks': [
        for (final x in [-4, 120, double.nan])
          {'text': '保留', 'x': x, 'y': 190, 'width': 25, 'height': 16},
        {'text': ' ', 'x': 5, 'y': 0, 'width': 25, 'height': 16},
      ],
    });
    expect(layout.blocks.single.rect, const Rect.fromLTWH(0, 190, 21, 10));
    expect(
      () => DocumentLayout.fromMap({'width': 0, 'height': 1}),
      throwsFormatException,
    );
  });

  test('翻至远页时先显示当前页，不等旧邻页渲染或被迟到的图覆盖', () async {
    final started = Completer<void>();
    final slow = Completer<Uint8List>();
    final visible = Completer<void>();
    final images = DocumentImages((number, edge, _) async {
      if (number != 2) return _png(number * 10, 2);
      if (!started.isCompleted) started.complete();
      return slow.future;
    });
    images.addListener(() {
      if (images.image?.width == 40 && !visible.isCompleted) visible.complete();
    });
    const pages = [1, 2, 3, 4];
    images.show(pages, 0, 80, 1);
    await started.future;
    expect(images.image!.width, 10);
    images.show(pages, 3, 80, 1);
    try {
      await visible.future.timeout(const Duration(seconds: 3));
      final current = images.image!;
      expect(current.width, 40);
      slow.complete(await _png(20, 2));
      await Future<void>.delayed(Duration.zero);
      expect(images.image, same(current));
    } finally {
      if (!slow.isCompleted) slow.complete(await _png(20, 2));
      images.dispose();
    }
    expect(images.image, isNull);
  });

  test('快速翻页丢弃迟到的旧图，邻页可立即显示，关闭后释放图像', () async {
    final lateFirst = Completer<Uint8List>();
    final ready = Completer<void>();
    final images = DocumentImages((number, edge, _) async {
      if (number == 1) return lateFirst.future;
      return _png(number * 10, 2);
    });
    images.addListener(() {
      if (images.image?.width == 40 && !ready.isCompleted) ready.complete();
    });
    images.show([1, 2, 3, 4, 5], 0, 80, 1);
    images.show([1, 2, 3, 4, 5], 3, 80, 1);
    lateFirst.complete(await _png(10, 2));
    await ready.future;
    final fourth = images.image!;
    expect(fourth.width, 40);
    images.show([1, 2, 3, 4, 5], 4, 80, 1);
    images.show([1, 2, 3, 4, 5], 3, 80, 1);
    expect(images.image, same(fourth));
    images.dispose();
    expect(images.image, isNull);
    expect(fourth.debugDisposed, isTrue);
  });

  test('表格逐行提取，已完成页可以导出，失败页可单独重试且不覆盖已完成页', () async {
    var failed = true;
    final session = DocumentSession(
      read: (number) async => _layout(
        number == 1 ? ['Heading', 'col 1\tcol 2', 'a\tb', 'item'] : ['Next'],
      ),
      translate: (texts) async {
        if (failed && texts.first == 'Next') {
          throw PlatformException(code: 'offline', message: '连接中断');
        }
        return ParagraphResult([for (final text in texts) '译 $text']);
      },
      locate: _locate,
      pause: (_) {},
    );
    await session.start(2);
    expect(session.pages.first.layout!.blocks.map((block) => block.text), [
      'Heading',
      'col 1\tcol 2',
      'a\tb',
      'item',
    ]);
    expect(session.pages.last.error, '连接中断');
    expect(session.export(DocumentExport.bilingual), isNot(contains('第 2 页')));
    failed = false;
    await session.retry(session.pages.last);
    expect(session.hasFailures, isFalse);
    expect(
      session.export(DocumentExport.text),
      '译 Heading\n\n译 col 1\tcol 2\n\n译 a\tb\n\n译 item\n\n译 Next',
    );
    expect(
      session.export(DocumentExport.translation),
      contains('## 第 2 页\n\n译 Next'),
    );
    session.dispose();
  });
  testWidgets('中文段落两侧默认标出英文与它的译文，悬停时整段对照', (tester) async {
    setTestWindowSize(tester, const Size(1120, 760));
    final bytes = await tester.runAsync(() => _png(320, 480));
    Map? rendered;
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      switch (call.method) {
        case MethodNames.documentInfo:
          return {'id': 'mixed', 'name': '混排.pdf', 'count': 1};
        case MethodNames.renderDocumentPage:
          final args = call.arguments as Map;
          if (args['texts'] != null) rendered = args['terms'] as Map;
          return bytes;
        case MethodNames.readDocumentPage:
          return {
            'width': 320,
            'height': 480,
            'blocks': [
              {'text': 'Hello', 'x': 20, 'y': 20, 'width': 40, 'height': 20},
              {
                'text': '返回 cards 列表',
                'x': 20,
                'y': 200,
                'width': 200,
                'height': 20,
              },
            ],
          };
        case MethodNames.locateDocumentText:
          expect((call.arguments as Map)['terms'], {
            1: [
              [3, 8, 3, 5],
            ],
          });
          return {
            0: {
              'bounds': [20.0, 20.0, 120.0, 50.0],
              'source': <Object>[],
              'target': <Object>[],
            },
            1: {
              'bounds': [20.0, 200.0, 180.0, 20.0],
              'source': [
                [60.0, 200.0, 50.0, 20.0],
              ],
              'target': [
                [62.0, 200.0, 24.0, 20.0],
              ],
            },
          };
        case DartEngineMethodNames.translateDocumentPage:
          return {
            'texts': ['你好，这是译文', '返回 卡片 列表'],
            'alreadyTarget': false,
            'terms': {
              1: [
                [3, 8, 3, 5],
              ],
            },
          };
      }
      return null;
    });
    await tester.pumpWidget(const DocumentApp());
    await _settle(tester);
    final images = find.descendant(
      of: find.byType(DocumentView),
      matching: find.byType(RawImage),
    );
    Finder tinted(double alpha) => find.descendant(
      of: find.byType(DocumentView),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color?.a == alpha,
      ),
    );
    expect(rendered, {
      1: [
        [3, 8, 3, 5],
      ],
    });
    final marks = tinted(0.2);
    final highlights = tinted(0.12);
    final left = tester.getRect(images.first);
    final right = tester.getRect(images.last);
    final scale = left.width / 320;
    Matcher at(Rect page, Rect rect) => rectMoreOrLessEquals(
      Rect.fromLTWH(
        page.left + rect.left * scale,
        page.top + rect.top * scale,
        rect.width * scale,
        rect.height * scale,
      ),
      epsilon: 0.01,
    );
    void expectMarks() {
      expect(marks, findsNWidgets(2));
      expect(
        tester.getRect(marks.first),
        at(left, const Rect.fromLTWH(60, 200, 50, 20)),
      );
      expect(
        tester.getRect(marks.last),
        at(right, const Rect.fromLTWH(62, 200, 24, 20)),
      );
    }

    expectMarks();
    expect(highlights, findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(right.topLeft + const Offset(130, 65) * scale);
    await tester.pump();
    expect(highlights, findsNWidgets(2));
    expect(
      tester.getRect(highlights.first),
      at(left, const Rect.fromLTWH(20, 20, 40, 20)),
    );
    expect(
      tester.getRect(highlights.last),
      at(right, const Rect.fromLTWH(20, 20, 120, 50)),
    );
    await mouse.moveTo(left.topLeft + const Offset(200, 210) * scale);
    await tester.pump();
    expect(highlights, findsNWidgets(2));
    expect(
      tester.getRect(highlights.first),
      at(left, const Rect.fromLTWH(20, 200, 200, 20)),
    );
    expect(
      tester.getRect(highlights.last),
      at(right, const Rect.fromLTWH(20, 200, 180, 20)),
    );
    expectMarks();
  });

  test('重新翻译只替换当前页，优先于其他待处理页，失败后仍可重试', () async {
    final third = Completer<void>();
    final startedThird = Completer<void>();
    final counts = <String, int>{};
    final order = <String>[];
    var offline = false;
    final session = DocumentSession(
      read: (number) async => _layout(['$number']),
      translate: (texts) async {
        final text = texts.single;
        order.add(text);
        if (offline) throw PlatformException(code: 'offline', message: '连接中断');
        final count = counts.update(text, (n) => n + 1, ifAbsent: () => 1);
        if (text == '3' && count == 1) {
          startedThird.complete();
          await third.future;
        }
        return ParagraphResult(['译 $text-$count']);
      },
      locate: _locate,
      pause: (_) {},
    );
    final running = session.start(4);
    await startedThird.future;
    unawaited(session.retranslate());
    expect(session.current.pending, isTrue);
    expect(session.completed, 1);
    third.complete();
    await running;
    expect(order, ['1', '2', '3', '1', '4']);
    expect(
      session.export(DocumentExport.text),
      '译 1-2\n\n译 2-1\n\n译 3-1\n\n译 4-1',
    );
    offline = true;
    await session.retranslate();
    expect(session.current.error, '连接中断');
    expect(session.completed, 3);
    offline = false;
    await session.retry();
    expect(session.current.changes?.texts, {0: '译 1-3'});
    session.dispose();
  });

  test('重新翻译后不再显示旧译文图，原图保留', () async {
    final images = DocumentImages(
      (number, edge, changes) => _png(changes?.texts[0] == '新' ? 30 : 20, 2),
    );
    Future<void> shown(bool Function() ready) async {
      final done = Completer<void>();
      void check() {
        if (ready() && !done.isCompleted) done.complete();
      }

      images.addListener(check);
      check();
      await done.future.timeout(const Duration(seconds: 3));
      images.removeListener(check);
    }

    images.show(
      [1],
      0,
      80,
      1,
      [
        const DocumentChanges({0: '旧'}),
      ],
    );
    await shown(() => images.translated?.width == 20);
    final original = images.image;
    images.show([1], 0, 80, 1, [null]);
    expect(images.translated, isNull);
    expect(images.image, same(original));
    images.show(
      [1],
      0,
      80,
      1,
      [
        const DocumentChanges({0: '新'}),
      ],
    );
    await shown(() => images.translated != null);
    expect(images.translated!.width, 30);
    images.dispose();
  });

  test('提取未完成时暂停，页面留在待处理状态，继续后恢复处理', () async {
    final read = Completer<DocumentLayout>();
    final session = DocumentSession(
      read: (_) => read.future,
      translate: (texts) async => ParagraphResult(texts, alreadyTarget: true),
      locate: _locate,
      pause: (_) {},
    );
    final running = session.start(1);
    session.togglePause();
    read.complete(_layout(['正文']));
    await running;
    expect(session.hasResults, isFalse);
    session.togglePause();
    await Future<void>.delayed(Duration.zero);
    expect(session.export(DocumentExport.text), '正文');
    session.dispose();
  });

  test('第 1 页开始，跳往 4 后处理到末页，回看已完成页不打断顺序，未翻译的版面最多两页', () async {
    final first = Completer<void>();
    final fourth = Completer<void>();
    final startedFourth = Completer<void>();
    final order = <int>[];
    final session = DocumentSession(
      read: (number) async => _layout(['$number']),
      translate: (texts) async {
        final page = int.parse(texts.single);
        if (page == 1) await first.future;
        if (page == 4) {
          startedFourth.complete();
          await fourth.future;
        }
        return ParagraphResult(['译 $page']);
      },
      locate: _locate,
      pause: (_) {},
    );
    session.addListener(() {
      for (final page in session.pages) {
        if (page.result != null && !order.contains(page.number)) {
          order.add(page.number);
        }
      }
      expect(
        session.pages.where((p) => p.pending && p.layout != null).length,
        lessThanOrEqualTo(2),
      );
    });
    final running = session.start(5);
    await Future<void>.delayed(Duration.zero);
    expect(session.pages.where((p) => p.layout != null).map((p) => p.number), [
      1,
      2,
    ]);
    session.select(3);
    expect(session.current.number, 4);
    first.complete();
    await startedFourth.future;
    expect(session.completed, 1);
    expect(session.export(DocumentExport.text), '译 1');
    session.select(0);
    fourth.complete();
    await running;
    expect(order, [1, 4, 5, 2, 3]);
    expect(session.current.number, 1);
    expect(
      session.export(DocumentExport.text),
      '译 1\n\n译 2\n\n译 3\n\n译 4\n\n译 5',
    );
    session.dispose();
    expect(session.pages, isEmpty);
  });

  test('跳页后不等待旧页的慢速预取，补页时仍然满足两页上限', () async {
    final delayed = Completer<DocumentLayout>();
    final session = DocumentSession(
      read: (n) async => n == 2 ? delayed.future : _layout(['$n']),
      translate: (texts) async => ParagraphResult(['译 ${texts.single}']),
      locate: _locate,
      pause: (_) {},
    );
    final running = session.start(4);
    await Future<void>.delayed(Duration.zero);
    expect(session.export(DocumentExport.text), '译 1');
    session.select(3);
    await Future<void>.delayed(Duration.zero);
    try {
      expect(session.current.result?.texts, ['译 4']);
      expect(session.export(DocumentExport.text), '译 1\n\n译 4');
    } finally {
      delayed.complete(_layout(['2']));
      await running;
    }
    expect(session.export(DocumentExport.text), '译 1\n\n译 2\n\n译 3\n\n译 4');
    session.dispose();
  });

  test('切页时未结束的提取不会抢先翻译，关闭后在途请求不再写回', () async {
    final first = Completer<DocumentLayout>();
    final last = Completer<void>();
    final session = DocumentSession(
      read: (number) async => number == 1 ? first.future : _layout(['$number']),
      translate: (texts) async {
        if (texts.single == '1') await last.future;
        return ParagraphResult(texts, alreadyTarget: true);
      },
      locate: _locate,
      pause: (_) {},
    );
    final running = session.start(3);
    session.select(2);
    first.complete(_layout(['1']));
    await Future<void>.delayed(Duration.zero);
    expect(session.current.result?.alreadyTarget, isTrue);
    expect(session.export(DocumentExport.text), '3');
    session.dispose();
    last.complete();
    await running;
    expect(session.export(DocumentExport.text), isEmpty);
  });

  test('空白页不显示同语种提示，段落数不符的页保留原图且不导出', () async {
    final session = DocumentSession(
      read: (number) async => _layout(number == 1 ? [] : ['段落']),
      translate: (texts) async => const ParagraphResult([]),
      locate: _locate,
      pause: (_) {},
    );
    await session.start(2);
    expect(session.current.result?.alreadyTarget, isFalse);
    expect(session.completed, 1);
    expect(session.pages.last.error, isNotEmpty);
    expect(session.export(DocumentExport.bilingual), '## 第 1 页');
    session.dispose();
  });

  test('被过滤的段落不改变译文对应的原生序号，未变化的段落不重排', () {
    final page = DocumentPage(1)
      ..layout = DocumentLayout.fromMap({
        'width': 100,
        'height': 100,
        'blocks': [
          {'text': '图外', 'x': 120, 'y': 0, 'width': 10, 'height': 10},
          {'text': 'Hello', 'x': 0, 'y': 0, 'width': 50, 'height': 10},
          {'text': '不变', 'x': 0, 'y': 20, 'width': 50, 'height': 10},
        ],
      })
      ..result = const ParagraphResult(['你好', '不变']);
    expect(page.changes?.texts, {1: '你好'});
  });

  test('解码图按宽高乘 4 计入 500 MB，保留当前与相邻页，按最近使用顺序淘汰', () {
    expect(documentImageBudget, 500000000);
    final cache = DocumentImageCache(limit: 5 * 2 * 2 * 4);
    final images = [for (var i = 0; i < 7; i++) _image(2, 2)];
    for (var index = 0; index < 5; index++) {
      expect(cache.put(index, images[index], 2), isTrue);
    }
    cache.show(0, zoomed: false);
    cache.show(2, zoomed: false);
    expect(cache.put(5, images[5], 2), isTrue);
    expect(cache.visible, same(images[2]));
    expect(cache.bytes, 80);
    expect(images[4].debugDisposed, isTrue);
    expect([
      for (final i in [0, 1, 2, 3, 5]) cache.edge(i),
    ], everyElement(2));
    expect(cache.put(2, images[6], 2, zoomed: true), isTrue);
    expect(cache.visible, same(images[6]));
    expect(images[0].debugDisposed, isTrue);
    cache.show(3, zoomed: true);
    expect(images[6].debugDisposed, isTrue);
    expect(cache.visible, same(images[3]));
    expect(cache.bytes, 64);
    cache.dispose();
    expect(images.every((image) => image.debugDisposed), isTrue);
    expect(cache.bytes, 0);
  });

  test('单图超预算与全部候选页受保护时都不挤掉可见图', () {
    final cache = DocumentImageCache(limit: 3 * 2 * 2 * 4);
    cache.show(1, zoomed: false);
    for (var index = 0; index < 3; index++) {
      cache.put(index, _image(2, 2), 2);
    }
    final visible = cache.visible!;
    final large = _image(4, 4);
    expect(cache.put(1, large, 4, zoomed: true), isFalse);
    expect(large.debugDisposed, isTrue);
    final extra = _image(1, 1);
    expect(cache.put(3, extra, 1), isFalse);
    expect(extra.debugDisposed, isTrue);
    expect(cache.visible, same(visible));
    expect(cache.bytes, 48);
    cache.dispose();
  });

  test('译文图与原图各自缓存，共用同一上限并随翻页释放放大图', () {
    final cache = DocumentImageCache(limit: 4 * 2 * 2 * 4);
    cache.show(0, zoomed: true);
    final original = _image(2, 2);
    final translated = _image(2, 2);
    final detail = _image(2, 2);
    expect(cache.put(0, original, 2), isTrue);
    expect(cache.translated, isNull);
    expect(cache.put(0, translated, 2, translated: true), isTrue);
    expect(cache.put(0, detail, 4, zoomed: true, translated: true), isTrue);
    expect(cache.visible, same(original));
    expect(cache.translated, same(detail));
    expect(cache.bytes, 48);
    cache.show(1, zoomed: false);
    expect(detail.debugDisposed, isTrue);
    expect(cache.translated, isNull);
    cache.show(0, zoomed: false);
    expect(cache.translated, same(translated));
    cache.dispose();
  });

  test('放大仅显示当前页长边不超过 3072 的清晰图，恢复整页释放放大图', () async {
    final images = DocumentImages((number, edge, _) => _png(edge, 2));
    final ready = Completer<void>();
    images.addListener(() {
      if (images.image?.width == 3072 && !ready.isCompleted) ready.complete();
    });
    images.show([1], 0, 1024, 4);
    await ready.future;
    final detail = images.image!;
    images.show([1], 0, 1024, 1);
    expect(images.image?.width, 1024);
    expect(detail.debugDisposed, isTrue);
    final base = images.image!;
    images.dispose();
    expect(base.debugDisposed, isTrue);
  });
}
