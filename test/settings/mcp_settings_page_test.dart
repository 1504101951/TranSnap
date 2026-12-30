import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/mcp_constants.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/widgets/motion/app_motion.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/settings/mcp/mcp_platforms.dart';
import 'package:transnap/src/settings/mcp/mcp_settings_page.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/common/constants/settings_page.dart';

import '../support/settings_pages.dart';
import '../support/mock_channel.dart';

class _FakeMcpService extends McpPlatformService {
  _FakeMcpService(String helperPath) : super(helperPath: helperPath, home: '/');

  final states = <String, McpInstallState>{
    'grok': McpInstallState.missing,
    'codex': McpInstallState.pathChanged,
  };

  final failures = <String, String>{};
  final detectionFailures = <String, String>{};

  final pendingInstalls = <String, Completer<void>>{};

  @override
  Future<McpInstallState> detect(McpPlatform platform) async {
    final error = detectionFailures[platform.id];
    if (error != null) throw McpPlatformException(error);
    return states[platform.id] ?? McpInstallState.notInstalled;
  }

  @override
  Future<void> install(McpPlatform platform) async {
    final pending = pendingInstalls[platform.id];
    if (pending != null) await pending.future;
    final failure = failures[platform.id];
    if (failure != null) throw McpPlatformException(failure);
    states[platform.id] = McpInstallState.installed;
  }

  @override
  Future<void> remove(McpPlatform platform) async {
    states[platform.id] = McpInstallState.notInstalled;
  }
}

