import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/translation/live_region.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/platform/channel_platform_bridge.dart';
import 'package:transnap/src/translation/live/live_region_session.dart';
import 'package:transnap/src/translation/live/screen_translation.dart';
import 'package:transnap/src/translation/providers/apple_translation_provider.dart';
import 'package:transnap/src/translation/selection/selection_session.dart';

import '../../support/mock_channel.dart';

void main() {
  testWidgets('截图 A 取消后、B 开始后返回的 A 译文不覆盖 B，实时区域继续翻译', (tester) async {
    const methods = MethodChannel('test/screen-translation');
    final first = Completer<List<String>>();
    final second = Completer<List<String>>();
    final live = Completer<List<String>>();
    final output = <String, List<String>>{};
    mockChannel(methods, (call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case MethodNames.systemTranslate:
          return switch ((args!['texts'] as List).single) {
            'First image' => first.future,
            'Second image' => second.future,
            'Live text' => live.future,
            _ => throw StateError('未知识别结果'),
          };
        case MethodNames.publishScreenshotTranslation:
        case MethodNames.publishLiveRegion:
          final id = args!['id'] as String? ?? 'live';
          output[id] = [
            for (final block in args['overlays'] as List)
              block['text'] as String,
          ];
      }
      return null;
    });
    final provider = AppleTranslationProvider(channel: methods);
    Future<String?> detect(String text) async => 'en';
    final selection = SelectionSession(
      provider: provider,
      detectLanguage: detect,
    );
    addTearDown(selection.dispose);
    final screen = ScreenTranslation(
      bridge: ChannelPlatformBridge(methods: methods),
      selection: selection,
      createSession: (publish) => LiveRegionSession(
        providerFor: (_) => provider,
        detectLanguage: detect,
        onView: publish,
        clock: SystemLiveRegionClock(),
      ),
    );
    final settings = AppSettings(
      primaryLanguage: 'zh-CN',
      defaultServiceId: ServiceConfig.systemId,
    );
    Future<void> send(String method, Map<String, Object> args) =>
        screen.handle(MethodCall(method, args), settings);
    List<Map<String, Object>> blocks(String text) => [
      {
        'text': text,
        'x': 1.0,
        'y': 2.0,
        'width': 120.0,
        'height': 20.0,
        'segments': <Object>[],
      },
    ];
    await send(MethodNames.liveRegionCommand, {
      'generation': 1,
      'action': LiveRegionAction.start.name,
    });
    await send(MethodNames.liveRegionOcr, {
      'generation': 1,
      'blocks': blocks('Live text'),
    });
    selection.begin(
      sessionId: 'overlay-a',
      captureId: 'A',
      text: 'First image',
    );
    await send(MethodNames.translateScreenshotBlocks, {
      'id': 'A',
      'blocks': blocks('First image'),
    });
    await tester.pump();
    await send(MethodNames.cancelScreenshotTranslation, {'id': 'A'});
    expect(selection.sessionId, isNull);
    selection.begin(
      sessionId: 'overlay-b',
      captureId: 'B',
      text: 'Second image',
    );
    await send(MethodNames.translateScreenshotBlocks, {
      'id': 'B',
      'blocks': blocks('Second image'),
    });
    await send(MethodNames.cancelScreenshotTranslation, {'id': 'A'});
    expect(selection.sessionId, 'overlay-b');
    first.complete(['旧译文']);
    await tester.pump();
    expect(output['A'], isEmpty);
    expect(output['B'], isEmpty);
    second.complete(['新译文']);
    live.complete(['实时译文']);
    await tester.pump();
    expect(output['B'], ['新译文']);
    expect(output['live'], ['实时译文']);
    expect(output['A'], isEmpty);
    await send(MethodNames.cancelScreenshotTranslation, {'id': 'B'});
    expect(screen.live.view.phase, LiveRegionPhase.running);
    expect(screen.live.view.overlays.single['text'], '实时译文');
    await send(MethodNames.liveRegionCommand, {
      'generation': 2,
      'action': LiveRegionAction.end.name,
    });
  });
}
