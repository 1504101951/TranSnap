import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/history/recordings/meeting.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/tutorial/tutorial_host.dart';

import '../support/mock_channel.dart';
import '../support/settings_pages.dart';
import '../support/window_harness.dart';

void main() {
  testWidgets('默认窗口下侧边栏与各设置页在内容最多时都不出现滚动条', (tester) async {
    const service = ServiceConfig(
      id: 'model',
      kind: 'openai',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-test',
    );
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      return switch (call.method) {
        DartEngineMethodNames.getSettings => {
          ...defaultSettingsSnapshot,
          PreferenceKeys.primaryLanguage: 'zh-CN',
          PreferenceKeys.secondaryLanguage: 'en',
          PreferenceKeys.services: [service.toMap()],
          PreferenceKeys.speechEngine: SpeechEngine.openAI.name,
          PreferenceKeys.screenshotSaveDirectory:
              '/Users/somebody/Pictures/${'截图存档/' * 12}',
          PreferenceKeys.excludedApps: {
            for (var i = 0; i < 20; i++) 'app-$i': '应用 $i',
          },
        },
        MethodNames.systemStatus => {
          'accessibility': false,
          'screenAccess': false,
          'loginNeedsApproval': true,
          SystemStatusKeys.appVersion: '1.0.9+29',
        },
        DartEngineMethodNames.checkSystemTranslation =>
          languagePackInstalledStatus,
        DartEngineMethodNames.speechState => {
          'count': 2,
          'bytes': 1000000,
          'recent': [
            for (var i = 0; i < 2; i++)
              MeetingInfo(
                id: '$i',
                title: '录音 $i',
                started: 0,
                duration: 60000,
                source: MeetingSource.values.first,
                people: '我、对方',
                status: MeetingStatus.values.last,
                progress: 100,
              ).toMap(),
          ],
        },
        DartEngineMethodNames.saveSettings => {
          ...Map<String, Object?>.from(call.arguments as Map),
          'revision': 1,
        },
        _ => null,
      };
    });
    setTestWindowSize(tester, const Size(760, 640));
    final capabilities = PlatformCapability.values.toSet();
    await tester.pumpWidget(
      SettingsApp(
        capabilities: capabilities,
        aboutLinks: TutorialHost.aboutLinks(capabilities),
      ),
    );
    await tester.pumpAndSettle();
    final overflow = <String, double>{};
    void measure(String name, Finder scrollable) => overflow[name] = tester
        .state<ScrollableState>(scrollable)
        .position
        .maxScrollExtent;

    measure(
      '侧边栏',
      find
          .descendant(
            of: find.byKey(const ValueKey('settings-sidebar')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    for (final page in [
      '语言与服务',
      '服务列表',
      '贴纸',
      '保存与录制',
      '操作与工具栏',
      '识别与字幕',
      '录音',
      '权限',
      '快捷键',
      '个性化',
      'MCP',
      '关于',
    ]) {
      await openSettingsPage(tester, page);
      measure(page, settingsContentScrollable());
    }
    await openSettingsPage(tester, '个性化');
    for (final key in ['accent-color-custom', 'accent-foreground-custom']) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      measure(key, settingsContentScrollable());
      expect(find.byKey(const Key('color-hex')).hitTestable(), findsOneWidget);
      expect(find.text('应用').hitTestable(), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    }
    await openSettingsPage(tester, '操作与工具栏');
    await tester.tap(find.text('添加组'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('toolbar-column-2')), findsOneWidget);
    measure('工具栏共三组', settingsContentScrollable());
    final grid = tester.getRect(find.byKey(const ValueKey('toolbar-grid')));
    for (final id in [
      ScreenshotActions.crop,
      ScreenshotActions.rect,
      ScreenshotActions.beautify,
    ]) {
      await tester.tap(find.byKey(ValueKey('toolbar-favorite-cell-$id')));
      await tester.pumpAndSettle();
      measure('三组中展开$id', settingsContentScrollable());
      final panel = tester.getRect(
        find.byKey(ValueKey('toolbar-children-$id')),
      );
      expect(panel.right, lessThanOrEqualTo(grid.left));
      expect(
        find.byKey(ValueKey('toolbar-children-end-$id')).hitTestable(),
        findsOneWidget,
      );
      if (id == ScreenshotActions.rect) {
        expect(find.text('圆形纯色填充').hitTestable(), findsOneWidget);
      }
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('美化的子级'), findsNothing);
    await openSettingsPage(tester, '关于');
    await tester.tap(find.text('开发者模式'));
    await tester.pumpAndSettle();
    expect(find.text('登录时启动'), findsOneWidget);
    measure('开发者模式', settingsContentScrollable());

    expect({
      for (final MapEntry(:key, :value) in overflow.entries)
        if (value > 0) key: value,
    }, isEmpty);
  });
}