void main() {
  const helperPath = '/Applications/TranSnap.app/Contents/MacOS/transnap-mcp';
  const channel = MethodChannel(ChannelNames.settings);

  Future<void> open(
    WidgetTester tester, {
    String section = 'MCP',
    List<Map<String, Object?>>? saved,
    Object? storedMode,
    Object? storedFrameRate,
    List<String>? clipboard,
    _FakeMcpService? service,
    Future<String?> Function()? loadHelper,
    Size windowSize = const Size(800, 2400),
  }) async {
    var revision = 0;
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      switch (call.method) {
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return {
            ...defaultSettingsSnapshot,
            'revision': revision,
            PreferenceKeys.mcpControlMode: ?storedMode,
            PreferenceKeys.mcpPreviewFrameRate: ?storedFrameRate,
          };
        case MethodNames.mcpHelperPath:
          return loadHelper == null ? helperPath : await loadHelper();
        case DartEngineMethodNames.saveSettings:
          final draft = Map<String, Object?>.from(call.arguments as Map);
          saved?.add(draft);
          return {...draft, 'revision': ++revision};
      }
      return null;
    });
    mockChannel(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard?.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    tester.view.physicalSize = windowSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      SettingsApp(
        capabilities: PlatformCapability.values.toSet(),
        createMcpService: (path) => service ?? _FakeMcpService(path),
      ),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, section);
  }

  final controlMode = find.byKey(const ValueKey('mcp-control-mode'));

  McpControlMode selectedControlMode(WidgetTester tester) =>
      tester.widget<NativeGlassSegments<McpControlMode>>(controlMode).value;

  Finder controlOption(String label) =>
      find.descendant(of: controlMode, matching: find.text(label));

  bool enabled(WidgetTester tester, String key) =>
      tester.widget<TextButton>(find.byKey(ValueKey(key))).onPressed != null;

  Finder rowText(String id, String text) => find.descendant(
    of: find.byKey(ValueKey('mcp-platform-$id')),
    matching: find.text(text),
  );

  testWidgets('通用分组最后展示，包含服务列表、MCP 和关于，保存与录制子页独立', (tester) async {
    await open(tester, section: '保存与录制');
    final general = tester
        .widget<NativeGlassSidebar<SettingsPage>>(
          find.byKey(const ValueKey('settings-sidebar')),
        )
        .sections
        .last;
    expect(general.title, '通用');
    expect(general.value, isNull);
    expect(general.children.keys, [
      SettingsPage.general,
      SettingsPage.shortcuts,
      SettingsPage.personalization,
      SettingsPage.services,
      SettingsPage.mcp,
      SettingsPage.about,
    ]);
    expect(find.text('允许操控电脑'), findsNothing);

    await openSettingsPage(tester, 'MCP');
    expect(controlMode, findsOneWidget);
    expect(find.text('允许 agent 截图'), findsNothing);
    expect(find.text('接入平台'), findsOneWidget);
    expect(find.text('截图目录'), findsNothing);
  });

  testWidgets('「允许操控电脑」默认关闭，选择确认后允许直接保存，重复点击不保存', (tester) async {
    final saved = <Map<String, Object?>>[];
    await open(tester, saved: saved);
    expect(selectedControlMode(tester), McpControlMode.off);

    await tester.tap(controlOption('确认后允许'));
    await tester.pumpAndSettle();
    expect(saved.single[PreferenceKeys.mcpControlMode], 'ask');
    expect(selectedControlMode(tester), McpControlMode.ask);
    expect(find.byType(NativeGlassDialog), findsNothing);

    await tester.tap(controlOption('确认后允许'));
    await tester.pumpAndSettle();
    expect(saved, hasLength(1));
  });

  for (final (stored, expected) in [(null, 10), (20, 10), (15, 15)]) {
    testWidgets('预览帧率从 $stored 读为 $expected，选择 30 后保存', (tester) async {
      final saved = <Map<String, Object?>>[];
      await open(tester, saved: saved, storedFrameRate: stored);
      final segments = find.byType(NativeGlassSegments<int>);
      expect(tester.widget<NativeGlassSegments<int>>(segments).value, expected);
      await tester.tap(
        find.descendant(of: segments, matching: find.text('30')),
      );
      await tester.pumpAndSettle();
      expect(saved.single[PreferenceKeys.mcpPreviewFrameRate], 30);
    });
  }

  testWidgets('无法识别已存的操控模式时显示关闭', (tester) async {
    await open(tester, storedMode: true);
    expect(selectedControlMode(tester), McpControlMode.off);
  });

  testWidgets('完全允许取消时保留已存模式，确认后保存，再关闭时直接保存', (tester) async {
    final saved = <Map<String, Object?>>[];
    await open(tester, saved: saved, storedMode: 'ask');
    expect(selectedControlMode(tester), McpControlMode.ask);

    await tester.tap(controlOption('完全允许'));
    await tester.pumpAndSettle();
    expect(find.text('开启完全允许模式？'), findsOneWidget);
    expect(saved, isEmpty);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(selectedControlMode(tester), McpControlMode.ask);

    await tester.tap(controlOption('完全允许'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启完全允许'));
    await tester.pumpAndSettle();
    expect(saved.single[PreferenceKeys.mcpControlMode], 'full');
    expect(selectedControlMode(tester), McpControlMode.full);

    await tester.tap(controlOption('完全允许'));
    await tester.pumpAndSettle();
    expect(find.byType(NativeGlassDialog), findsNothing);
    expect(saved, hasLength(1));

    await tester.tap(controlOption('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(NativeGlassDialog), findsNothing);
    expect(saved, hasLength(2));
    expect(saved.last[PreferenceKeys.mcpControlMode], 'off');
    expect(selectedControlMode(tester), McpControlMode.off);
  });

  testWidgets('标题右侧可复制客户端配置，反馈等宽且保持 1000ms', (tester) async {
    final clipboard = <String>[];
    await open(tester, clipboard: clipboard);

    expect(find.text('helper 路径'), findsNothing);
    expect(find.byKey(const ValueKey('mcp-helper-path')), findsNothing);
    final copy = find.byKey(const ValueKey('mcp-copy-config'));
    final title = find.descendant(
      of: find.ancestor(of: copy, matching: find.byType(Row)).first,
      matching: find.text('MCP'),
    );
    expect(
      tester.getRect(copy).left,
      greaterThanOrEqualTo(tester.getRect(title).right),
    );
    expect(tester.getCenter(copy).dy, closeTo(tester.getCenter(title).dy, 1));
    final width = tester.getSize(copy).width;
    await tester.tap(copy);
    await tester.pump();

    final config = jsonDecode(clipboard.single) as Map<String, Object?>;
    expect(config, {
      'mcpServers': {
        'transnap': {'command': helperPath, 'args': <Object?>[]},
      },
    });
    expect(find.text('已复制'), findsOneWidget);
    expect(tester.getSize(copy).width, width);

    await tester.pump(const Duration(milliseconds: 999));
    expect(find.text('已复制'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('已复制'), findsNothing);
  });

  testWidgets('切回 MCP 重新读取路径，等待期间禁用复制并清除上次反馈', (tester) async {
    final pending = Completer<String?>();
    var reads = 0;
    await open(
      tester,
      loadHelper: () async => ++reads == 1 ? helperPath : pending.future,
    );
    final copy = find.byKey(const ValueKey('mcp-copy-config'));
    await tester.tap(copy);
    await tester.pump();
    expect(find.text('已复制'), findsOneWidget);
    await openSettingsPage(tester, '保存与录制');
    await tester.tap(settingsSidebarRow('MCP'));
    await tester.pump();
    expect(enabled(tester, 'mcp-copy-config'), isFalse);
    expect(find.text('已复制'), findsNothing);
    pending.complete(helperPath);
    await tester.pumpAndSettle();
    expect(enabled(tester, 'mcp-copy-config'), isTrue);
  });

  testWidgets('平台列表按注册表渲染，状态决定按钮文字与可用性，行最小高 60', (tester) async {
    await open(tester);

    for (final platform in mcpPlatforms) {
      expect(
        find.byKey(ValueKey('mcp-platform-${platform.id}')),
        findsOneWidget,
      );
    }
    expect(
      tester
          .getSize(find.byKey(const ValueKey('mcp-platform-claude-code')))
          .height,
      greaterThanOrEqualTo(60),
    );
    expect(rowText('grok', '未检测到 grok CLI'), findsOneWidget);
    expect(enabled(tester, 'mcp-install-grok'), isFalse);
    expect(enabled(tester, 'mcp-remove-grok'), isFalse);
    expect(rowText('claude-code', '未安装'), findsOneWidget);
    expect(enabled(tester, 'mcp-install-claude-code'), isTrue);
    expect(enabled(tester, 'mcp-remove-claude-code'), isFalse);
    expect(rowText('codex', '路径已变化'), findsOneWidget);
    expect(rowText('codex', '重新安装'), findsOneWidget);
    expect(enabled(tester, 'mcp-remove-codex'), isTrue);
  });

  testWidgets('检测失败可单独重试，其他平台仍有各自状态', (tester) async {
    final service = _FakeMcpService(helperPath)
      ..detectionFailures['claude-code'] = 'JSON 格式错误';
    await open(tester, service: service);
    expect(rowText('claude-code', '检测失败'), findsOneWidget);
    expect(rowText('codex', '路径已变化'), findsOneWidget);
    expect(enabled(tester, 'mcp-remove-claude-code'), isFalse);
    service.detectionFailures.clear();
    await tester.tap(find.text('重新检测'));
    await tester.pumpAndSettle();
    expect(rowText('claude-code', '未安装'), findsOneWidget);
    expect(find.text('JSON 格式错误'), findsNothing);
  });

  testWidgets('安装后重新检测；配置文件式平台提示重启；失败原文显示在行下方', (tester) async {
    late _FakeMcpService service;
    await open(
      tester,
      service: service = _FakeMcpService(helperPath)
        ..failures['claude-code'] = 'claude: permission denied',
    );

    await tester.tap(find.byKey(const ValueKey('mcp-install-claude-desktop')));
    await tester.pumpAndSettle();
    expect(rowText('claude-desktop', '已安装'), findsOneWidget);
    expect(rowText('claude-desktop', '重启 Claude 后生效'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mcp-install-claude-code')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('mcp-error-claude-code')))
          .data,
      'claude: permission denied',
    );
    expect(rowText('claude-code', '未安装'), findsOneWidget);

    service.failures.clear();
    await tester.tap(find.byKey(const ValueKey('mcp-install-claude-code')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mcp-error-claude-code')), findsNothing);
    expect(rowText('claude-code', '已安装'), findsOneWidget);
  });

  testWidgets('删除前二次确认：取消不删除，确认后删除并重新检测', (tester) async {
    await open(tester);

    await tester.tap(find.byKey(const ValueKey('mcp-remove-codex')));
    await tester.pumpAndSettle();
    expect(find.text('从 Codex（CLI 与桌面 App 共用） 删除 TranSnap？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(rowText('codex', '路径已变化'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mcp-remove-codex')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(rowText('codex', '未安装'), findsOneWidget);
    expect(enabled(tester, 'mcp-remove-codex'), isFalse);
  });

  testWidgets('MCP 安装进行中仅激活对应平台按钮的进度环并锁定重复操作（#144）', (tester) async {
    final pendingInstall = Completer<void>();
    final service = _FakeMcpService(helperPath)
      ..pendingInstalls['codex'] = pendingInstall;
    await open(tester, service: service);

    BusyRing ringFor(String key) => tester.widget<BusyRing>(
      find
          .ancestor(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(BusyRing),
          )
          .first,
    );

    await tester.tap(find.byKey(const ValueKey('mcp-install-codex')));
    await tester.pump();
    expect(ringFor('mcp-install-codex').active, isTrue);
    expect(ringFor('mcp-remove-codex').active, isFalse);
    expect(ringFor('mcp-install-claude-code').active, isFalse);
    expect(enabled(tester, 'mcp-install-codex'), isFalse);
    expect(enabled(tester, 'mcp-remove-codex'), isFalse);

    pendingInstall.complete();
    await tester.pumpAndSettle();
    expect(ringFor('mcp-install-codex').active, isFalse);
    expect(rowText('codex', '已安装'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('helper 路径读取失败时显示错误横幅并支持重试恢复（#144）', (tester) async {
    const pageChannel = MethodChannel('test/mcp-helper-retry');
    var failHelper = true;
    mockChannel(pageChannel, (call) async {
      if (call.method == MethodNames.mcpHelperPath) {
        if (failHelper) {
          throw PlatformException(
            code: 'helper_missing',
            message: '未找到 MCP 组件',
          );
        }
        return helperPath;
      }
      return null;
    });

    await tester.pumpWidget(
      NativeGlassApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: McpSettingsPage(
              previewFrameRate: McpConstants.defaultPreviewFrameRate,
              onPreviewFrameRateChanged: (_) {},
              controlMode: McpControlMode.off,
              onControlModeChanged: (_) {},
              channel: pageChannel,
              createService: (path) => _FakeMcpService(path),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NativeGlassBanner), findsOneWidget);
    expect(find.text('未找到 MCP 组件'), findsOneWidget);

    failHelper = false;
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    expect(find.text('未找到 MCP 组件'), findsNothing);
    expect(find.byKey(const ValueKey('mcp-platform-codex')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('默认 760×640 窗口下 MCP 子页一屏完整展示、无滚动条，侧边栏避让顶部安全区（#67）', (
    tester,
  ) async {
    await open(tester, windowSize: const Size(760, 640));
    final sidebar = tester.widget<NativeGlassSidebar<SettingsPage>>(
      find.byKey(const ValueKey('settings-sidebar')),
    );
    expect(sidebar.topPadding, 38);

    final controlRow = find.ancestor(
      of: controlMode,
      matching: find.byType(NativeGlassSettingRow),
    );
    final rowSize = tester.getSize(controlRow);
    expect(rowSize.width, greaterThanOrEqualTo(416));
    expect(rowSize.height, greaterThanOrEqualTo(44));
    final controlTitle = find.descendant(
      of: controlRow,
      matching: find.text('允许操控电脑'),
    );
    final titleBounds = tester.getRect(controlTitle);
    final segmentBounds = tester.getRect(controlMode);
    expect(titleBounds.right, lessThan(segmentBounds.left));
    expect(titleBounds.center.dy, closeTo(segmentBounds.center.dy, 1));
    for (final label in ['关闭', '确认后允许', '完全允许']) {
      expect(
        tester.getCenter(controlOption(label)).dy,
        closeTo(segmentBounds.center.dy, 1),
      );
    }

    final contentList = find.descendant(
      of: find.byType(SettingsApp),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ListView &&
            widget.padding ==
                const EdgeInsets.fromLTRB(
                  GlassMetrics.pagePadding,
                  0,
                  GlassMetrics.pagePadding,
                  GlassMetrics.pagePadding,
                ),
      ),
    );
    final viewport = tester.getRect(contentList);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: contentList, matching: find.byType(Scrollable)).first,
    );
    expect(scrollable.position.maxScrollExtent, 0);
    for (final id in [
      'claude-code',
      'claude-desktop',
      'codex',
      'grok',
      'pi',
      'deepseek-harness',
    ]) {
      final row = find.byKey(ValueKey('mcp-platform-$id'));
      final bounds = tester.getRect(row);
      expect(bounds.top, greaterThanOrEqualTo(viewport.top));
      expect(bounds.bottom, lessThanOrEqualTo(viewport.bottom));
    }

    for (final (id, hint) in [
      ('pi', '重启 Pi 或执行 /mcp 后生效'),
      ('deepseek-harness', '重启 DeepSeek Harness 或等待热重载后生效'),
    ]) {
      expect(rowText(id, hint), findsNothing);
      final install = find.byKey(ValueKey('mcp-install-$id'));
      await tester.ensureVisible(install);
      await tester.tap(install);
      await tester.pumpAndSettle();
      expect(rowText(id, '已安装'), findsOneWidget);
      expect(rowText(id, hint), findsOneWidget);
      await tester.ensureVisible(rowText(id, hint));
      expect(rowText(id, hint).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
