import 'package:transnap/src/common/constants/protocol/selection_gesture_types.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/bridge_event_types.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/common/constants/translation/text_mode.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/widgets/feedback/app_tooltip.dart';
import 'package:transnap/src/translation/overlay/translation_overlay.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/translation/selection/selection_translation_app.dart'
    show TranSnapApp;
import 'package:transnap/src/history/translation/translation_history.dart';
import 'package:transnap/src/history/vocabulary/vocabulary.dart';
import 'package:transnap/src/platform/channel_platform_bridge.dart';
import 'package:transnap/src/translation/selection/selection_session.dart';
import 'package:transnap/src/common/preferences/language_direction.dart';
import 'package:transnap/src/translation/engine/translation_types.dart';

import '../../support/mock_channel.dart';
import '../../support/window_harness.dart';

class _Provider extends TranslationProvider {
  _Provider(this.id, this.events);
  @override
  final String id;
  final Stream<TranslationEvent> events;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) => events;
}

class _SegmentProvider extends TranslationProvider {
  @override
  String get id => 'segments';
  bool available = false;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) async* {
    if (request.sourceText.startsWith('A')) {
      yield const TranslationUpdate('第');
      yield const TranslationUpdate('一段');
    } else if (!available) {
      yield const TranslationUpdate('尚未完成');
      yield const TranslationFailure('第二片失败');
      return;
    } else {
      yield const TranslationUpdate('\n第二段');
    }
    yield const TranslationCompleted();
  }
}

