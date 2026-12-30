import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/common/constants/protocol/bridge_event_types.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/selection_gesture_types.dart';
import 'package:transnap/src/common/constants/translation/text_mode.dart';
import 'package:transnap/src/common/preferences/language_direction.dart';
import 'package:transnap/src/history/translation/translation_history.dart';
import 'package:transnap/src/history/vocabulary/vocabulary.dart';
import 'package:transnap/src/platform/channel_platform_bridge.dart';
import 'package:transnap/src/translation/engine/translation_types.dart';
import 'package:transnap/src/translation/overlay/translation_overlay.dart';
import 'package:transnap/src/translation/selection/selection_session.dart';
import 'package:transnap/src/translation/selection/selection_translation_app.dart'
    show TranSnapApp;

import '../../support/mock_channel.dart';
import '../../support/window_harness.dart';

class _Provider extends TranslationProvider {
  @override
  String get id => 'local';

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) =>
      Stream.fromIterable(const [
        TranslationUpdate('你好'),
        TranslationCompleted(),
      ]);
}

typedef _Card = ({
  SelectionSession session,
  List<MethodCall> calls,
  Future<void> Function(Map<String, Object> event) emit,
});

Future<_Card> _open(
  WidgetTester tester, {
  String gesture = SelectionGestureTypes.hotkey,
  String? selection,
  String? replaceFailure,
  bool hasModel = true,
}) async {
  const methods = MethodChannel('test/card-actions/methods');
  const events = EventChannel('test/card-actions/events');
  final calls = <MethodCall>[];
  mockChannel(methods, (call) async {
    calls.add(call);
    return switch (call.method) {
      MethodNames.readSelectionForTranslation => selection,
      MethodNames.replaceSelection => replaceFailure,
      _ => null,
    };
  });
  mockChannel(MethodChannel(events.name), (_) async => null);
  setTestWindowSize(tester, TranslationOverlay.minimumCardSize);
  final database = sqlite3.openInMemory();
  final session = SelectionSession(
    provider: _Provider(),
    detectLanguage: (_) async => 'en',
    language: const LanguageDirection(primaryCode: 'zh-CN'),
  );
  if (hasModel) session.assistProviderFor = (_) => _Provider();
  addTearDown(() {
    session.dispose();
    database.close();
  });
  await tester.pumpWidget(
    TranSnapApp(
      bridge: ChannelPlatformBridge(methods: methods, events: events),
      session: session,
      history: TranslationHistoryStore(database),
      vocabulary: VocabularyStore(database),
    ),
  );
  await tester.pump();
  Future<void> emit(Map<String, Object> event) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          events.name,
          const StandardMethodCodec().encodeSuccessEnvelope(event),
          (_) {},
        );
    await tester.pumpAndSettle();
  }

  await emit({
    'type': BridgeEventTypes.selectionCaptured,
    'gesture': gesture,
    'sessionId': 'card',
    'text': 'Hello',
    'x': 0,
    'y': 0,
  });
  return (session: session, calls: calls, emit: emit);
}

void main() {
  final pin = find.byKey(const ValueKey('card-pin'));
  final replace = find.byKey(const ValueKey('card-replace'));
  const outside = {
    'type': BridgeEventTypes.outsidePressed,
    'sessionId': 'card',
  };

  testWidgets('点卡片外面会关闭卡片，其他会话的事件不影响当前卡片', (tester) async {
    final card = await _open(tester);
    await card.emit({...outside, 'sessionId': 'other'});
    expect(card.session.sessionId, 'card');
    await card.emit(outside);
    expect(card.session.sessionId, isNull);
  });

  testWidgets('固定后点外面不关闭，取消固定后恢复，Esc 始终关闭', (tester) async {
    final card = await _open(tester);
    await tester.tap(pin);
    await tester.pumpAndSettle();
    await card.emit(outside);
    expect(card.session.sessionId, 'card');
    await tester.tap(pin);
    await tester.pumpAndSettle();
    expect(card.session.isPinned, isFalse);
    await tester.tap(pin);
    await tester.pumpAndSettle();
    await card.emit({'type': MethodNames.escapePressed, 'sessionId': 'card'});
    expect(card.session.sessionId, isNull);
  });

  testWidgets('选区未变时替换原文后关闭卡片', (tester) async {
    final card = await _open(tester, selection: ' Hello\n');
    expect(replace, findsNothing);
    await card.session.switchMode(TextMode.polish);
    await tester.pumpAndSettle();
    await tester.tap(replace);
    await tester.pumpAndSettle();
    final sent = card.calls.lastWhere(
      (call) => call.method == MethodNames.replaceSelection,
    );
    expect(sent.arguments, {
      'sessionId': 'card',
      'text': '你好',
      'focusedOnly': true,
    });
    expect(card.session.sessionId, isNull);
  });

  testWidgets('选区已变化或写回失败时保留卡片并说明原因', (tester) async {
    final changed = await _open(tester, selection: 'Other');
    await changed.session.switchMode(TextMode.polish);
    await tester.pumpAndSettle();
    await tester.tap(replace);
    await tester.pumpAndSettle();
    expect(find.text('选区已变化，未替换原文。'), findsOneWidget);
    expect(changed.session.sessionId, 'card');

    await tester.pumpWidget(const SizedBox.shrink());
    final failed = await _open(
      tester,
      selection: 'Hello',
      replaceFailure: '当前位置无法写入。',
    );
    await failed.session.switchMode(TextMode.polish);
    await tester.pumpAndSettle();
    await tester.tap(replace);
    await tester.pumpAndSettle();
    expect(find.text('当前位置无法写入。'), findsOneWidget);
    expect(failed.session.sessionId, 'card');
  });

  testWidgets('剪贴板、拖放与历史提供的文字没有原选区，不显示替换原文', (tester) async {
    final card = await _open(
      tester,
      gesture: SelectionGestureTypes.providedText,
    );
    expect(card.session.isExpanded, isTrue);
    await card.session.switchMode(TextMode.polish);
    await tester.pumpAndSettle();
    expect(replace, findsNothing);
    expect(pin, findsOneWidget);
  });

  testWidgets('润色缺少模型服务时，有模型服务可直接换用，没有则提供添加入口', (tester) async {
    final card = await _open(tester, hasModel: false);
    await card.session.switchMode(TextMode.polish);
    await tester.pumpAndSettle();
    expect(find.text('添加模型服务'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    card.session.serviceChoices = () => const [
      (id: 'local', name: '谷歌翻译', isModel: false, isDefault: true),
      (id: 'model', name: '我的模型', isModel: true, isDefault: false),
    ];
    await tester.pumpAndSettle();
    expect(find.text('换用我的模型'), findsOneWidget);
    expect(find.text('添加模型服务'), findsNothing);
  });
}
