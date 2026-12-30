import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/history.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/history/recordings/meeting.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/common/constants/style/appearance_modes.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/widgets/motion/app_motion.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/common/widgets/window/window_drag_area.dart';
import 'package:transnap/src/history/history_app.dart';
import 'package:transnap/src/history/history_session.dart';
import 'package:transnap/src/common/widgets/glass/glass_empty_state.dart';
import 'package:transnap/src/history/history_list_card.dart';
import 'package:transnap/src/history/history_requests.dart';
import 'package:transnap/src/history/translation/translation_history.dart';
import 'package:transnap/src/history/vocabulary/vocabulary_page.dart';

import '../support/line_icons.dart';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';

import '../support/mock_channel.dart';
import '../support/window_harness.dart';

Future<TestGesture> _startMouse(WidgetTester tester) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  addTearDown(gesture.removePointer);
  return gesture;
}

Future<void> _hoverRow(
  WidgetTester tester,
  TestGesture mouse,
  Finder finder,
) async {
  await mouse.moveTo(tester.getCenter(finder));
  await tester.pumpAndSettle();
}

void main() {
  const channel = MethodChannel('test/history-window');
  late Database database;
  late TranslationHistoryStore store;

  setUp(() {
    database = sqlite3.openInMemory();
    store = TranslationHistoryStore(
      database,
      now: () => DateTime.fromMillisecondsSinceEpoch(0),
      onChanged: () {
        unawaited(
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall(MethodNames.historyChanged, {
                    'section': HistorySection.history.name,
                  }),
                ),
                (_) {},
              ),
        );
      },
    );
    mockChannel(channel, (call) async {
      try {
        return handleHistoryRequest(store, call);
      } on SqliteException catch (error) {
        throw PlatformException(
          code: 'history_storage',
          message: error.message,
        );
      }
    });
  });
  tearDown(() {
    database.close();
  });

  testWidgets('录音在截图之后，只在录音数据变更时刷新，翻译历史刷新不重置录音列表', (tester) async {
    setTestWindowSize(tester, const Size(520, 640));
    var title = '例会';
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.meetingList) {
        final query = (call.arguments as Map)['query'] as String;
        return [
          if (title.contains(query))
            MeetingInfo(
              id: 'local',
              title: title,
              started: DateTime(2026, 12, 17, 10, 30).millisecondsSinceEpoch,
              duration: 92000,
              source: MeetingSource.both,
              people: '我 / 对方',
              status: MeetingStatus.transcribed,
              progress: 100,
            ).toMap(),
        ];
      }
      return handleHistoryRequest(store, call);
    });
    await tester.pumpWidget(
      const HistoryApp(
        channel: channel,
        capabilities: {
          PlatformCapability.screenshot,
          PlatformCapability.dictionary,
          PlatformCapability.speech,
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('录音').first).dx,
      greaterThan(tester.getCenter(find.text('截图').first).dx),
    );
    await emitChannelCall(channel, MethodNames.showRecordings);
    await tester.pumpAndSettle();
    expect(find.text('例会'), findsOneWidget);
    expect(find.text('01:32 · 我 / 对方'), findsOneWidget);
    expect(find.text('已转写'), findsNothing);
    final row = find.ancestor(
      of: find.text('例会'),
      matching: find.byType(HistoryHoverRow),
    );
    final height = tester.getSize(row).height;
    expect(height, closeTo(59, 1));
    final mouse = await _startMouse(tester);
    await _hoverRow(tester, mouse, row);
    expect(find.byTooltip('重命名').hitTestable(), findsOneWidget);
    expect(find.byTooltip('删除').hitTestable(), findsOneWidget);
    expect(tester.getSize(row).height, height);
    final time = find.text('10:30');
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(of: time, matching: find.byType(Opacity)).first,
          )
          .opacity,
      0,
    );
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(of: time, matching: find.byType(Opacity)).first,
          )
          .opacity,
      1,
    );
    title = '讨论会';
    await emitChannelCall(channel, MethodNames.historyChanged, {
      'section': HistorySection.history.name,
    });
    await tester.pumpAndSettle();
    expect(find.text('例会'), findsOneWidget);
    expect(find.text('讨论会'), findsNothing);
    await emitChannelCall(channel, MethodNames.recordingsChanged);
    await tester.pumpAndSettle();
    expect(find.text('讨论会'), findsOneWidget);
    expect(find.text('例会'), findsNothing);
  });

  testWidgets('不同历史分段独立刷新，隐藏时合并变更并保留其他分段的分页、查询和勾选', (tester) async {
    setTestWindowSize(tester, const Size(520, 640));
    for (var index = 0; index < translationHistoryPageSize + 2; index++) {
      store.insert(
        sourceText: 'word-$index',
        translatedText: '译文-$index',
        detectedLanguage: 'en',
        targetLanguage: 'zh-CN',
        providerId: 'test',
        completedAt: index + 1,
      );
    }
    var word = 'apple';
    var hasImage = true;
    final image = File('assets/app-icon.png').absolute.path;
    mockChannel(
      channel,
      (call) async => switch (call.method) {
        DartEngineMethodNames.vocabularyList => [
          {'word': word, 'translation': '释义', 'definition': '', 'addedAt': 1},
        ],
        DartEngineMethodNames.screenshotHistoryList => [
          if (hasImage)
            {
              'id': 1,
              'path': image,
              'width': 32,
              'height': 32,
              'capturedAt': 1,
              'exists': true,
            },
        ],
        MethodNames.screenshotHistoryRecording => true,
        _ => handleHistoryRequest(store, call),
      },
    );
    Future<void> change(HistorySection section) async {
      await emitChannelCall(channel, MethodNames.historyChanged, {
        'section': section.name,
      });
      await tester.pumpAndSettle();
    }

    Future<void> select(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('history-search')),
      'word',
    );
    await tester.pump(HistorySession.searchDelay);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1100));
    await tester.pumpAndSettle();
    expect(find.text('word-0'), findsOneWidget);
    await select('生词本');
    expect(find.text('apple'), findsOneWidget);
    await select('截图');
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 张'), findsOneWidget);
    hasImage = false;
    word = 'orange';
    await change(HistorySection.vocabulary);
    word = 'banana';
    await change(HistorySection.vocabulary);
    expect(find.text('apple', skipOffstage: false), findsOneWidget);
    expect(find.text('已选 1 张'), findsOneWidget);
    await select('翻译');
    expect(find.text('word-0'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('history-search')))
          .controller!
          .text,
      'word',
    );
    await select('生词本');
    expect(find.text('banana'), findsOneWidget);
    word = 'pear';
    await change(HistorySection.vocabulary);
    expect(find.text('pear'), findsOneWidget);
    await select('截图');
    expect(find.text('已选 1 张'), findsOneWidget);
    await change(HistorySection.screenshots);
    expect(find.text('还没有截图记录'), findsOneWidget);
    store.insert(
      sourceText: 'word-new',
      translatedText: '最新译文',
      detectedLanguage: 'en',
      targetLanguage: 'zh-CN',
      providerId: 'test',
      completedAt: 99,
    );
    await tester.pumpAndSettle();
    expect(find.text('word-new', skipOffstage: false), findsNothing);
    await select('翻译');
    expect(find.text('word-new'), findsOneWidget);
    expect(find.text('word-0'), findsNothing);
  });

  testWidgets('生词和截图快速变更时，先前的加载结果迟到也不能恢复已删除的数据', (tester) async {
    setTestWindowSize(tester, const Size(520, 640));
    final words = Completer<List<Map<String, Object>>>();
    final images = Completer<List<Map<String, Object>>>();
    final cleared = <HistorySection>{};
    mockChannel(
      channel,
      (call) async => switch (call.method) {
        DartEngineMethodNames.vocabularyList =>
          cleared.contains(HistorySection.vocabulary) ? [] : words.future,
        DartEngineMethodNames.screenshotHistoryList =>
          cleared.contains(HistorySection.screenshots) ? [] : images.future,
        MethodNames.screenshotHistoryRecording => true,
        _ => handleHistoryRequest(store, call),
      },
    );
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    Future<void> clearWhileLoading(String label, HistorySection section) async {
      await tester.tap(find.text(label).first);
      await tester.pump();
      await tester.pump();
      cleared.add(section);
      await emitChannelCall(channel, MethodNames.historyChanged, {
        'section': section.name,
      });
      await tester.pumpAndSettle();
    }

    await clearWhileLoading('生词本', HistorySection.vocabulary);
    words.complete([
      {'word': 'apple', 'translation': '释义', 'definition': '', 'addedAt': 1},
    ]);
    await tester.pumpAndSettle();
    expect(find.text('还没有生词'), findsOneWidget);
    await clearWhileLoading('截图', HistorySection.screenshots);
    images.complete([
      {
        'id': 1,
        'path': File('assets/app-icon.png').absolute.path,
        'width': 32,
        'height': 32,
        'capturedAt': 1,
        'exists': true,
      },
    ]);
    await tester.pumpAndSettle();
    expect(find.text('还没有截图记录'), findsOneWidget);
  });

  testWidgets('平台不提供词典与截图时历史窗口只保留翻译历史，不显示分段控件', (tester) async {
    store.insert(
      sourceText: 'source',
      translatedText: 'translation',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: DateTime(2026, 9, 19, 9, 30).millisecondsSinceEpoch,
      sourceLabel: 'Safari',
    );
    await tester.pumpWidget(
      const HistoryApp(
        capabilities: {PlatformCapability.permissions},
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((widget) => widget is NativeGlassSegments),
      findsNothing,
    );
    expect(find.text('生词本'), findsNothing);
    expect(find.text('截图'), findsNothing);
    expect(find.text('translation'), findsOneWidget);
  });

  testWidgets('历史随外观切换保持来源和正文可读，标题栏居中分段且收到新增事件自动刷新', (tester) async {
    final completedAt = DateTime(2026, 9, 19, 9, 30).millisecondsSinceEpoch;
    store.insert(
      sourceText: 'old source',
      translatedText: 'old translation',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: completedAt,
      sourceLabel: 'Safari',
    );
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((widget) => widget is NativeGlassSegments),
      findsOneWidget,
    );
    expect(find.text('翻译'), findsOneWidget);

    for (final mode in [AppearanceModes.dark, AppearanceModes.light]) {
      GlassAppearance.current.value = GlassAppearance(mode: mode);
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('Safari · 09:30'))).brightness,
        mode == AppearanceModes.light ? Brightness.light : Brightness.dark,
      );
      final expected = mode == AppearanceModes.light
          ? Colors.black
          : Colors.white;
      final translation = tester.widget<SelectableText>(
        find.ancestor(
          of: find.text('old translation'),
          matching: find.byType(SelectableText),
        ),
      );
      expect(translation.style!.color, expected);
    }
    store.insert(
      sourceText: 'new source',
      translatedText: 'new translation',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: completedAt + 60000,
      sourceLabel: 'Notes',
    );
    await tester.pumpAndSettle();
    expect(find.text('Notes · 09:31'), findsOneWidget);
    expect(find.text('new translation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    GlassAppearance.current.value = const GlassAppearance();
  });

  testWidgets('分段在 38pt 标题栏带内居中，空白处拖动转给原生窗口（#67）', (tester) async {
    final calls = <String>[];
    mockChannel(channel, (call) async {
      calls.add(call.method);
      if (call.method == MethodNames.startWindowDrag) return null;
      return handleHistoryRequest(store, call);
    });
    setTestWindowSize(tester, const Size(520, 640));
    store.insert(
      sourceText: 'hello',
      translatedText: '你好',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: 1,
      sourceLabel: 'Notes',
    );
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    final segments = find.byWidgetPredicate(
      (widget) => widget is NativeGlassSegments,
    );
    expect(
      tester.getCenter(segments).dy,
      GlassMetrics.compactTitlebarHeight / 2,
    );
    expect(tester.getCenter(segments).dx, 260);
    expect(find.byType(NativeGlassSwitch), findsNothing);

    await tester.dragFrom(const Offset(90, 19), const Offset(40, 30));
    await tester.pumpAndSettle();
    expect(
      calls.where((method) => method == MethodNames.startWindowDrag),
      hasLength(1),
    );

    await tester.tap(find.byKey(const ValueKey('history-filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes').last);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(
        find
            .ancestor(
              of: findLineIcon(LucideIcons.x),
              matching: find.byType(InkWell),
            )
            .first,
      ),
      const Size.square(GlassMetrics.minTouchTarget),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('重新翻译把记录原文与来源交给翻译卡片', (tester) async {
    store.insert(
      sourceText: 'Hello',
      translatedText: '你好',
      detectedLanguage: 'en',
      targetLanguage: 'zh-CN',
      providerId: 'google',
      completedAt: DateTime(2026, 9, 19, 9, 30).millisecondsSinceEpoch,
      sourceLabel: 'Notes',
    );
    Object? sent;
    mockChannel(channel, (call) async {
      if (call.method == MethodNames.translateText) {
        sent = call.arguments;
        return null;
      }
      return handleHistoryRequest(store, call);
    });
    await tester.pumpWidget(
      const HistoryApp(
        capabilities: {PlatformCapability.permissions},
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    final mouse = await _startMouse(tester);
    await _hoverRow(tester, mouse, find.text('Hello'));
    await tester.tap(find.byTooltip('重新翻译'));
    await tester.pumpAndSettle();
    expect(sent, {'text': 'Hello', 'sourceAppName': 'Notes'});
  });

  testWidgets('按日期分组共用一张卡片，译文在原文上方，滚动可读第三页', (tester) async {
    setTestWindowSize(tester, const Size(520, 640));
    for (var i = 0; i < 23; i++) {
      store.insert(
        sourceText: 'source-$i',
        translatedText: '译文-$i',
        detectedLanguage: 'en',
        targetLanguage: 'zh-CN',
        providerId: 'google',
        completedAt: DateTime(2026, 9, 19, 9, 30, i).millisecondsSinceEpoch,
        sourceLabel: i == 22 ? '截图' : 'Safari',
      );
    }
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2026-09-19'), findsOneWidget);
    expect(find.byType(HistoryGroupCard), findsOneWidget);
    final metadata = find.text('截图 · 09:30');
    expect(metadata, findsOneWidget);
    final row = find.ancestor(
      of: metadata,
      matching: find.byType(HistoryHoverRow),
    );
    expect(tester.getSize(row).height, closeTo(61, 1));
    final mouse = await _startMouse(tester);
    await _hoverRow(tester, mouse, row);
    expect(find.byTooltip('复制译文').hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(of: metadata, matching: find.byType(Opacity)).first,
          )
          .opacity,
      0,
    );
    expect(tester.getSize(row).height, closeTo(61, 1));
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.text('Safari · 09:30'), findsWidgets);
    expect(find.text('译文'), findsNothing);
    expect(find.text('原文'), findsNothing);
    expect(
      tester.getTopLeft(find.text('译文-22')).dy,
      lessThan(tester.getTopLeft(find.text('source-22')).dy),
    );
    await tester.scrollUntilVisible(
      find.text('source-0'),
      400,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 60,
    );
    await tester.pumpAndSettle();
    expect(find.text('source-0'), findsOneWidget);
    expect(find.text('译文-0'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('已显示全部历史'), findsNothing);
    expect(find.text('加载更多'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长文及窄窗口可阅读', (tester) async {
    setTestWindowSize(tester, const Size(320, 640));
    store.insert(
      sourceText: '原文第一段\n\n${'long text ' * 60}',
      translatedText: '完整译文\n保留换行',
      detectedLanguage: 'en',
      targetLanguage: 'zh-CN',
      providerId: 'google',
      completedAt: 1000,
    );
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('未记录来源 · '), findsOneWidget);
    expect(find.text('完整译文\n保留换行'), findsOneWidget);
    expect(store.page(), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('刷新失败保留可见记录，恢复后重试首批替换而不重复追加', (tester) async {
    store.insert(
      sourceText: 'source',
      translatedText: '译文',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: 1,
    );
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    database.execute(
      'ALTER TABLE translation_history RENAME TO unavailable_history',
    );
    await tester.tap(find.byKey(const ValueKey('history-more-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('译文'), findsWidgets);
    expect(find.text('source'), findsOneWidget);
    database.execute(
      'ALTER TABLE unavailable_history RENAME TO translation_history',
    );
    database.execute("UPDATE translation_history SET translated_text = '刷新结果'");
    await tester.ensureVisible(find.text('重试加载'));
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    expect(find.text('刷新结果'), findsOneWidget);
    expect(find.text('source'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('悬停出现复制删除，筛选标签可单独移除，清空全部经「⋯」菜单确认覆盖全部记录', (tester) async {
    for (var index = 0; index <= translationHistoryPageSize; index++) {
      store.insert(
        sourceText: 'source-$index',
        translatedText: '译文-$index',
        detectedLanguage: 'en',
        targetLanguage: 'zh',
        providerId: 'test',
        completedAt: index + 1,
        sourceLabel: 'Safari',
      );
    }
    store.insert(
      sourceText: 'unique',
      translatedText: '目标译文',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: 100,
      sourceLabel: 'Notes',
    );
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('history-filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    expect(find.text('来源：Notes'), findsOneWidget);
    expect(find.text('unique'), findsOneWidget);
    expect(find.text('source-$translationHistoryPageSize'), findsNothing);

    final mouse = await _startMouse(tester);
    await _hoverRow(tester, mouse, find.text('unique'));
    await tester.tap(find.byTooltip('删除翻译记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.page(source: 'Notes').single.sourceText, 'unique');
    expect(store.page(before: store.page().last.cursor), hasLength(2));
    await tester.tap(find.byTooltip('删除翻译记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(store.page(source: 'Notes'), isEmpty);
    expect(
      store.page(before: store.page().last.cursor).single.sourceText,
      'source-0',
    );

    await tester.tap(find.byTooltip('移除来源：Notes筛选'));
    await tester.pumpAndSettle();
    expect(find.text('来源：Notes'), findsNothing);
    expect(find.text('source-$translationHistoryPageSize'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('history-search')),
      '译文-$translationHistoryPageSize',
    );
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(find.text('source-$translationHistoryPageSize'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-more-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空全部'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不受当前筛选范围限制'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.page(source: 'Notes'), isEmpty);
    expect(
      store.page(before: store.page().last.cursor).single.sourceText,
      'source-0',
    );

    await tester.tap(find.byKey(const ValueKey('history-more-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(store.page(), isEmpty);
    expect(find.byType(GlassEmptyState), findsOneWidget);
    expect(find.text('选中文字，就能翻译'), findsOneWidget);
  });

  testWidgets('分页失败后重试原游标，保留已加载记录并追加剩余记录', (tester) async {
    for (var index = 0; index <= translationHistoryPageSize; index++) {
      store.insert(
        sourceText: 'source-$index',
        translatedText: 'result-$index',
        detectedLanguage: 'en',
        targetLanguage: 'zh',
        providerId: 'test',
        completedAt: index + 1,
      );
    }
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    database.execute(
      'ALTER TABLE translation_history RENAME TO unavailable_history',
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -5000));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('重试加载'));
    database.execute(
      'ALTER TABLE unavailable_history RENAME TO translation_history',
    );
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1000));
    await tester.pumpAndSettle();
    expect(find.text('source-0'), findsOneWidget);
    expect(find.text('已显示全部历史'), findsNothing);
    expect(find.text('加载更多'), findsNothing);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 5000));
    await tester.pumpAndSettle();
    expect(find.text('source-$translationHistoryPageSize'), findsOneWidget);
  });

  testWidgets('首次默认期限显示计数，未确认状态在「⋯」菜单标注，选择永久保留后持久生效', (tester) async {
    store.insert(
      sourceText: 'old',
      translatedText: '旧记录',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: 1,
    );
    database.execute("DELETE FROM history_meta WHERE key LIKE 'retention_%'");
    store = TranslationHistoryStore(database, now: () => DateTime(2026, 11, 3));
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('将清理 1 条记录'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.retentionConfirmed, isFalse);
    expect(store.page(), hasLength(1));
    expect(find.text('保留期限尚未确认，现有记录不会自动清理。'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('history-more-button')));
    await tester.pumpAndSettle();
    expect(find.text('保留期限（未确认）'), findsOneWidget);
    expect(find.text('30 天（未确认）'), findsOneWidget);
    await tester.tap(find.text('90 天'));
    await tester.pumpAndSettle();
    expect(find.textContaining('最近 90 天'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.retentionDays, 30);

    await tester.tap(find.byKey(const ValueKey('history-more-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('永久保留'));
    await tester.pumpAndSettle();
    expect(store.retentionDays, 0);
    expect(store.retentionConfirmed, isTrue);
    expect(store.page(), hasLength(1));
    expect(find.text('旧记录'), findsOneWidget);
  });

  testWidgets('搜索防抖生效，支持输入框内清除并区分无匹配与空列表', (tester) async {
    store.insert(
      sourceText: 'hello world',
      translatedText: '你好世界',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: 1000,
      sourceLabel: 'Notes',
    );
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('history-search-clear')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('history-search')),
      '不存在的词',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('hello world'), findsOneWidget);
    expect(find.byKey(const ValueKey('history-search-clear')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的翻译历史'), findsOneWidget);
    expect(find.text('选中文字，就能翻译'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('history-search-clear')));
    await tester.pumpAndSettle();
    expect(find.text('hello world'), findsOneWidget);
  });

  testWidgets('全局翻译快捷键未设置时空状态说明划词并提供打开设置，重新获得焦点后改为键帽说明', (tester) async {
    Map<String, Object>? shortcut;
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.getSettings) {
        return {PreferenceKeys.shortcut: ?shortcut};
      }
      return handleHistoryRequest(store, call);
    });
    await tester.pumpWidget(
      HistoryApp(capabilities: const {}, channel: channel),
    );
    await tester.pumpAndSettle();
    expect(find.text('选中文字，就能翻译'), findsOneWidget);
    expect(find.text('翻译过的内容会留在这里'), findsOneWidget);
    expect(
      tester.getSize(find.bySemanticsLabel('选中文字后点击翻译按钮')),
      const Size(232, 104),
    );
    expect(find.text('打开设置').hitTestable(), findsOneWidget);
    expect(find.byType(NativeGlassKeycaps), findsNothing);

    shortcut = {
      'key': 'KeyT',
      'modifiers': ['control', 'alt'],
      'label': 'T',
    };
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('打开设置'), findsNothing);
    expect(find.text('选中一句话，按下快捷键'), findsOneWidget);
    expect(
      tester.widget<NativeGlassKeycaps>(find.byType(NativeGlassKeycaps)).tokens,
      ['⌃', '⌥', 'T'],
    );
  });

  testWidgets('分段切换保持历史记录标题、延迟加载并保持搜索状态，支持悬停复制、键帽空状态与日期选择器', (tester) async {
    final clipboard = <String>[];
    mockChannel(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.getSettings) {
        return {
          PreferenceKeys.shortcut: {
            'key': 'KeyT',
            'modifiers': ['meta', 'shift'],
            'label': 'T',
          },
          PreferenceKeys.screenshotShortcut: {
            'key': 'KeyX',
            'modifiers': ['meta', 'alt'],
            'label': 'X',
          },
        };
      }
      if (call.method == DartEngineMethodNames.vocabularyList ||
          call.method == DartEngineMethodNames.screenshotHistoryList) {
        return const <Map<String, Object>>[];
      }
      if (call.method == MethodNames.screenshotHistoryRecording) {
        return true;
      }
      try {
        return handleHistoryRequest(store, call);
      } on SqliteException catch (error) {
        throw PlatformException(
          code: 'history_storage',
          message: error.message,
        );
      }
    });
    store.insert(
      sourceText: 'keep-filter',
      translatedText: '保持筛选结果',
      detectedLanguage: 'en',
      targetLanguage: 'zh',
      providerId: 'test',
      completedAt: 2000,
      sourceLabel: 'Safari',
    );
    final itemId = store.page().single.id;
    await tester.pumpWidget(
      HistoryApp(
        capabilities: PlatformCapability.values.toSet(),
        channel: channel,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VocabularyPage), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('history-search')),
      'keep-filter',
    );
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();

    await tester.tap(find.text('生词本').first);
    await tester.pumpAndSettle();
    expect(find.byType(VocabularyPage), findsOneWidget);
    expect(find.text('记录'), findsNothing);
    expect(find.text('还没有生词'), findsOneWidget);

    await tester.tap(find.text('截图').first);
    await tester.pumpAndSettle();
    expect(find.text('还没有截图记录'), findsOneWidget);
    final keycaps = tester.widget<NativeGlassKeycaps>(
      find.byType(NativeGlassKeycaps),
    );
    expect(keycaps.tokens, ['⌥', '⌘', 'X']);

    await tester.tap(find.text('翻译').first);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NativeGlassApp>(find.byType(NativeGlassApp)).title,
      '历史记录',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('history-search')))
          .controller!
          .text,
      'keep-filter',
    );

    final mouse = await _startMouse(tester);
    final rowFinder = find.byKey(ValueKey('history-$itemId'));
    final rowOpacity = find.descendant(
      of: rowFinder,
      matching: find.byType(AnimatedOpacity),
    );
    expect(tester.widget<AnimatedOpacity>(rowOpacity).opacity, 0);
    await _hoverRow(tester, mouse, rowFinder);
    expect(tester.widget<AnimatedOpacity>(rowOpacity).opacity, 1);

    expect(
      tester
          .widget<CopyConfirmIcon>(find.byType(CopyConfirmIcon).first)
          .trigger,
      0,
    );
    await tester.tap(find.byTooltip('复制译文').first);
    await tester.pumpAndSettle();
    expect(clipboard, ['保持筛选结果']);
    expect(
      tester
          .widget<CopyConfirmIcon>(find.byType(CopyConfirmIcon).first)
          .trigger,
      1,
    );

    await tester.tap(find.byKey(const ValueKey('history-filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('起始日期'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('双击历史窗口顶部拖动区触发原生窗口缩放', (tester) async {
    const zoomChannel = MethodChannel('test/history-zoom');
    final methods = <String>[];
    mockChannel(zoomChannel, (call) async {
      methods.add(call.method);
      if (call.method == MethodNames.zoomWindow) return null;
      return handleHistoryRequest(store, call);
    });

    await tester.pumpWidget(
      HistoryApp(
        channel: zoomChannel,
        capabilities: PlatformCapability.values.toSet(),
      ),
    );
    await tester.pumpAndSettle();

    final drag = find.byType(WindowDragArea);
    expect(drag, findsOneWidget);
    final top = tester.getTopLeft(drag) + const Offset(20, 10);
    await tester.tapAt(top);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(top);
    await tester.pumpAndSettle();
    expect(methods, contains(MethodNames.zoomWindow));
  });
}
