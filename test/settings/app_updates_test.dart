import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transnap/src/common/constants/project_links.dart';
import 'package:transnap/src/common/constants/settings_page.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/settings/settings_app.dart';

import '../support/mock_channel.dart';
import '../support/settings_pages.dart';
import '../support/window_harness.dart';

void main() {
  test('两个平台从固定的 appcast 发布读取各自的清单', () {
    const url =
        'https://github.com/1504101951/TranSnap/releases/download/appcast';
    expect(ProjectLinks.appcast(windows: false), '$url/appcast-macos.xml');
    expect(ProjectLinks.appcast(windows: true), '$url/appcast-windows.xml');
  });

  testWidgets('其他窗口可让设置页直接切换到指定子页', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    mockChannel(channel, (call) async {
      return switch (call.method) {
        DartEngineMethodNames.getSettings => defaultSettingsSnapshot,
        MethodNames.systemStatus => <String, Object?>{},
        _ => null,
      };
    });
    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    expect(find.text('添加服务'), findsNothing);
    await emitChannelCall(
      channel,
      MethodNames.showSettingsPage,
      SettingsPage.services.name,
    );
    await tester.pumpAndSettle();
    expect(find.text('添加服务'), findsOneWidget);
  });

  testWidgets('主菜单从已打开的设置页进入关于，链接打开失败时保留关于页并提示', (tester) async {
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      return switch (call.method) {
        DartEngineMethodNames.getSettings => defaultSettingsSnapshot,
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

  testWidgets('小窗口从菜单进入关于后选中项可见，许可入口和其他链接同列且可用', (tester) async {
    setTestWindowSize(tester, const Size(760, 480));
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    const channel = MethodChannel(ChannelNames.settings);
    mockChannel(
      channel,
      (call) async => switch (call.method) {
        DartEngineMethodNames.getSettings => defaultSettingsSnapshot,
        MethodNames.systemStatus => <String, Object>{},
        _ => null,
      },
    );
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    expect(settingsSidebarRow('权限').hitTestable(), findsOneWidget);
    await emitChannelCall(channel, MethodNames.showAbout);
    await tester.pumpAndSettle();
    expect(settingsSidebarRow('关于').hitTestable(), findsOneWidget);
    const labels = ['GitHub 主页', '问题反馈', '开源许可', '语音与注音开源许可'];
    final entry = find.text(labels.last);
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    expect({
      for (final label in labels) tester.getTopLeft(find.text(label)).dx,
    }, hasLength(1));
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.textContaining('SenseVoiceSmall'), findsOneWidget);
    expect(find.text('无法读取许可文件。'), findsNothing);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SenseVoiceSmall'), findsNothing);
  });

  testWidgets('关于页在通用分组中独立展示版本和更新，检查中禁用并在结束后恢复', (tester) async {
    final pending = Completer<void>();
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      switch (call.method) {
        case DartEngineMethodNames.getSettings:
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
    expect(settingsSidebarRow('系统设置'), findsNothing);
    expect(settingsSidebarRow('通用'), findsOneWidget);
    expect(settingsSidebarRow('MCP'), findsNothing);
    expect(find.textContaining('1.2.3'), findsNothing);
    expect(find.text('当前版本'), findsNothing);
    expect(find.text('检查更新'), findsNothing);
    await openSettingsPage(tester, '关于');
    expect(
      find.ancestor(
        of: find.text('TranSnap'),
        matching: find.byType(NativeGlassGroup),
      ),
      findsNothing,
    );
    expect(
      tester.getCenter(find.text('检查更新')).dy,
      closeTo(tester.getCenter(find.byType(Image).first).dy, 1),
    );
    expect(find.text('版本 1.2.3（42）'), findsOneWidget);
    expect(find.text('全局选区翻译、截图标注、录屏与实时翻译'), findsNothing);
    expect(find.text('软件更新'), findsNothing);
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
