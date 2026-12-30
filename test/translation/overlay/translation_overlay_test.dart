import 'package:transnap/src/common/widgets/motion/app_motion.dart';
import 'package:transnap/src/common/constants/style/app_colors.dart';
import 'package:transnap/src/common/constants/protocol/selection_gesture_types.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/translation/text_mode.dart';
import 'package:transnap/src/common/constants/translation/pronunciation.dart';
import 'package:transnap/src/translation/language/readings.dart';
import 'package:transnap/src/common/constants/style/appearance_modes.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/common/constants/protocol/bridge_event_types.dart';

import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/translation/selection/selection_translation_app.dart'
    show TranSnapApp;
import 'package:transnap/src/history/translation/translation_history.dart';
import 'package:transnap/src/history/vocabulary/vocabulary.dart';
import 'package:transnap/src/platform/channel_platform_bridge.dart';
import 'package:transnap/src/common/preferences/language_direction.dart';
import 'package:transnap/src/common/widgets/feedback/app_tooltip.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/common/widgets/dictionary/dictionary_definition.dart';
import 'package:transnap/src/translation/overlay/translation_overlay.dart';
import 'package:transnap/src/translation/selection/selection_session.dart';
import 'package:transnap/src/translation/engine/translation_types.dart';

import '../../support/mock_channel.dart';
import '../../support/window_harness.dart';

class _Provider implements TranslationProvider {
  @override
  String get id => 'local-test';
  @override
  bool get usesSlidingContext => false;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) async* {
    yield const TranslationUpdate('你好');
    yield const TranslationCompleted();
  }
}

