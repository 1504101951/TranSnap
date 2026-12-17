import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transnap/src/common/constants/project_links.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/platform/app_updates.dart';
import 'package:transnap/src/settings/settings_app.dart';

import '../support/mock_channel.dart';
import '../support/settings_pages.dart';

void main() {
  test('缺省启动每日检查，手动关闭保存后重启为零间隔，重新开启恢复 86400 秒', () {
    final settings = AppSettings.fromMap(defaultSettingsSnapshot);
    expect(AppUpdates.interval(settings.automaticUpdates).inSeconds, 86400);
    settings.automaticUpdates = false;
    final restored = AppSettings.fromMap(settings.toMap());
    expect(AppUpdates.interval(restored.automaticUpdates), Duration.zero);
    restored.automaticUpdates = true;
    expect(
      AppUpdates.interval(
        AppSettings.fromMap(restored.toMap()).automaticUpdates,
      ).inSeconds,
      86400,
    );
  });

  test('两个平台从固定的 appcast 发布读取各自的清单', () {
    const url =
        'https://github.com/1504101951/TranSnap/releases/download/appcast';
    expect(ProjectLinks.appcast(windows: false), '$url/appcast-macos.xml');
    expect(ProjectLinks.appcast(windows: true), '$url/appcast-windows.xml');
  });

  testWidgets('主菜单从已打开的设置页进入关于，链接打开失败时保留关于页并提示', (tester) async {
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      return switch (call.method) {
        MethodNames.getSettings => defaultSettingsSnapshot,
        MethodNames.systemStatus => {SystemStatusKeys.appVersion: '1.0.8+28'},
        MethodNames.openLink => false,
        _ => null,
      };
    });
    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '个性化');
    const codec = StandardMethodCodec();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      ChannelNames.settings,
      codec.encodeMethodCall(const MethodCall(MethodNames.showAbout)),
      null,
    );
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsNWidgets(2));
    expect(find.text('GitHub 主页'), findsOneWidget);
    expect(find.text('问题反馈'), findsOneWidget);
    expect(find.text('Apache License 2.0'), findsOneWidget);
    await tester.tap(find.text('开源许可'));
    await tester.pumpAndSettle();
    expect(find.text('无法打开链接'), findsOneWidget);
    expect(find.text('版本 1.0.8（28）'), findsOneWidget);
  });

  testWidgets('无 MCP 时系统设置仅有关于，版本和更新从通用移入关于，检查中禁用并在结束后恢复', (tester) async {
    final pending = Completer<void>();
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      switch (call.method) {
        case MethodNames.getSettings:
          return defaultSettingsSnapshot;
        case MethodNames.systemStatus:
          return {SystemStatusKeys.appVersion: '1.2.3+42'};
        case MethodNames.checkForUpdates:
          await pending.future;
      }
      return null;
    });
    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    expect(settingsSidebarRow('系统设置'), findsOneWidget);
    expect(settingsSidebarRow('MCP'), findsNothing);
    expect(find.text('登录时启动'), findsOneWidget);
    expect(find.textContaining('1.2.3'), findsNothing);
    expect(find.text('当前版本'), findsNothing);
    expect(find.text('自动检查更新'), findsNothing);
    expect(find.text('检查更新'), findsNothing);
    await openSettingsPage(tester, '关于');
    expect(find.byType(NativeGlassGroup), findsNWidgets(3));
    expect(find.text('版本 1.2.3（42）'), findsOneWidget);
    expect(find.text('全局选区翻译、截图标注、录屏与实时翻译'), findsOneWidget);
    expect(find.text('自动检查更新'), findsOneWidget);
    expect(find.text('软件更新'), findsOneWidget);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(TextButton, '正在检查…');
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    pending.complete();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '检查更新'))
          .onPressed,
      isNotNull,
    );
  });
}