void main() {
  testWidgets('识别文字双栏渲染 Markdown，只有码时直接显示列表，两种结果均不写历史', (tester) async {
    const methods = MethodChannel('test/recognition/methods');
    const events = EventChannel('test/recognition/events');
    mockChannel(methods, (_) async => null);
    mockChannel(MethodChannel(events.name), (_) async => null);
    setTestWindowSize(tester, TranslationOverlay.minimumCardSize);
    final database = sqlite3.openInMemory();
    final history = TranslationHistoryStore(database);
    final session = SelectionSession(
      provider: _Provider(
        'ocr',
        Stream.fromIterable([
          const TranslationUpdate('# 你好'),
          const TranslationCompleted(),
        ]),
      ),
      detectLanguage: (_) async => 'en',
      language: const LanguageDirection(primaryCode: 'zh'),
    );
    addTearDown(() {
      session.dispose();
      database.close();
    });
    await tester.pumpWidget(
      TranSnapApp(
        bridge: ChannelPlatformBridge(methods: methods, events: events),
        session: session,
        history: history,
        vocabulary: VocabularyStore(database),
      ),
    );
    Future<void> recognize(String text, String sessionId) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            events.name,
            const StandardMethodCodec().encodeSuccessEnvelope({
              'type': BridgeEventTypes.selectionCaptured,
              'gesture': MethodNames.showRecognizedText,
              'captureId': 'picture',
              'sessionId': sessionId,
              'text': text,
              'x': 0,
              'y': 0,
              'codes': [
                {'symbology': 'qr', 'payload': 'https://example.org'},
              ],
            }),
            (_) {},
          );
      await tester.pumpAndSettle();
    }

    await recognize('# Hello', 'text');
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    expect(find.text('https://example.org'), findsOneWidget);
    expect(history.page(), isEmpty);
    await recognize('', 'codes');
    expect(find.text('二维码'), findsOneWidget);
    expect(find.text('译文'), findsNothing);
    expect(session.snapshot.phase, TranslationPhase.completed);
    expect(session.outputLanguage, isNull);
    expect(session.snapshot.translatedText, isEmpty);
    expect(history.page(), isEmpty);
  });

  testWidgets('长顶栏内点击交换按钮后图标旋转，原文保持可见，历史保存实际方向', (tester) async {
    const source = 'Hello from the editor.';
    const methods = MethodChannel('test/swap-history/methods');
    const events = EventChannel('test/swap-history/events');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mockChannel(methods, (_) async => null);
    mockChannel(MethodChannel(events.name), (_) async => null);
    setTestWindowSize(tester, TranslationOverlay.minimumCardSize);
    final database = sqlite3.openInMemory();
    final history = TranslationHistoryStore(database);
    final results = [
      '你好。',
      'Good afternoon.',
      '下午好。',
      'Hello once more.',
    ].iterator;
    final session =
        SelectionSession(
            provider: _Provider(
              'test-model',
              Stream.multi((controller) {
                results.moveNext();
                controller.add(TranslationUpdate(results.current));
                controller.add(const TranslationCompleted());
                controller.close();
              }),
            ),
            detectLanguage: (_) async => 'en',
            language: const LanguageDirection(primaryCode: 'zh-CN'),
          )
          ..serviceChoices = () => const [
            (
              id: 'test-model',
              name: '带很长很长很长很长很长很长标题的翻译服务',
              isModel: true,
              isDefault: true,
            ),
          ];
    addTearDown(() {
      session.dispose();
      database.close();
    });
    final bridge = ChannelPlatformBridge(methods: methods, events: events);
    await tester.pumpWidget(
      TranSnapApp(
        bridge: bridge,
        session: session,
        history: history,
        vocabulary: VocabularyStore(database),
      ),
    );
    await tester.pump();
    await messenger.handlePlatformMessage(
      events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        'type': BridgeEventTypes.selectionCaptured,
        'sessionId': 'swap-history',
        'gesture': SelectionGestureTypes.hotkey,
        'text': source,
        'sourceAppName': 'Notes',
        'x': 0,
        'y': 0,
      }),
      (_) {},
    );
    await tester.pumpAndSettle();
    final swap = find.byKey(const ValueKey('card-swap-languages'));
    final rotation = find.descendant(
      of: swap,
      matching: find.byType(RotationTransition),
    );
    expect(find.text('自动检测（English）'), findsOneWidget);
    expect(
      tester.getSize(swap),
      const Size.square(GlassMetrics.languageSwapSize),
    );
    expect(swap.hitTestable(), findsOneWidget);
    expect(tester.widget<RotationTransition>(rotation).turns.value, 0);

    await tester.tap(swap);
    await tester.pump();
    expect(find.text(source), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      tester.widget<RotationTransition>(rotation).turns.value,
      allOf(greaterThan(0), lessThan(0.5)),
    );
    await tester.pumpAndSettle();
    expect(find.text(source), findsOneWidget);
    expect(tester.widget<RotationTransition>(rotation).turns.value, 0.5);

    await tester.tap(swap);
    await tester.pumpAndSettle();
    expect(find.text(source), findsOneWidget);
    expect(tester.widget<RotationTransition>(rotation).turns.value, 0);
    expect(find.text('自动检测（English）'), findsOneWidget);
    expect(
      history.page().reversed.map(
        (row) => (
          row.sourceText,
          row.translatedText,
          row.detectedLanguage,
          row.targetLanguage,
          row.providerId,
          row.sourceLabel,
        ),
      ),
      [
        (source, '你好。', 'en', 'zh-CN', 'test-model', 'Notes'),
        (source, 'Good afternoon.', 'zh-CN', 'en', 'test-model', 'Notes'),
        (source, '下午好。', 'en', 'zh-CN', 'test-model', 'Notes'),
      ],
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    await tester.tap(swap);
    await tester.pump();
    expect(tester.widget<RotationTransition>(rotation).turns.value, 0.5);
    await tester.pumpAndSettle();
    expect(session.snapshot.sourceText, source);
    expect(session.snapshot.translatedText, 'Hello once more.');
    expect(tester.takeException(), isNull);
  });

  testWidgets('两段各 4000 字，第二片流式失败不写部分历史，重试成功只存完整译文', (tester) async {
    const methods = MethodChannel('test/segment-history/methods');
    const events = EventChannel('test/segment-history/events');
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mockChannel(methods, (_) async => null);
    mockChannel(MethodChannel(events.name), (_) async => null);
    final database = sqlite3.openInMemory();
    final history = TranslationHistoryStore(database);
    final provider = _SegmentProvider();
    final session = SelectionSession(
      provider: provider,
      detectLanguage: (_) async => 'en',
      language: const LanguageDirection(primaryCode: 'zh-CN'),
    );
    addTearDown(() {
      session.dispose();
      database.close();
    });
    await tester.pumpWidget(
      TranSnapApp(
        bridge: ChannelPlatformBridge(methods: methods, events: events),
        session: session,
        history: history,
        vocabulary: VocabularyStore(database),
      ),
    );
    final source = '${'A' * 4000}\n${'B' * 4000}';
    await messenger.handlePlatformMessage(
      events.name,
      codec.encodeSuccessEnvelope({
        'type': BridgeEventTypes.selectionCaptured,
        'sessionId': 'two-segments',
        'gesture': SelectionGestureTypes.hotkey,
        'text': source,
        'sourceAppName': 'Notes',
        'x': 0,
        'y': 0,
      }),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(session.snapshot.phase, TranslationPhase.failed);
    expect(session.snapshot.translatedText, '第一段');
    expect(history.page(), isEmpty);
    provider.available = true;
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(session.snapshot.phase, TranslationPhase.completed);
    final saved = history.page().single;
    expect(saved.sourceText, source);
    expect(saved.translatedText, '第一段\n第二段');
    expect(saved.sourceLabel, 'Notes');
  });

  testWidgets('选区历史保留来源和激活配置，失败、未完成与关闭不写记录', (tester) async {
    const methods = MethodChannel('test/selection-history/methods');
    const events = EventChannel('test/selection-history/events');
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mockChannel(methods, (_) async => null);
    mockChannel(MethodChannel(events.name), (_) async => null);
    final database = sqlite3.openInMemory();
    final history = TranslationHistoryStore(database);
    final detection = Completer<String?>();
    final session = SelectionSession(
      provider: _Provider(
        'original',
        Stream.fromIterable([
          const TranslationUpdate('Hello'),
          const TranslationCompleted(),
        ]),
      ),
      detectLanguage: (_) => detection.future,
      language: const LanguageDirection(
        primaryCode: 'zh-CN',
        secondaryCode: 'en',
      ),
    );
    addTearDown(() {
      session.dispose();
      database.close();
    });
    final bridge = ChannelPlatformBridge(methods: methods, events: events);
    await tester.pumpWidget(
      TranSnapApp(
        bridge: bridge,
        session: session,
        history: history,
        vocabulary: VocabularyStore(database),
      ),
    );
    await tester.pump();

    Future<void> send(Map<String, Object> payload) async {
      await messenger.handlePlatformMessage(
        events.name,
        codec.encodeSuccessEnvelope(payload),
        (_) {},
      );
      await tester.pump();
    }

    await send({
      'type': BridgeEventTypes.selectionCaptured,
      'sessionId': 'success',
      'gesture': SelectionGestureTypes.hotkey,
      'text': '你好',
      'sourceAppName': 'Safari',
      'x': 0,
      'y': 0,
    });
    expect(session.snapshot.phase, TranslationPhase.translating);
    session.provider = _Provider('changed', const Stream.empty());
    session.language = const LanguageDirection(primaryCode: 'fr');
    detection.complete('zh-Hans');
    await tester.pumpAndSettle();
    expect(
      session.snapshot.phase,
      TranslationPhase.completed,
      reason: session.snapshot.message,
    );
    expect(history.page(), hasLength(1));
    final row = history.page().single;
    expect(row.sourceLabel, 'Safari');
    expect(row.targetLanguage, 'en');
    expect(row.providerId, 'original');
    expect(row.translatedText, 'Hello');
    for (final ending in ['failed', 'incomplete', 'cancelled']) {
      final stream = StreamController<TranslationEvent>();
      session.provider = _Provider(ending, stream.stream);
      await send({
        'type': BridgeEventTypes.selectionCaptured,
        'sessionId': ending,
        'gesture': SelectionGestureTypes.hotkey,
        'text': 'Other',
        'sourceAppName': 'Notes',
        'x': 0,
        'y': 0,
      });
      stream.add(const TranslationUpdate('部分'));
      if (ending == 'failed') stream.add(const TranslationFailure('翻译失败'));
      if (ending == 'cancelled') {
        await send({'type': MethodNames.escapePressed, 'sessionId': ending});
      }
      unawaited(stream.close());
      await tester.pumpAndSettle();
      expect(
        session.snapshot.phase,
        ending == 'cancelled' ? TranslationPhase.idle : TranslationPhase.failed,
      );
      expect(history.page(), hasLength(1));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('输入翻译全程不显示卡片：成功替换后结束会话，未替换时把原因交给失败气泡（#99）', (tester) async {
    const methods = MethodChannel('test/input-translation/methods');
    const events = EventChannel('test/input-translation/events');
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? replaceFailure;
    var editor = '你好';
    Object? failureBubble;
    Object? card;
    mockChannel(methods, (call) async {
      switch (call.method) {
        case MethodNames.replaceSelection:
          if (replaceFailure == null) {
            editor = (call.arguments as Map)['text'] as String;
          }
          return replaceFailure;
        case MethodNames.showInputFailure:
          failureBubble = call.arguments;
        case MethodNames.showOverlay:
        case MethodNames.setOverlaySize:
          card = call.arguments;
      }
      return null;
    });
    mockChannel(MethodChannel(events.name), (_) async => null);
    final database = sqlite3.openInMemory();
    final history = TranslationHistoryStore(database);
    final session = SelectionSession(
      provider: _Provider(
        'input',
        Stream.fromIterable([
          const TranslationUpdate('Hello'),
          const TranslationCompleted(),
        ]),
      ),
      detectLanguage: (_) async => 'zh-Hans',
      language: const LanguageDirection(
        primaryCode: 'zh-CN',
        secondaryCode: 'en',
      ),
    );
    addTearDown(() {
      session.dispose();
      database.close();
    });
    final bridge = ChannelPlatformBridge(methods: methods, events: events);
    await tester.pumpWidget(
      TranSnapApp(
        bridge: bridge,
        session: session,
        history: history,
        vocabulary: VocabularyStore(database),
      ),
    );
    await tester.pump();

    Future<void> sendInput(String sessionId) async {
      await messenger.handlePlatformMessage(
        events.name,
        codec.encodeSuccessEnvelope({
          'type': BridgeEventTypes.selectionCaptured,
          'sessionId': sessionId,
          'gesture': SelectionGestureTypes.inputHotkey,
          'text': '你好',
          'sourceAppName': 'Notes',
          'x': 0,
          'y': 0,
        }),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await sendInput('replaced');
    expect(editor, 'Hello');
    expect(session.snapshot.phase, TranslationPhase.idle);
    expect(history.page(), hasLength(1));
    expect(card, isNull);
    expect(failureBubble, isNull);

    editor = '你好';
    database.execute('PRAGMA query_only = ON');
    await sendInput('read-only-history');
    expect(editor, 'Hello');
    expect(session.snapshot.phase, TranslationPhase.idle);
    expect(history.page(), hasLength(1));
    expect(tester.takeException(), isNull);
    database.execute('PRAGMA query_only = OFF');

    editor = '你好';
    replaceFailure = '来源应用已切换，未替换原文。';
    await sendInput('kept');
    expect(editor, '你好');
    expect(session.snapshot.phase, TranslationPhase.idle);
    expect(history.page(), hasLength(2));
    expect(card, isNull);
    expect(failureBubble, {'sessionId': 'kept', 'message': '来源应用已切换，未替换原文。'});
    expect(tester.takeException(), isNull);
  });
  testWidgets('卡片切换为润色只显示结果不写历史，切回翻译成功后再记录一条', (tester) async {
    const methods = MethodChannel('test/mode-history/methods');
    const events = EventChannel('test/mode-history/events');
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mockChannel(methods, (_) async => null);
    mockChannel(MethodChannel(events.name), (_) async => null);
    final database = sqlite3.openInMemory();
    final history = TranslationHistoryStore(database);
    final session =
        SelectionSession(
            provider: _Provider(
              'translate',
              Stream.fromIterable([
                const TranslationUpdate('你好'),
                const TranslationCompleted(),
              ]),
            ),
            detectLanguage: (_) async => 'en',
            language: const LanguageDirection(primaryCode: 'zh-CN'),
          )
          ..assistProviderFor = (_) => _Provider(
            'polish',
            Stream.fromIterable([
              const TranslationUpdate('Hello.'),
              const TranslationCompleted(),
            ]),
          );
    addTearDown(() {
      session.dispose();
      database.close();
    });
    final bridge = ChannelPlatformBridge(methods: methods, events: events);
    await tester.pumpWidget(
      TranSnapApp(
        bridge: bridge,
        session: session,
        history: history,
        vocabulary: VocabularyStore(database),
      ),
    );
    await tester.pump();
    await messenger.handlePlatformMessage(
      events.name,
      codec.encodeSuccessEnvelope({
        'type': BridgeEventTypes.selectionCaptured,
        'sessionId': 'mode',
        'gesture': SelectionGestureTypes.hotkey,
        'text': 'hello',
        'sourceAppName': 'Notes',
        'x': 0,
        'y': 0,
      }),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(history.page(), hasLength(1));

    Future<void> choose(TextMode mode) async {
      await tester.tap(find.byKey(const ValueKey('card-mode-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(TranslationOverlay.modeLabels[mode]!).last);
      await tester.pumpAndSettle();
    }

    await choose(TextMode.polish);
    expect(session.snapshot.translatedText, 'Hello.');
    expect(
      find.byWidgetPredicate((w) => w is AppTooltip && w.message == '复制润色'),
      findsOneWidget,
    );
    expect(history.page(), hasLength(1));
    await choose(TextMode.translate);
    expect(session.snapshot.translatedText, '你好');
    expect(history.page(), hasLength(2));
    expect(tester.takeException(), isNull);
  });
  testWidgets('单词查到释义时右栏为词典并可加入生词本，长句只翻译不查词典', (tester) async {
    const methods = MethodChannel('test/dictionary/methods');
    const events = EventChannel('test/dictionary/events');
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mockChannel(methods, (_) async => null);
    mockChannel(MethodChannel(events.name), (_) async => null);
    final database = sqlite3.openInMemory();
    final vocabulary = VocabularyStore(database);
    final looked = <String>[];
    final session = SelectionSession(
      provider: _Provider(
        'translate',
        Stream.fromIterable([
          const TranslationUpdate('机缘凑巧'),
          const TranslationCompleted(),
        ]),
      ),
      detectLanguage: (_) async => 'en',
      language: const LanguageDirection(primaryCode: 'zh-CN'),
      lookupDefinition: (text) async {
        looked.add(text);
        return 'serendipity | noun 机缘凑巧';
      },
    );
    addTearDown(() {
      session.dispose();
      database.close();
    });
    final bridge = ChannelPlatformBridge(methods: methods, events: events);
    await tester.pumpWidget(
      TranSnapApp(
        bridge: bridge,
        session: session,
        history: TranslationHistoryStore(database),
        vocabulary: vocabulary,
      ),
    );
    await tester.pump();

    Future<void> translate(String sessionId, String text) async {
      await messenger.handlePlatformMessage(
        events.name,
        codec.encodeSuccessEnvelope({
          'type': BridgeEventTypes.selectionCaptured,
          'sessionId': sessionId,
          'gesture': SelectionGestureTypes.hotkey,
          'text': text,
          'sourceAppName': 'Notes',
          'x': 0,
          'y': 0,
        }),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await translate('word', ' serendipity ');
    expect(looked, ['serendipity']);
    expect(find.bySemanticsLabel('词典'), findsOneWidget);
    expect(find.text('serendipity | noun 机缘凑巧'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('card-vocabulary')));
    await tester.pump();
    expect(
      find.byWidgetPredicate((w) => w is AppTooltip && w.message == '已加入生词本'),
      findsOneWidget,
    );
    expect(
      [for (final e in vocabulary.list()) (e.word, e.translation)],
      [('serendipity', '机缘凑巧')],
    );

    await translate('sentence', 'this is a long sentence');
    expect(looked, ['serendipity']);
    expect(find.bySemanticsLabel('词典'), findsNothing);
    expect(find.byKey(const ValueKey('card-vocabulary')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