void main() {
  testWidgets('截图翻译的标题、正文与译文按 Markdown 排版，并保留注音', (tester) async {
    setTestWindowSize(tester, const Size(720, 420));
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
      pronunciation: Pronunciation.all,
      language: const LanguageDirection(primaryCode: 'zh-CN'),
    );
    addTearDown(session.dispose);
    session.begin(
      sessionId: 'reading-card',
      captureId: 'capture',
      text: '# Hello\n\nGood morning',
    );
    Widget card() => MaterialApp(
      home: TranslationOverlay(
        session: session,
        onActivate: session.activate,
        onDismiss: session.dismiss,
        onDrag: () {},
        onMode: session.switchMode,
        onService: session.switchService,
        onLanguages: (_, _) {},
        onSwapLanguages: session.swapLanguages,
        onSpeak: (_) {},
        onAddVocabulary: () {},
      ),
    );
    await tester.pumpWidget(card());
    await session.activate();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Readings.shared);
    await tester.pumpAndSettle();
    for (final text in ['Hello', 'Good morning', '你好']) {
      expect(find.text(text, findRichText: true), findsOneWidget);
    }
    final body = find.text('Good morning', findRichText: true);
    final annotated = tester.getSize(body).height;
    session.pronunciation = Pronunciation.off;
    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    expect(tester.getSize(body).height, lessThan(annotated));
  });

  testWidgets('加载与结果保留至显式关闭，自动新选区不替换，热键可替换', (tester) async {
    const methods = MethodChannel('test/retained-overlay/methods');
    const events = EventChannel('test/retained-overlay/events');
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mockChannel(methods, (_) async => null);
    mockChannel(
      const MethodChannel('test/retained-overlay/events'),
      (_) async => null,
    );
    final detection = Completer<String?>();
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) => detection.future,
      language: LanguageDirection(primaryCode: 'zh-CN'),
    );
    addTearDown(session.dispose);
    final bridge = ChannelPlatformBridge(methods: methods, events: events);
    await tester.pumpWidget(
      TranSnapApp(
        bridge: bridge,
        session: session,
        history: TranslationHistoryStore(sqlite3.openInMemory()),
        vocabulary: VocabularyStore(sqlite3.openInMemory()),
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
      'sessionId': 'first',
      'gesture': SelectionGestureTypes.hotkey,
      'text': 'Hello',
      'x': 0,
      'y': 0,
    });
    expect(session.snapshot.phase, TranslationPhase.translating);
    await send({
      'type': BridgeEventTypes.selectionInvalidated,
      'sessionId': 'first',
    });
    await send({
      'type': BridgeEventTypes.selectionCaptured,
      'sessionId': 'passive',
      'gesture': SelectionGestureTypes.selectAll,
      'text': 'Ignored',
      'x': 0,
      'y': 0,
    });
    expect(session.sessionId, 'first');
    expect(session.snapshot.phase, TranslationPhase.translating);
    detection.complete('en');
    await tester.pumpAndSettle();
    await send({
      'type': BridgeEventTypes.selectionInvalidated,
      'sessionId': 'first',
    });
    expect(session.snapshot.phase, TranslationPhase.completed);
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      expect(
        rich.text.style?.decoration?.contains(TextDecoration.underline) ??
            false,
        isFalse,
      );
    }
    await send({
      'type': BridgeEventTypes.selectionCaptured,
      'sessionId': 'replacement',
      'gesture': SelectionGestureTypes.hotkey,
      'text': 'Next',
      'x': 0,
      'y': 0,
    });
    await tester.pumpAndSettle();
    expect(session.sessionId, 'replacement');
    expect(find.text('Next'), findsOneWidget);
    await send({'type': MethodNames.escapePressed, 'sessionId': 'first'});
    expect(session.isExpanded, isTrue);
    await send({'type': MethodNames.escapePressed, 'sessionId': 'replacement'});
    expect(session.snapshot.phase, TranslationPhase.idle);
    await send({
      'type': BridgeEventTypes.selectionCaptured,
      'sessionId': 'close',
      'gesture': SelectionGestureTypes.hotkey,
      'text': 'Close',
      'x': 0,
      'y': 0,
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overlay-close-button')));
    await tester.pumpAndSettle();
    expect(session.snapshot.phase, TranslationPhase.idle);
    expect(find.text('你好'), findsNothing);

    await send({
      'type': BridgeEventTypes.selectionCaptured,
      'sessionId': 'empty-hotkey',
      'gesture': SelectionGestureTypes.hotkey,
      'text': '',
      'x': 0,
      'y': 0,
    });
    await tester.pumpAndSettle();
    expect(session.snapshot.phase, TranslationPhase.failed);
    expect(find.text('未读取到选中文字，请重新选择后使用翻译快捷键。'), findsOneWidget);
    await send({
      'type': BridgeEventTypes.selectionInvalidated,
      'sessionId': 'empty-hotkey',
    });
    expect(session.snapshot.phase, TranslationPhase.failed);
    await tester.tap(find.byKey(const ValueKey('overlay-close-button')));
    await tester.pumpAndSettle();
    expect(session.snapshot.phase, TranslationPhase.idle);

    await send({
      'type': BridgeEventTypes.selectionCaptured,
      'sessionId': 'secure-hotkey',
      'gesture': SelectionGestureTypes.hotkey,
      'readFailure': SelectionReadFailures.secureField,
      'text': '',
      'x': 0,
      'y': 0,
    });
    await tester.pumpAndSettle();
    expect(session.snapshot.phase, TranslationPhase.failed);
    expect(find.text('密码框中的文字不会被读取。'), findsOneWidget);
  });

  testWidgets('原生材质的触发窗口高 32、按钮圆角 8、卡片圆角 14；其他材质的触发窗口与按钮同尺寸，两者圆角均为 8', (
    tester,
  ) async {
    addTearDown(() => GlassAppearance.current.value = const GlassAppearance());
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (material, window, trigger, card) in [
      (GlassMaterials.native, const Size(72, 32), 8.0, 14.0),
      (GlassMaterials.acrylic, const Size(72, 28), 8.0, 8.0),
      (GlassMaterials.opaque, const Size(72, 28), 8.0, 8.0),
    ]) {
      GlassAppearance.current.value = GlassAppearance(material: material);
      expect(TranslationOverlay.triggerWindowSize, window);
      tester.view.physicalSize = window;
      final session = SelectionSession(
        detectLanguage: (_) async => 'en',
        provider: _Provider(),
      );
      session.begin(sessionId: material, text: 'Hello');
      await tester.pumpWidget(
        MaterialApp(
          home: TranslationOverlay(
            key: ValueKey(material),
            session: session,
            onActivate: session.activate,
            onDismiss: session.dismiss,
            onDrag: () {},
            onMode: session.switchMode,
            onService: session.switchService,
            onLanguages: (_, _) {},
            onSwapLanguages: session.swapLanguages,
            onSpeak: (_) {},
            onAddVocabulary: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      BorderRadiusGeometry outline() =>
          ((tester
                              .widget<DecoratedBox>(
                                find.byKey(const ValueKey('overlay-shell')),
                              )
                              .decoration
                          as ShapeDecoration)
                      .shape
                  as RoundedSuperellipseBorder)
              .borderRadius;
      expect(outline(), BorderRadius.circular(trigger));

      tester.view.physicalSize = const Size(720, 420);
      await tester.tap(find.text('翻译'));
      await tester.pumpAndSettle();
      expect(outline(), BorderRadius.circular(card));
      await tester.pumpWidget(const SizedBox.shrink());
      session.dispose();
    }
  });

  testWidgets(
    'compact trigger drags without translating and expands on click',
    (tester) async {
      setTestWindowSize(tester, TranslationOverlay.triggerWindowSize);
      final session = SelectionSession(
        detectLanguage: (_) async => 'en',
        provider: _Provider(),
      );
      addTearDown(session.dispose);
      session.begin(sessionId: 's1', text: 'Hello');
      var drags = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: TranslationOverlay(
            session: session,
            onActivate: session.activate,
            onDismiss: session.dismiss,
            onDrag: () => drags += 1,
            onMode: session.switchMode,
            onService: session.switchService,
            onLanguages: (_, _) {},
            onSwapLanguages: session.swapLanguages,
            onSpeak: (_) {},
            onAddVocabulary: () {},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('翻译'), findsOneWidget);
      expect(find.byType(IconButton), findsNothing);
      expect(
        tester.getSize(
          find.byWidgetPredicate((widget) => widget is FilledButton),
        ),
        TranslationOverlay.triggerSize,
      );

      await tester.drag(find.text('翻译'), const Offset(30, 0));
      await tester.pumpAndSettle();
      expect(session.snapshot.phase, TranslationPhase.trigger);

      await tester.tapAt(const Offset(36, 0.5));
      tester.view.physicalSize = const Size(720, 420);
      await tester.pumpAndSettle();
      expect(session.snapshot.phase, TranslationPhase.completed);
      expect(find.text('你好'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Hello')).dx,
        lessThan(tester.getTopLeft(find.text('你好')).dx),
      );
      expect(
        tester.getTopLeft(find.text('Hello')).dy,
        tester.getTopLeft(find.text('你好')).dy,
      );
      final sourceLangRect = tester.getRect(
        find.byKey(const ValueKey('card-source-language')),
      );
      expect(find.byKey(const ValueKey('card-copy-source')), findsOneWidget);
      expect(find.byKey(const ValueKey('card-copy')), findsOneWidget);
      expect(find.text('复制原文'), findsNothing);
      expect(find.text('复制译文'), findsNothing);
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.byTooltip('复制原文'), findsOneWidget);
      expect(find.byTooltip('复制译文'), findsOneWidget);
      expect(
        tester
            .widget<Tooltip>(
              find.descendant(
                of: find.byKey(const ValueKey('card-copy-source')),
                matching: find.byType(Tooltip),
              ),
            )
            .preferBelow,
        isFalse,
      );
      expect(
        tester
            .widget<Tooltip>(
              find.descendant(
                of: find.byKey(const ValueKey('card-copy')),
                matching: find.byType(Tooltip),
              ),
            )
            .preferBelow,
        isFalse,
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('card-copy-source'))).dx,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('card-copy'))).dx),
      );
      final dragArea = find.byKey(const ValueKey('result-drag-area'));
      expect(tester.getSize(dragArea).height, 44);
      final dragBox = tester.getRect(dragArea);
      await tester.dragFrom(
        Offset(sourceLangRect.left - 16, dragBox.center.dy),
        const Offset(40, 0),
      );
      await tester.pumpAndSettle();
      expect(drags, 2);
      final grip = find.byKey(const ValueKey('card-drag-handle'));
      final gripRect = tester.getRect(grip);
      expect(gripRect.left, GlassMetrics.space8);
      expect(gripRect.size, const Size.square(GlassMetrics.hitSize));
      expect(
        gripRect.right,
        lessThan(
          tester.getRect(find.byKey(const ValueKey('card-mode-menu'))).left,
        ),
      );
      await tester.drag(grip, const Offset(40, 0));
      await tester.pumpAndSettle();
      expect(drags, 3);
      await tester.tap(grip);
      await tester.pumpAndSettle();
      expect(drags, 3);
      expect(find.text('润色'), findsNothing);
      expect(session.sessionId, 's1');
      expect(session.snapshot.phase, TranslationPhase.completed);
      expect(find.text('你好'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('overlay-close-button')));
      await tester.pumpAndSettle();
      expect(session.snapshot.phase, TranslationPhase.idle);
      expect(find.text('你好'), findsNothing);
    },
  );

  testWidgets('译文栏「朗读译文」图标朗读译文、原文栏「朗读原文」图标朗读原文，空内容禁用（#101、#134、#67）', (
    tester,
  ) async {
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
    );
    addTearDown(session.dispose);
    session.snapshot = const TranslationSnapshot(
      phase: TranslationPhase.translating,
      sourceText: 'Hello',
      translatedText: '',
    );
    final spoken = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationOverlay(
          session: session,
          onActivate: () {},
          onDismiss: () {},
          onDrag: () {},
          onMode: (_) {},
          onService: (_) {},
          onLanguages: (_, _) {},
          onSwapLanguages: session.swapLanguages,
          onSpeak: spoken.add,
          onAddVocabulary: () {},
        ),
      ),
    );
    IconButton buttonIn(ValueKey<String> key) => tester.widget<IconButton>(
      find.descendant(of: find.byKey(key), matching: find.byType(IconButton)),
    );
    expect(buttonIn(const ValueKey('card-speak')).onPressed, isNull);
    expect(buttonIn(const ValueKey('card-speak-source')).onPressed, isNotNull);
    session.snapshot = const TranslationSnapshot(
      phase: TranslationPhase.completed,
      sourceText: 'Hello',
      translatedText: '你好',
    );
    session.notifyListeners();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('card-speak')));
    await tester.tap(find.byKey(const ValueKey('card-speak-source')));
    expect(spoken, [false, true]);
  });

  testWidgets('已验证的语义段落按原文译文成对展示', (tester) async {
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
    );
    addTearDown(session.dispose);
    session.snapshot = const TranslationSnapshot(
      phase: TranslationPhase.completed,
      sourceText: 'First. Second.',
      translatedText: '完整译文',
      pairs: [
        TranslationPair('First.', '第一段。'),
        TranslationPair('Second.', '第二段。'),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationOverlay(
          session: session,
          onActivate: () {},
          onDismiss: () {},
          onDrag: () {},
          onMode: (_) {},
          onService: (_) {},
          onLanguages: (_, _) {},
          onSwapLanguages: session.swapLanguages,
          onSpeak: (_) {},
          onAddVocabulary: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('First.'), findsOneWidget);
    expect(find.text('第二段。'), findsOneWidget);
    expect(find.text('完整译文'), findsNothing);
    for (final pair in [('First.', '第一段。'), ('Second.', '第二段。')]) {
      final source = tester.getTopLeft(find.text(pair.$1));
      final translated = tester.getTopLeft(find.text(pair.$2));
      expect(source.dx, lessThan(translated.dx));
    }
    expect(
      tester.getTopLeft(find.text('First.')).dy,
      tester.getTopLeft(find.text('第一段。')).dy,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (var index = 0; index < 2; index++) {
      await mouse.moveTo(
        tester.getCenter(find.byKey(ValueKey('translated-paragraph-$index'))),
      );
      await tester.pump();
      for (var source = 0; source < 2; source++) {
        final container = tester.widget<Container>(
          find.byKey(ValueKey('source-paragraph-$source')),
        );
        final color = (container.decoration! as BoxDecoration).color;
        expect(
          color,
          source == index ? isNot(Colors.transparent) : Colors.transparent,
        );
      }
    }
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    final source = tester.widget<Container>(
      find.byKey(const ValueKey('source-paragraph-1')),
    );
    expect((source.decoration! as BoxDecoration).color, Colors.transparent);
  });

  Future<void> pumpCard(WidgetTester tester, SelectionSession session) async {
    setTestWindowSize(tester, const Size(720, 420));
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: TranslationOverlay(
          session: session,
          onActivate: session.activate,
          onDismiss: session.dismiss,
          onDrag: () {},
          onMode: session.switchMode,
          onService: session.switchService,
          onLanguages: (_, _) {},
          onSwapLanguages: session.swapLanguages,
          onSpeak: (_) {},
          onAddVocabulary: () {},
        ),
      ),
    );
    await session.activate();
    await tester.pumpAndSettle();
  }

  testWidgets('译文、词典和只显示原文时的阅读面始终不透明', (tester) async {
    GlassAppearance.current.value = const GlassAppearance(opacity: 0.2);
    addTearDown(() => GlassAppearance.current.value = const GlassAppearance());
    final dispatcher = tester.platformDispatcher;
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);

    Color? readingFace(String text) {
      final decoration =
          tester
                  .widget<DecoratedBox>(
                    find.ancestor(
                      of: find.text(text),
                      matching: find.byWidgetPredicate(
                        (widget) => switch (widget) {
                          DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: RoundedSuperellipseBorder(
                                :final borderRadius,
                              ),
                            ),
                          ) =>
                            borderRadius ==
                                BorderRadius.circular(
                                  GlassMetrics.readingFaceRadius,
                                ),
                          _ => false,
                        },
                      ),
                    ),
                  )
                  .decoration
              as ShapeDecoration;
      return decoration.color;
    }

    for (final (source, sourceLanguage, definition, readingText) in [
      ('Hello', 'en', null, '你好'),
      ('pot', 'en', 'pot | BrE pɒt | A. noun ① 锅 guō', 'A. noun'),
      ('今天天气很好', 'zh-CN', null, '今天天气很好'),
    ]) {
      final session = SelectionSession(
        provider: _Provider(),
        detectLanguage: (_) async => sourceLanguage,
        language: const LanguageDirection(primaryCode: 'zh-CN'),
        lookupDefinition: (_) async => definition,
      );
      addTearDown(session.dispose);
      session.begin(sessionId: source, text: source);
      await pumpCard(tester, session);
      expect(readingFace(readingText), AppColors.face(false));

      dispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      await tester.pumpAndSettle();
      expect(readingFace(readingText), AppColors.face(false));
      dispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('单段结果也是左右对照，悬停译文只在多段时以浅灰底高亮对应原文段落（#134、#67）', (tester) async {
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
    );
    addTearDown(session.dispose);
    session.begin(sessionId: 'one', text: 'Hello');
    await pumpCard(tester, session);
    expect(
      tester.getTopLeft(find.text('Hello')).dx,
      lessThan(tester.getTopLeft(find.text('你好')).dx),
    );
    expect(find.text('原文'), findsNothing);
    expect(find.text('译文'), findsNothing);
    expect(find.bySemanticsLabel('原文'), findsOneWidget);
    expect(find.bySemanticsLabel('译文'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Hello')).style!.fontSize, 15);
    expect(tester.widget<Text>(find.text('你好')).textSpan!.style!.fontSize, 20);
    expect(tester.getTopLeft(find.text('Hello')), const Offset(22, 54));
    expect(tester.getTopLeft(find.text('你好')), const Offset(378, 54));
    BoxDecoration sourceDecoration(int index) =>
        tester
                .widget<Container>(
                  find.byKey(ValueKey('source-paragraph-$index')),
                )
                .decoration!
            as BoxDecoration;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('你好')));
    await tester.pumpAndSettle();
    expect(sourceDecoration(0).color, Colors.transparent);

    session.snapshot = const TranslationSnapshot(
      phase: TranslationPhase.completed,
      sourceText: 'A.\nB.',
      translatedText: '甲。\n乙。',
      pairs: [TranslationPair('A.', '甲。'), TranslationPair('\nB.', '\n乙。')],
    );
    session.notifyListeners();
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(find.text('甲。')));
    await tester.pumpAndSettle();
    final onSurface = Theme.of(tester.element(find.text('甲。')))
        .colorScheme
        .onSurface;
    expect(sourceDecoration(0).color, onSurface.withValues(alpha: 0.08));
    expect(sourceDecoration(1).color, Colors.transparent);
  });

  testWidgets('语言文字宽度不同时交换按钮始终居中，两侧下拉各隔 8pt，窄标题区不重叠', (tester) async {
    const service = '带很长很长很长很长很长很长标题的翻译服务';
    final session =
        SelectionSession(
            provider: _Provider(),
            detectLanguage: (_) async => 'en',
            language: const LanguageDirection(primaryCode: 'zh-CN'),
          )
          ..serviceChoices = () => const [
            (id: 'local-test', name: service, isModel: false, isDefault: true),
          ];
    addTearDown(session.dispose);
    session.begin(sessionId: 'header', text: 'Hello');
    await pumpCard(tester, session);

    Rect rect(String key) => tester.getRect(find.byKey(ValueKey(key)));
    void checkHeader(double width) {
      final header = rect('card-title-bar');
      final swap = rect('card-swap-languages');
      final source = rect('card-source-language');
      final target = rect('card-target-language');
      final mode = rect('card-mode-menu');
      final menu = tester.getRect(
        find.widgetWithText(NativeGlassMenuButton<String>, service),
      );
      expect(header.width, width);
      expect(swap.center.dx, header.center.dx);
      expect(swap.left - source.right, 8);
      expect(target.left - swap.right, 8);
      expect(rect('card-drag-handle').right, lessThanOrEqualTo(mode.left));
      expect(mode.right, lessThanOrEqualTo(source.left));
      expect(target.right, lessThanOrEqualTo(menu.left));
      expect(menu.right, lessThanOrEqualTo(rect('overlay-close-button').left));
    }

    expect(find.text('自动检测（English）'), findsOneWidget);
    final originalWidth = rect('card-source-language').width;
    expect(originalWidth, greaterThan(rect('card-target-language').width));
    checkHeader(720);
    await session.swapLanguages();
    await tester.pumpAndSettle();
    expect(rect('card-source-language').width, lessThan(originalWidth));
    checkHeader(720);
    await session.swapLanguages();
    await tester.pumpAndSettle();
    expect(rect('card-source-language').width, originalWidth);
    session.snapshot = session.snapshot.copyWith(
      phase: TranslationPhase.failed,
      message: '服务连接超时',
    );
    session.notifyListeners();
    await tester.pumpAndSettle();
    checkHeader(720);
    final titleBar = tester.widget(
      find.byKey(const ValueKey('card-title-bar')),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Material(
          child: Center(child: SizedBox(width: 480, child: titleBar)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(rect('card-source-language').width, lessThan(originalWidth));
    expect(
      tester.getRect(find.text('翻译失败')).right,
      lessThanOrEqualTo(rect('card-source-language').left),
    );
    checkHeader(480);
  });

  testWidgets('顶栏模式与语言下拉：选目标语言后回传当前源语言覆盖与所选目标语言', (tester) async {
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
    );
    addTearDown(session.dispose);
    session.begin(sessionId: 'lang', text: 'Hello');
    final picks = <(String?, String)>[];
    setTestWindowSize(tester, const Size(720, 420));
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationOverlay(
          session: session,
          onActivate: session.activate,
          onDismiss: session.dismiss,
          onDrag: () {},
          onMode: session.switchMode,
          onService: session.switchService,
          onLanguages: (source, target) => picks.add((source, target)),
          onSwapLanguages: session.swapLanguages,
          onSpeak: (_) {},
          onAddVocabulary: () {},
        ),
      ),
    );
    await session.activate();
    await tester.pumpAndSettle();
    expect(find.text('翻译'), findsOneWidget);
    expect(find.text('自动检测（English）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('card-target-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本語').last);
    await tester.pumpAndSettle();
    expect(picks, [(null, 'ja')]);
  });

  testWidgets(
    '查到词典：左栏 264pt 上原文下译文 26pt 半粗，右侧阅读面为词典；复制朗读在左栏底部，词典操作也在底部（#134、#67）',
    (tester) async {
      final session = SelectionSession(
        provider: _Provider(),
        detectLanguage: (_) async => 'en',
        language: const LanguageDirection(
          primaryCode: 'zh-CN',
          secondaryCode: 'en',
        ),
        lookupDefinition: (_) async => 'pot | BrE pɒt | A. noun ① 锅 guō',
      );
      addTearDown(session.dispose);
      session.begin(sessionId: 'dict', text: 'pot');
      await pumpCard(tester, session);
      final translated = tester.getTopLeft(find.text('你好'));
      final source = tester.getTopLeft(find.text('pot'));
      expect(source.dx, translated.dx);
      expect(source.dy, lessThan(translated.dy));
      final style = tester.widget<Text>(find.text('你好')).textSpan!.style!;
      expect(style.fontSize, 26);
      expect(style.height, 34 / 26);
      expect(style.fontWeight, FontWeight.w600);
      expect(
        find.ancestor(
          of: find.text('你好'),
          matching: find.byType(SelectionArea),
        ),
        findsOneWidget,
      );
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('词典'), findsNothing);
      expect(find.bySemanticsLabel('词典'), findsOneWidget);
      final dictionaryX = tester
          .getTopLeft(find.byType(DictionaryDefinitionView))
          .dx;
      expect(source.dx, 8 + 14);
      expect(dictionaryX, 8 + 264 + 8 + 14);
      expect(find.text('原文'), findsNothing);
      expect(find.text('译文'), findsNothing);
      Rect visible(String tooltip) => tester.getRect(
        find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(NativeGlassButtonFeedback),
        ),
      );
      expect(visible('复制原文').center.dy, lessThan(translated.dy));
      expect(visible('复制译文').bottom, visible('复制词典').bottom);
      expect(
        visible('复制译文').left + (28 - 15) / 2,
        moreOrLessEquals(translated.dx, epsilon: 0.01),
      );
      expect(visible('加入生词本').left + (28 - 15) / 2, dictionaryX);
      expect(visible('加入生词本').right + 4, visible('复制词典').left);
      expect(find.byKey(const ValueKey('card-vocabulary')), findsOneWidget);
      expect(find.byTooltip('加入生词本'), findsOneWidget);
      expect(
        tester.getSize(
          find.descendant(
            of: find
                .ancestor(
                  of: find.byTooltip('复制词典'),
                  matching: find.byType(SizedBox),
                )
                .first,
            matching: find.byType(IconButton),
          ),
        ),
        const Size(28, 28),
      );
      expect(find.text('A. noun'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('锅 guō'), findsOneWidget);
    },
  );

  testWidgets('原文已是目标语言时只显示原文一栏，没有译文栏（#134）', (tester) async {
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'zh-CN',
      language: const LanguageDirection(primaryCode: 'zh-CN'),
    );
    addTearDown(session.dispose);
    session.begin(sessionId: 'same', text: '今天天气很好');
    await pumpCard(tester, session);
    expect(session.sourceIsTarget, isTrue);
    expect(find.byTooltip('复制原文'), findsOneWidget);
    expect(find.byTooltip('复制译文'), findsNothing);
    expect(find.byKey(const ValueKey('card-copy-source')), findsNothing);
    expect(find.byKey(const ValueKey('card-speak-source')), findsNothing);
    expect(find.text('今天天气很好'), findsOneWidget);
    expect(tester.widget<Text>(find.text('今天天气很好')).style!.fontSize, 20);
  });

  testWidgets('卡片服务菜单：翻译模式列出全部服务，润色模式只列模型服务与当前服务（#100）', (tester) async {
    final session =
        SelectionSession(
            provider: _Provider(),
            detectLanguage: (_) async => 'en',
          )
          ..serviceChoices = () => const [
            (id: 'google', name: '谷歌翻译', isModel: false, isDefault: true),
            (id: 'gpt', name: 'GPT', isModel: true, isDefault: false),
            (id: 'apple', name: '系统翻译', isModel: false, isDefault: false),
          ];
    addTearDown(session.dispose);
    session.snapshot = const TranslationSnapshot(
      phase: TranslationPhase.completed,
      sourceText: 'Hello',
      translatedText: '你好',
    );
    final chosen = <String>[];
    setTestWindowSize(tester, const Size(720, 420));
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationOverlay(
          session: session,
          onActivate: () {},
          onDismiss: () {},
          onDrag: () {},
          onMode: (_) {},
          onService: chosen.add,
          onLanguages: (_, _) {},
          onSwapLanguages: session.swapLanguages,
          onSpeak: (_) {},
          onAddVocabulary: () {},
        ),
      ),
    );
    await tester.tap(find.text('谷歌翻译'));
    await tester.pumpAndSettle();
    expect(find.text('系统翻译'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    session.mode = TextMode.polish;
    session.notifyListeners();
    await tester.pump();
    await tester.tap(find.text('谷歌翻译'));
    await tester.pumpAndSettle();
    expect(find.text('系统翻译'), findsNothing);
    await tester.tap(find.text('GPT'));
    await tester.pumpAndSettle();
    expect(chosen, ['gpt']);
  });

  testWidgets('已完成卡片的服务选项更新后移除已删服务并保留当前结果', (tester) async {
    final session =
        SelectionSession(
            provider: _Provider(),
            detectLanguage: (_) async => 'en',
            language: const LanguageDirection(primaryCode: 'zh-CN'),
          )
          ..serviceChoices = () => const [
            (id: 'local-test', name: '服务 A', isModel: false, isDefault: true),
            (id: 'service-b', name: '服务 B', isModel: true, isDefault: false),
          ];
    addTearDown(session.dispose);
    session.begin(sessionId: 'retained-service-a', text: 'Hello');
    await pumpCard(tester, session);
    await tester.tap(find.text('服务 A'));
    await tester.pumpAndSettle();
    expect(find.text('服务 B'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    session.serviceChoices = () => const [
      (id: 'local-test', name: '服务 A', isModel: false, isDefault: true),
    ];
    await tester.pumpAndSettle();
    await tester.tap(find.text('服务 A'));
    await tester.pumpAndSettle();
    expect(find.text('服务 B'), findsNothing);
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    expect(session.sessionId, 'retained-service-a');
    expect(session.snapshot.phase, TranslationPhase.completed);
    expect(tester.takeException(), isNull);
  });

  testWidgets('失败卡片在译文处展示一条行内提示及单一重试入口，已有部分译文时保留在提示上方（#144、#67）', (
    tester,
  ) async {
    setTestWindowSize(tester, const Size(720, 420));
    final session = SelectionSession(
      provider: _FailProvider(),
      detectLanguage: (_) async => 'en',
      language: const LanguageDirection(primaryCode: 'zh-CN'),
    );
    addTearDown(session.dispose);
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationOverlay(
          session: session,
          onActivate: () => retries += 1,
          onDismiss: () {},
          onDrag: () {},
          onMode: (_) {},
          onService: (_) {},
          onLanguages: (_, _) {},
          onSwapLanguages: session.swapLanguages,
          onSpeak: (_) {},
          onAddVocabulary: () {},
        ),
      ),
    );
    session.begin(sessionId: 'fail-banner', text: 'Hello');
    await session.activate();
    await tester.pumpAndSettle();

    expect(session.canRetry, isTrue);
    expect(find.byType(NativeGlassBanner), findsOneWidget);
    expect(find.text('服务连接超时'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(retries, 1);

    session.snapshot = session.snapshot.copyWith(
      translatedText: '部分译文',
      message: '服务连接超时',
    );
    session.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('翻译失败'), findsOneWidget);
    expect(find.text('服务连接超时'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('部分译文')).dy,
      lessThan(tester.getTopLeft(find.text('服务连接超时')).dy),
    );

    session.snapshot = const TranslationSnapshot(
      phase: TranslationPhase.sizeLimited,
      sourceText: 'Hello',
      translatedText: '',
      message: '选区超过 50,000 个字符，未发送翻译请求。',
    );
    session.notifyListeners();
    await tester.pumpAndSettle();
    final warning = AppColors.warning(false);
    expect(tester.widget<Text>(find.text('选区过长')).style!.color, warning);
    expect(
      tester.widget<Text>(find.text('选区超过 50,000 个字符，未发送翻译请求。')).style!.color,
      warning,
    );
    expect(find.text('重试'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('词典短词自然读完后波形复位，旧语音结束不会停止新语音', (tester) async {
    setTestWindowSize(tester, const Size(720, 420));
    const methods = MethodChannel('test/speech/methods');
    const events = EventChannel('test/speech/events');
    final pending = <Completer<void>>[];
    mockChannel(methods, (call) async {
      if (call.method != MethodNames.speak) return;
      final playback = Completer<void>();
      pending.add(playback);
      return playback.future;
    });
    mockChannel(const MethodChannel('test/speech/events'), (_) async => null);
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
      lookupDefinition: (_) async => 'anger | BrE a | A. noun ① 愤怒',
      pronunciation: Pronunciation.off,
    );
    addTearDown(session.dispose);
    session.begin(sessionId: 'short-word', text: 'anger');
    await session.activate();
    final database = sqlite3.openInMemory();
    addTearDown(database.close);
    await tester.pumpWidget(
      TranSnapApp(
        bridge: ChannelPlatformBridge(methods: methods, events: events),
        session: session,
        history: TranslationHistoryStore(database),
        vocabulary: VocabularyStore(database),
      ),
    );
    await tester.pumpAndSettle();
    final source = find.byKey(const ValueKey('card-speak-source'));
    final output = find.byKey(const ValueKey('card-speak'));
    bool speaking(Finder button) => tester
        .widget<SpeechWaveIcon>(
          find.descendant(of: button, matching: find.byType(SpeechWaveIcon)),
        )
        .speaking;
    Future<void> play(Finder button) async {
      await tester.tap(button);
      await tester.pump();
      expect(speaking(button), isTrue);
    }

    await play(source);
    pending.first.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(speaking(source), isFalse, reason: '自然读完短词后不应继续播放声波');
    await play(source);
    await play(output);
    pending[1].complete();
    await tester.pump();
    expect(speaking(output), isTrue);
    pending[2].complete();
    await tester.pumpAndSettle();
    expect(speaking(output), isFalse);
    await play(source);
    await tester.tap(source);
    await tester.pump();
    expect(speaking(source), isFalse);
    pending[3].complete();
    await tester.pumpAndSettle();
    await play(output);
    pending.last.completeError(PlatformException(code: 'unavailable'));
    await tester.pumpAndSettle();
    expect(speaking(output), isFalse);
  });

  testWidgets('朗读按钮只在对应栏显示停止提示，结束后恢复（#101、#144、#67）', (tester) async {
    setTestWindowSize(tester, const Size(720, 420));
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
      language: const LanguageDirection(
        primaryCode: 'zh-CN',
        secondaryCode: 'en',
      ),
      lookupDefinition: (_) async => 'pot | BrE pɒt | A. noun ① 锅 guō',
    );
    addTearDown(session.dispose);
    session.begin(sessionId: 'dict-speak', text: 'pot');
    Widget card({bool? speakingSource}) => MaterialApp(
      home: TranslationOverlay(
        session: session,
        speakingSource: speakingSource,
        onActivate: () {},
        onDismiss: () {},
        onDrag: () {},
        onMode: session.switchMode,
        onService: session.switchService,
        onLanguages: (_, _) {},
        onSwapLanguages: session.swapLanguages,
        onSpeak: (_) {},
        onAddVocabulary: () {},
      ),
    );
    await tester.pumpWidget(card());
    await session.activate();
    await tester.pumpAndSettle();

    await tester.pumpWidget(card(speakingSource: true));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('card-speak-source')),
        matching: find.byTooltip('停止朗读'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('card-speak')),
        matching: find.byTooltip('朗读译文'),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(card());
    await tester.pump();
    expect(find.byTooltip('朗读原文'), findsOneWidget);

    await tester.pumpWidget(card(speakingSource: false));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('card-speak')),
        matching: find.byTooltip('停止朗读'),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('朗读原文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<SelectionSession> pumpPairs(
    WidgetTester tester,
    List<TranslationPair> pairs, {
    TranslationPhase phase = TranslationPhase.completed,
    ValueChanged<Size>? onWindowSize,
  }) async {
    setTestWindowSize(tester, const Size(720, 420));
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
    );
    addTearDown(session.dispose);
    session.snapshot = TranslationSnapshot(
      phase: phase,
      sourceText: pairs.map((pair) => pair.source).join('\n'),
      translatedText: pairs.map((pair) => pair.translation).join('\n'),
      message: phase == TranslationPhase.failed ? '网络中断' : null,
      pairs: pairs,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: TranslationOverlay(
          session: session,
          onWindowSize: onWindowSize,
          onActivate: () {},
          onDismiss: () {},
          onDrag: () {},
          onMode: (_) {},
          onService: (_) {},
          onLanguages: (_, _) {},
          onSwapLanguages: session.swapLanguages,
          onSpeak: (_) {},
          onAddVocabulary: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    return session;
  }

  double top(WidgetTester tester, String side, int index) =>
      tester.getRect(find.byKey(ValueKey('$side-paragraph-$index'))).top;

  ScrollController controller(WidgetTester tester, String side) =>
      Scrollable.of(tester.element(find.byKey(ValueKey('$side-paragraph-0'))))
          .widget
          .controller!;

  final uneven = [
    for (var i = 0; i < 12; i++)
      i.isEven
          ? TranslationPair('source $i\nsecond\nthird', '第 $i 段')
          : TranslationPair('source $i', '第 $i 段\n第二行\n第三行'),
  ];

  testWidgets('按排版高度确定卡片尺寸，40 个字素仍为短译文，流式超过 40 后锁定普通字号与已达到的高度', (tester) async {
    late Size size;
    final session = await pumpPairs(tester, [
      const TranslationPair('hello', '你好'),
    ], onWindowSize: (value) => size = value);
    expect(size, const Size(720, 148));
    TextStyle style(String text) =>
        tester.widget<Text>(find.text(text)).textSpan!.style!;
    expect(style('你好').fontWeight, FontWeight.w500);
    Future<void> update(
      String text, {
      TranslationPhase phase = TranslationPhase.translating,
      String source = 'hello',
    }) async {
      session.snapshot = TranslationSnapshot(
        phase: phase,
        sourceText: source,
        translatedText: text,
      );
      session.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
    }

    final forty = '译' * 39 + '👨‍👩‍👧';
    await update(forty);
    expect(style(forty).fontSize, 20);
    expect(style(forty).height, 30 / 20);
    final before = size.height;
    final textHeight = tester.getSize(find.text(forty)).height;
    expect(before, (44 + 10 + textHeight + 8 + 28 + 8 + 8).ceilToDouble());
    expect(before, inExclusiveRange(148, 420));
    final fortyOne = '$forty文';
    await update(fortyOne);
    expect(style(fortyOne).fontSize, 16);
    expect(style(fortyOne).height, 26 / 16);
    expect(size.height, greaterThanOrEqualTo(before));
    await update('文' * 480);
    expect(size, const Size(720, 420));
    await update('短');
    expect(size.height, 420);
    expect(style('短').fontSize, 16);
    await update('短', phase: TranslationPhase.completed);
    expect(size.height, 148);
    expect(style('短').fontSize, 16);
    await update('短', source: 'word ' * 300);
    expect(size.height, 420);
    expect(style('短').fontSize, 20);
    await update('一\n二', phase: TranslationPhase.completed);
    expect(style('一\n二').fontSize, 16);
  });

  testWidgets('多段对照时每段原文与译文顶部对齐，滚动后仍对齐（#134）', (tester) async {
    await pumpPairs(tester, uneven);
    for (var i = 0; i < uneven.length; i++) {
      expect(
        top(tester, 'source', i),
        moreOrLessEquals(top(tester, 'translated', i), epsilon: 0.01),
      );
    }

    for (final side in ['translated', 'source']) {
      controller(tester, side).jumpTo(side == 'source' ? 60 : 180);
      await tester.pumpAndSettle();
      expect(
        controller(tester, 'source').offset,
        controller(tester, 'translated').offset,
      );
      expect(
        top(tester, 'source', 5),
        moreOrLessEquals(top(tester, 'translated', 5), epsilon: 0.01),
      );
    }
  });

  testWidgets('译文栏末尾有失败提示时可滚到底，原文栏停在自己的末尾（#134）', (tester) async {
    await pumpPairs(tester, uneven, phase: TranslationPhase.failed);
    final result = controller(tester, 'translated');
    final source = controller(tester, 'source');
    expect(
      result.position.maxScrollExtent,
      greaterThan(source.position.maxScrollExtent),
    );
    result.jumpTo(result.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(result.offset, result.position.maxScrollExtent);
    expect(source.offset, source.position.maxScrollExtent);
  });

  testWidgets('只有一组段落时两栏各自滚动（#134）', (tester) async {
    final lines = [for (var i = 0; i < 40; i++) 'line $i'].join('\n');
    await pumpPairs(tester, [TranslationPair(lines, lines)]);
    controller(tester, 'translated').jumpTo(120);
    await tester.pumpAndSettle();
    expect(controller(tester, 'source').offset, 0);
  });

  testWidgets('变形途中卡片仍按 720×420 排版，外壳圆角随窗口高度在 8 与 14 之间（#67）', (tester) async {
    await pumpPairs(tester, uneven);
    final titleBar = find.byKey(const ValueKey('result-drag-area'));
    final settled = tester.getSize(titleBar);

    tester.view.physicalSize = const Size(396, 226);
    await tester.pump();
    expect(tester.getSize(titleBar), settled);
    expect(tester.takeException(), isNull);
    final shell = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('overlay-shell')),
    );
    expect(
      ((shell.decoration as ShapeDecoration).shape as RoundedSuperellipseBorder)
          .borderRadius,
      BorderRadius.circular(11),
    );
  });

  testWidgets('收起时卡片内容 80ms 内淡出、按钮 130ms 后淡入，展开时按钮 60ms 内淡出、卡片 70ms 后淡入（#67）', (
    tester,
  ) async {
    final session = await pumpPairs(tester, uneven);
    tester.view.physicalSize = TranslationOverlay.triggerSize;
    await tester.pump();
    double opacity(Finder content) => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: content,
                matching: find.byType(Opacity, skipOffstage: false),
              )
              .first,
        )
        .opacity;
    final card = find.byKey(
      const ValueKey('result-drag-area'),
      skipOffstage: false,
    );
    final label = find.byKey(const ValueKey('overlay-trigger'));

    session.collapse();
    await tester.pump();
    expect(opacity(card), 1);
    await tester.pump(const Duration(milliseconds: 80));
    expect(opacity(card), 0);
    expect(label, findsNothing);
    await tester.pump(const Duration(milliseconds: 60));
    expect(opacity(label), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(opacity(label), 1);

    session.expand();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(label, findsNothing);
    expect(opacity(card), 0);
    await tester.pump(const Duration(milliseconds: 40));
    expect(opacity(card), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(opacity(card), 1);
  });

  testWidgets('收起再展开后卡片停在原来的滚动位置（#67）', (tester) async {
    final session = await pumpPairs(tester, uneven);
    controller(tester, 'translated').jumpTo(60);
    await tester.pumpAndSettle();

    session.collapse();
    await tester.pumpAndSettle();
    expect(find.text('第 0 段'), findsNothing);
    session.expand();
    await tester.pumpAndSettle();
    expect(controller(tester, 'translated').offset, 60);
  });

  testWidgets('减少动态效果时收起与展开立即到位（#67）', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final session = await pumpPairs(tester, uneven);
    session.collapse();
    await tester.pump();
    expect(find.byKey(const ValueKey('overlay-trigger')), findsOneWidget);
    expect(find.text('第 0 段'), findsNothing);
    session.expand();
    await tester.pump();
    expect(find.byKey(const ValueKey('overlay-trigger')), findsNothing);
    expect(find.text('第 0 段'), findsOneWidget);
  });

  testWidgets('词典释义词条采用 17pt 半粗标题并用纯文本间距替代 WidgetSpan（#144）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DictionaryDefinitionView(
            definition: 'pot | BrE pɒt | A. noun ① 锅 guō',
          ),
        ),
      ),
    );
    await tester.pump();

    final rich = tester.widget<RichText>(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText().startsWith('pot'),
      ),
    );
    final root = rich.text as TextSpan;
    final headword = root.text != null
        ? root
        : root.children!.first as TextSpan;
    expect(headword.text, 'pot');
    expect(headword.style?.fontSize, 17);
    expect(headword.style?.fontWeight, FontWeight.w600);
    expect(headword.style?.height, 24 / 17);
    var hasWidgetSpan = false;
    root.visitChildren((span) {
      if (span is WidgetSpan) hasWidgetSpan = true;
      return true;
    });
    expect(hasWidgetSpan, isFalse);
    expect(root.toPlainText(), 'pot BrE pɒt');
  });

  testWidgets('AppTooltipScope 接管浮层所有按钮提示：悬停 200ms 后携带窗口坐标触发上浮回调，移出或点击时收起', (
    tester,
  ) async {
    setTestWindowSize(tester, const Size(720, 420));
    final session = SelectionSession(
      provider: _Provider(),
      detectLanguage: (_) async => 'en',
    );
    addTearDown(session.dispose);
    session.snapshot = const TranslationSnapshot(
      phase: TranslationPhase.completed,
      sourceText: 'Hello',
      translatedText: '你好',
    );
    final shown = <(String message, Rect anchor)>[];
    var hides = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AppTooltipScope(
          onShow: (message, anchor) => shown.add((message, anchor)),
          onHide: () => hides += 1,
          child: TranslationOverlay(
            session: session,
            onActivate: () {},
            onDismiss: () {},
            onDrag: () {},
            onMode: (_) {},
            onService: (_) {},
            onLanguages: (_, _) {},
            onSwapLanguages: session.swapLanguages,
            onSpeak: (_) {},
            onAddVocabulary: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    final closeCenter = tester.getCenter(
      find.byKey(const ValueKey('overlay-close-button')),
    );
    await mouse.moveTo(closeCenter);
    await tester.pump(const Duration(milliseconds: 150));
    expect(shown, isEmpty);
    await tester.pump(const Duration(milliseconds: 60));
    expect(shown, hasLength(1));
    expect(shown.single.$1, '关闭');
    expect(shown.single.$2.top, lessThan(44));

    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('card-copy'))),
    );
    await tester.pump(const Duration(milliseconds: 220));
    expect(hides, 1);
    expect(shown, hasLength(2));
    expect(shown.last.$1, '复制译文');

    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(hides, 2);
  });

  testWidgets('双击卡片左上角抓手收起为触发小按钮，点击重新展开且不重发翻译请求', (tester) async {
    var calls = 0;
    final session = SelectionSession(
      provider: _CountingProvider(() => calls += 1),
      detectLanguage: (_) async => 'en',
    );
    addTearDown(session.dispose);
    session.begin(sessionId: 's-collapse', text: 'Hello');
    await session.activate();
    expect(calls, 1);

    await tester.pumpWidget(
      NativeGlassApp(
        home: TranslationOverlay(
          session: session,
          onActivate: () {},
          onDismiss: session.dismiss,
          onDrag: () {},
          onMode: (_) {},
          onService: (_) {},
          onLanguages: (_, _) {},
          onSwapLanguages: session.swapLanguages,
          onSpeak: (_) {},
          onAddVocabulary: () {},
          onCollapse: session.collapse,
          onExpand: session.expand,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);

    final grip = find.byKey(const ValueKey('card-drag-handle'));
    await tester.tap(grip);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(grip);
    await tester.pumpAndSettle();

    expect(session.isCollapsed, isTrue);
    expect(session.isExpanded, isTrue);
    expect(find.text('你好'), findsNothing);
    expect(find.text('翻译'), findsOneWidget);

    await tester.tap(find.text('翻译'));
    await tester.pumpAndSettle();
    expect(session.isCollapsed, isFalse);
    expect(find.text('你好'), findsOneWidget);
    expect(calls, 1);
  });
}

class _FailProvider implements TranslationProvider {
  @override
  String get id => 'local-fail';
  @override
  bool get usesSlidingContext => false;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) async* {
    yield const TranslationFailure('服务连接超时');
  }
}

class _CountingProvider implements TranslationProvider {
  _CountingProvider(this.onCall);

  final VoidCallback onCall;

  @override
  String get id => 'local-count';
  @override
  bool get usesSlidingContext => false;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) async* {
    onCall();
    yield const TranslationUpdate('你好');
    yield const TranslationCompleted(pairs: [TranslationPair('Hello', '你好')]);
  }
}
