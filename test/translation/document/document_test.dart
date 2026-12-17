import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/translation/document/document_app.dart';
import 'package:transnap/src/common/constants/translation/document.dart';
import 'package:transnap/src/translation/document/document_session.dart';

import '../../support/mock_channel.dart';
import '../../support/window_harness.dart';

void main() {
  testWidgets('超长文档选择部分页后逐页显示，只能导出已完成页，重试成功后可导出全部译文', (tester) async {
    setTestWindowSize(tester, const Size(760, 640));
    final folder = Directory.systemTemp.createTempSync('translation-output-');
    addTearDown(() => folder.deleteSync(recursive: true));
    var offline = true;
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case MethodNames.documentInfo:
          return {'id': 'book', 'name': '示例.pdf', 'count': 501};
        case DartEngineMethodNames.prepareDocument:
          return {'service': '模型服务', 'target': '中文', 'billable': true};
        case MethodNames.readDocumentPage:
          return 'page ${args!['number']}';
        case DartEngineMethodNames.translateDocumentPage:
          final text = (args!['texts'] as List).single;
          if (offline && text == 'page 501') {
            throw PlatformException(code: 'offline', message: '连接已中断');
          }
          return [text == 'page 501' ? '尾页' : '首页'];
        case MethodNames.saveTextFile:
          final file = File('${folder.path}/${args!['suggestedName']}');
          file.writeAsStringSync(args['text'] as String);
          return file.path;
      }
      return null;
    });
    await tester.pumpWidget(const DocumentApp());
    await tester.pumpAndSettle();
    expect(find.text(pageLimitMessage), findsOneWidget);
    expect(find.textContaining('使用 API 服务会产生调用费用'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '501,1');
    await tester.tap(find.text('开始翻译'));
    await tester.pumpAndSettle();
    expect(find.text('首页'), findsOneWidget);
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
    await tester.pumpAndSettle();
    expect(find.text('尾页'), findsOneWidget);
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('纯文本（仅译文）'));
    await tester.pumpAndSettle();
    expect(File('${folder.path}/示例-译文.txt').readAsStringSync(), '首页\n\n尾页');
  });
  test('页范围自然排序、去重、按实际选中页数限 500 页，不展开超长输入', () {
    expect(documentPages('', 500), List.generate(500, (i) => i + 1));
    expect(documentPages('8, 1-5，3-4, 7', 520), [1, 2, 3, 4, 5, 7, 8]);
    expect(documentPages('501-1000, 501', 1000), hasLength(500));
    for (final range in [
      '',
      '1-501',
      '1-500, 999',
      '0',
      '-3',
      '1,',
      '3-2',
      '1.4',
      '1001',
      '1-99999999999999999999999999',
    ]) {
      expect(
        () => documentPages(range, 1000),
        throwsFormatException,
        reason: range,
      );
    }
  });
  test('表格逐行提取，已完成页可以导出，失败页可单独重试且不覆盖已完成页', () async {
    var failed = true;
    final session = DocumentSession(
      read: (number) async => number == 1
          ? '# Heading\n\n| col 1 | col 2 |\n| --- | --- |\n| a | b |\n\n- item'
          : 'Next',
      translate: (texts) async {
        if (failed && texts.first == 'Next') {
          throw PlatformException(code: 'offline', message: '连接中断');
        }
        return [for (final text in texts) '译 $text'];
      },
      pause: (_) {},
    );
    await session.start('', 2);
    expect(session.pages.first.pairs!.map((p) => p.source), [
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
  test('提取未完成时暂停，页面留在待处理状态，继续后恢复处理', () async {
    final read = Completer<String>();
    final session = DocumentSession(
      read: (_) => read.future,
      translate: (texts) async => texts,
      pause: (_) {},
    );
    final running = session.start('', 1);
    session.togglePause();
    read.complete('正文');
    await running;
    expect(session.hasResults, isFalse);
    session.togglePause();
    await Future<void>.delayed(Duration.zero);
    expect(session.export(DocumentExport.text), '正文');
    session.dispose();
  });
}
