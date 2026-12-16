import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transnap/src/common/constants/project_links.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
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

  test('两个平台仅从最新 GitHub Release 读取各自的清单', () {
    const url =
        'https://github.com/1504101951/TranSnap/releases/latest/download';
    expect(ProjectLinks.appcast(windows: false), '$url/appcast-macos.xml');
    expect(ProjectLinks.appcast(windows: true), '$url/appcast-windows.xml');
  });

  testWidgets('通用页在登录启动后显示版本号，手动检查完成前按钮禁用，结束后恢复', (tester) async {
    final pending = Completer<void>();
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      switch (call.method) {
        case MethodNames.getSettings:
          return defaultSettingsSnapshot;
        case MethodNames.systemStatus:
          return {SystemStatusKeys.appVersion: '1.2.3'};
        case MethodNames.checkForUpdates:
          await pending.future;
      }
      return null;
    });
    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('自动检查更新').first).dy,
      greaterThan(tester.getBottomLeft(find.text('登录时启动').first).dy),
    );
    expect(find.text('1.2.3'), findsOneWidget);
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
