import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';

import 'dart:async';
import 'dart:ui' as ui;

import 'package:transnap/src/common/constants/protocol/error_codes.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:transnap/src/common/constants/translation/text_mode.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/settings/screenshot/sticker_upload_dialog.dart';
import 'package:flutter/gestures.dart';

import '../support/settings_pages.dart';
import '../support/mock_channel.dart';
import '../support/window_harness.dart';

Future<Map<String, Object?>?> _windowState() async {
  const codec = StandardMethodCodec();
  Map<String, Object?>? state;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        ChannelNames.settings,
        codec.encodeMethodCall(
          const MethodCall(MethodNames.settingsWindowState),
        ),
        (reply) {
          final value = codec.decodeEnvelope(reply!);
          if (value != null) state = Map<String, Object?>.from(value as Map);
        },
      );
  return state;
}

void main() {
  testWidgets('设置引擎重建后恢复子页、输入语言分栏与正文滚动位置', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    mockChannel(
      channel,
      (call) async => switch (call.method) {
        DartEngineMethodNames.getSettings => defaultSettingsSnapshot,
        MethodNames.systemStatus => <String, Object>{},
        _ => null,
      },
    );
    setTestWindowSize(tester, const Size(800, 400));
    final capabilities = PlatformCapability.values.toSet();
    await tester.pumpWidget(SettingsApp(capabilities: capabilities));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '语言与服务');
    await tester.tap(find.text('输入翻译'));
    await tester.pumpAndSettle();
    await tester.drag(settingsContentList(), const Offset(0, -160));
    await tester.pumpAndSettle();
    final state = (await _windowState())!;
    expect(state['inputLanguages'], isTrue);
    expect(state['scrollOffset'], greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      SettingsApp(capabilities: capabilities, windowState: state),
    );
    await tester.pumpAndSettle();
    expect(find.text('翻译语言'), findsOneWidget);
    expect(await _windowState(), state);
  });

  testWidgets('菜单更新不会覆盖未保存编辑，显式重新加载才替换表单', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    const codec = StandardMethodCodec();
    var revision = 0;
    final pending = Completer<void>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map);
        await pending.future;
        if (draft['revision'] != revision) {
          throw PlatformException(
            code: ErrorCodes.settingsConflict,
            message: '设置版本冲突',
          );
        }
        return {...draft, 'revision': ++revision};
      }
      if (call.method == DartEngineMethodNames.getSettings) {
        return {
          ...defaultSettingsSnapshot,
          PreferenceKeys.primaryLanguage: revision == 0 ? 'zh-CN' : 'ja',
          PreferenceKeys.secondaryLanguage: 'en',
          'revision': revision,
        };
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '开发者模式');
    await tester.tap(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is NativeGlassSwitchTile && w.title == '仅使用快捷键',
        ),
        matching: find.byType(NativeGlassSwitch),
      ),
    );
    await tester.pumpAndSettle();
    var replied = false;
    final closing = _windowState().whenComplete(() => replied = true);
    await tester.pump();
    expect(replied, isFalse);
    revision = 1;
    pending.complete();
    expect(await closing, isNull);
    await messenger.handlePlatformMessage(
      ChannelNames.settings,
      codec.encodeMethodCall(const MethodCall(MethodNames.refreshSettings)),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NativeGlassSwitchTile>(
            find.byWidgetPredicate(
              (w) => w is NativeGlassSwitchTile && w.title == '仅使用快捷键',
            ),
          )
          .value,
      isFalse,
    );
    await openSettingsPage(tester, '语言与服务');
    expect(find.text('简体中文'), findsNWidgets(2));
    expect(await _windowState(), isNull);
    await tester.scrollUntilVisible(
      find.text('重新加载设置'),
      300,
      scrollable: settingsContentScrollable(),
    );
    await tester.pumpAndSettle();
    expect(find.text('保存设置'), findsNothing);
    expect(find.text('重试自动保存'), findsNothing);
    await tester.tap(find.text('重新加载设置'));
    await tester.pumpAndSettle();
    await tester.drag(settingsContentList(), const Offset(0, 1800));
    await tester.pumpAndSettle();
    expect(find.text('日本語'), findsNWidgets(2));
    expect(await _windowState(), isNotNull);
    await openSettingsPage(tester, '开发者模式');
    expect(
      tester
          .widget<NativeGlassSwitchTile>(
            find.byWidgetPredicate(
              (w) => w is NativeGlassSwitchTile && w.title == '仅使用快捷键',
            ),
          )
          .value,
      isTrue,
    );
  });

  testWidgets('全局翻译占用 ⌘= 时只在对应组第 12 格显示用途', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) {
        return {
          ...defaultSettingsSnapshot,
          PreferenceKeys.shortcut: {
            'key': 'Equal',
            'modifiers': ['meta'],
            'label': '=',
          },
        };
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '操作与工具栏');
    final purpose = find.byTooltip('已用于全局翻译');
    expect(purpose, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('toolbar-slot-0-11')),
        matching: purpose,
      ),
      findsOneWidget,
    );
  });

  testWidgets('录制数字组合后显示真实快捷键，取消保留当前组合', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var cancel = false;
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) {
        return defaultSettingsSnapshot;
      }
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map);
        return {...draft, 'revision': (draft['revision'] as int) + 1};
      }
      if (call.method == MethodNames.recordShortcut) {
        return cancel
            ? null
            : {
                'key': 'Digit1',
                'modifiers': ['control', 'meta'],
                'label': '1',
              };
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '快捷键');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('全局翻译快捷键')),
      300,
      scrollable: settingsContentScrollable(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('全局翻译快捷键')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('⌃ ⌘ 1'), findsOneWidget);
    for (final token in ['⌃', '⌘', '1']) {
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('全局翻译快捷键')),
          matching: find.text(token),
        ),
        findsOneWidget,
      );
    }
    cancel = true;
    await tester.tap(find.byKey(const ValueKey('全局翻译快捷键')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('⌃ ⌘ 1'), findsOneWidget);
  });
  testWidgets('没有预设快捷键的平台：未录制显示「未设置」，录制后可清除，有预设的平台不提供清除', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var saved = {...defaultSettingsSnapshot};
    var key = 'R';
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.getSettings:
          return saved;
        case DartEngineMethodNames.saveSettings:
          final draft = Map<String, Object?>.from(call.arguments as Map);
          return saved = {...draft, 'revision': (draft['revision'] as int) + 1};
        case MethodNames.recordShortcut:
          return {
            'key': 'Key$key',
            'modifiers': ['control', 'alt'],
            'label': key,
          };
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true, 'screenAccess': true};
      }
      return null;
    });
    const global = ValueKey('全局翻译快捷键');
    const input = ValueKey('输入翻译快捷键');
    final clearInput = find.byKey(const ValueKey('清除输入翻译快捷键'));

    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    expect(find.text('语言与服务'), findsNWidgets(2));
    expect(settingsSidebarRow('权限'), findsNothing);
    expect(settingsSidebarRow('录制'), findsNothing);
    await openSettingsPage(tester, '快捷键');
    for (final button in [global, input]) {
      expect(
        find.descendant(of: find.byKey(button), matching: find.text('未设置')),
        findsOneWidget,
      );
    }
    expect(clearInput.hitTestable(), findsNothing);

    await tester.tap(find.byKey(input));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.inputShortcut], isNotNull);
    expect(clearInput.hitTestable(), findsOneWidget);
    final globalRect = tester.getRect(find.byKey(global));
    final inputRect = tester.getRect(find.byKey(input));
    expect(globalRect.right, moreOrLessEquals(inputRect.right, epsilon: 0.01));

    key = 'G';
    await tester.tap(find.byKey(global));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.shortcut], isNotNull);
    await tester.tap(find.byKey(const ValueKey('清除全局翻译快捷键')));
    await tester.pumpAndSettle();
    expect(saved.containsKey(PreferenceKeys.shortcut), isFalse);
    expect(saved[PreferenceKeys.inputShortcut], isNotNull);
    await tester.tap(clearInput);
    await tester.pumpAndSettle();
    expect(saved.containsKey(PreferenceKeys.shortcut), isFalse);
    expect(saved.containsKey(PreferenceKeys.inputShortcut), isFalse);
    expect(
      find.descendant(of: find.byKey(input), matching: find.text('未设置')),
      findsOneWidget,
    );
    expect(clearInput.hitTestable(), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    saved = {
      ...saved,
      PreferenceKeys.inputShortcut: {
        'key': 'KeyR',
        'modifiers': ['control', 'alt'],
        'label': 'R',
      },
    };
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '快捷键');
    expect(clearInput, findsNothing);
  });

  testWidgets('添加服务、测试草稿、默认切换和删除通过保存形成实际状态', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var state = {...defaultSettingsSnapshot};
    var credentialIds = <String>[];
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) {
        return {...state, MethodNames.credentialIds: credentialIds};
      }
      if (call.method == DartEngineMethodNames.testService) {
        expect(state[PreferenceKeys.services], isNull);
        return '你好，世界。';
      }
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map);
        final credentials = draft.remove('credentials') as Map;
        final services = draft[PreferenceKeys.services] as List;
        credentialIds = services
            .map((e) => (e as Map)['id'] as String)
            .toList();
        if (credentials.isNotEmpty && services.isNotEmpty) {
          expect(credentials[credentialIds.single], {
            'apiKey': 'test-key',
            'appId': 'test-app',
          });
          expect((services.single as Map).containsKey('apiKey'), false);
        }
        state = {...draft, 'revision': (state['revision'] as int) + 1};
        return {...state, MethodNames.credentialIds: credentialIds};
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '服务列表');
    await tester.tap(find.text('添加服务'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.text('请填写 API Key／密钥，百度翻译还需要 App ID。'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('百度 App ID')), 'test-app');
    await tester.enterText(find.byKey(const ValueKey('百度密钥')), 'test-key');
    expect(await _windowState(), isNull);
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.text('连接成功：你好，世界。'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('百度翻译'), findsWidgets);
    await openSettingsPage(tester, '语言与服务');
    final selector = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is NativeGlassDropdown<String> && w.label == '默认翻译服务',
      ),
      matching: find.byType(TextButton),
    );
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '百度翻译'));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '开发者模式');
    await tester.tap(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is NativeGlassSwitchTile && w.title == '仅使用快捷键',
        ),
        matching: find.byType(NativeGlassSwitch),
      ),
    );
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.defaultServiceId], credentialIds.single);
    expect(state[PreferenceKeys.automatic], true);
    expect(find.text('已自动保存'), findsNothing);
    await openSettingsPage(tester, '服务列表');
    await tester.ensureVisible(find.byTooltip('删除 百度翻译'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除 百度翻译'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.services], hasLength(1));

    await tester.tap(find.byTooltip('删除 百度翻译'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.services], isEmpty);
    expect(state[PreferenceKeys.defaultServiceId], ServiceConfig.builtinId);
  });

  testWidgets('侧边栏：点选二级行切换子页并显示标题，一级标签不切换，切换保留未保存草稿', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true, 'loginItems': 'enabled'};
      }
      if (call.method == DartEngineMethodNames.getSettings) {
        return {
          PreferenceKeys.primaryLanguage: 'zh-CN',
          PreferenceKeys.secondaryLanguage: 'en',
          ...defaultSettingsSnapshot,
          PreferenceKeys.screenshotSaveDirectory: '/tmp/shots',
        };
      }
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map);
        return {...draft, 'revision': (draft['revision'] as int) + 1};
      }
      if (call.method == MethodNames.chooseDirectory) {
        return '/tmp/chosen';
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();

    expect(find.text('权限'), findsNWidgets(2));
    expect(find.text('通用'), findsOneWidget);
    expect(find.text('登录时启动'), findsNothing);
    expect(find.text('屏幕录制'), findsOneWidget);
    expect(find.text('翻译语言'), findsNothing);
    expect(find.text('截图目录'), findsNothing);
    for (final label in [
      '通用',
      '权限',
      '个性化',
      '翻译',
      '语言与服务',
      '服务列表',
      '快捷键',
      '截图',
      '保存与录制',
      '操作与工具栏',
      '贴纸',
      'MCP',
      '关于',
    ]) {
      expect(settingsSidebarRow(label), findsOneWidget);
    }

    await tester.tap(settingsSidebarRow('通用'));
    await tester.pumpAndSettle();
    await tester.tap(settingsSidebarRow('翻译'));
    await tester.pumpAndSettle();
    await tester.tap(settingsSidebarRow('截图'));
    await tester.pumpAndSettle();
    expect(find.text('屏幕录制'), findsOneWidget);
    expect(find.text('翻译'), findsOneWidget);
    expect(find.text('截图'), findsOneWidget);

    await openSettingsPage(tester, '快捷键');
    expect(find.text('快捷键'), findsNWidgets(2));
    expect(find.text('屏幕录制'), findsNothing);
    expect(find.text('仅使用快捷键'), findsNothing);
    for (final shortcut in [
      '全局翻译快捷键',
      '输入翻译快捷键',
      '区域截图快捷键',
      '实时字幕快捷键',
      '开始/停止录音快捷键',
    ]) {
      expect(find.byKey(ValueKey(shortcut)), findsOneWidget);
    }
    expect(find.text('翻译语言'), findsNothing);

    await openSettingsPage(tester, '开发者模式');
    for (final title in [
      '登录时启动',
      '仅使用快捷键',
      '记录截图历史',
      '实时翻译时同时录制',
      '截图包含鼠标指针',
      '录制包含点击特效',
      '录音后自动转文字',
      '说话人区分',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    await tester.tap(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is NativeGlassSwitchTile && w.title == '仅使用快捷键',
        ),
        matching: find.byType(NativeGlassSwitch),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(settingsSidebarRow('翻译'));
    await tester.pumpAndSettle();
    expect(find.text('仅使用快捷键'), findsOneWidget);

    await openSettingsPage(tester, '保存与录制');
    expect(find.text('保存与录制'), findsNWidgets(2));
    expect(find.text('截图目录'), findsOneWidget);
    expect(find.text('/tmp/shots'), findsOneWidget);
    expect(find.text('仅使用快捷键'), findsNothing);
    await tester.tap(find.text('选择路径'));
    await tester.pumpAndSettle();
    expect(find.text('/tmp/chosen'), findsOneWidget);

    expect(find.text('录制点击特效'), findsOneWidget);

    await openSettingsPage(tester, '操作与工具栏');
    expect(find.byKey(const ValueKey('区域截图快捷键')), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(
      find.byKey(const ValueKey('toolbar-favorite-cell-screenshot-tool-text')),
      findsOneWidget,
    );
    expect(find.text('增大字号'), findsNothing);
    expect(find.text('在 Finder 中显示'), findsNothing);

    await openSettingsPage(tester, '开发者模式');
    expect(
      tester
          .widget<NativeGlassSwitchTile>(
            find.byWidgetPredicate(
              (w) => w is NativeGlassSwitchTile && w.title == '仅使用快捷键',
            ),
          )
          .value,
      isFalse,
    );
    await openSettingsPage(tester, '语言与服务');
    expect(find.text('翻译语言'), findsOneWidget);
    expect(find.text('简体中文'), findsNWidgets(2));
  });

  testWidgets('截图子页保存GIF帧率与最大宽度，留空恢复原宽且非法值不保存', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var settings = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) return settings;
      if (call.method == DartEngineMethodNames.saveSettings) {
        settings = {
          ...Map<String, Object?>.from(call.arguments as Map),
          'revision': (settings['revision'] as int) + 1,
        };
        return settings;
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '保存与录制');
    expect(find.text('截图目录'), findsOneWidget);
    expect(find.text('系统图片目录/截图'), findsOneWidget);
    expect(find.text('每次询问'), findsNothing);
    expect(find.text('10 fps'), findsOneWidget);
    final width = find.byKey(const Key('gif-maximum-width'));
    await tester.ensureVisible(width);
    await tester.enterText(width, '600');
    await tester.pumpAndSettle();
    expect(settings[PreferenceKeys.gifMaximumWidth], 600);
    await tester.ensureVisible(find.text('10 fps'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10 fps'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('15 fps'));
    await tester.tap(find.text('15 fps'));
    await tester.pumpAndSettle();
    expect(settings[PreferenceKeys.gifFramesPerSecond], 15);
    await tester.enterText(width, '0');
    await tester.pumpAndSettle();
    expect(await _windowState(), isNull);
    expect(settings[PreferenceKeys.gifMaximumWidth], 600);
    await tester.scrollUntilVisible(
      find.textContaining('最大宽度须为正整数'),
      150,
      scrollable: settingsContentScrollable(),
    );
    expect(find.textContaining('最大宽度须为正整数'), findsOneWidget);
    await tester.scrollUntilVisible(
      width,
      -150,
      scrollable: settingsContentScrollable(),
    );
    await tester.enterText(width, '');
    await tester.pumpAndSettle();
    expect(settings.containsKey(PreferenceKeys.gifMaximumWidth), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '保存与录制');
    expect(find.text('15 fps'), findsOneWidget);
    expect(tester.widget<TextField>(width).controller!.text, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets('贴纸：添加时按原图比例给出默认大小，拖角缩小后保存；删除移除设置与文件（#103）', (tester) async {
    final png = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFFFF0000), BlendMode.src);
      final image = await recorder.endRecording().toImage(1000, 500);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
          .asUint8List();
    });
    const channel = MethodChannel(ChannelNames.settings);
    var settings = {...defaultSettingsSnapshot};
    final saved = <String>[];
    final deleted = <String>[];
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      switch (call.method) {
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return settings;
        case MethodNames.importStickerImage:
          return {'bytes': png, 'width': 1000, 'height': 500};
        case MethodNames.saveSticker:
          saved.add((call.arguments as Map)['id'] as String);
          return '/tmp/x.png';
        case MethodNames.deleteSticker:
          deleted.add((call.arguments as Map)['id'] as String);
          return null;
        case DartEngineMethodNames.saveSettings:
          final draft = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          settings = {...draft, 'revision': (settings['revision'] as int) + 1};
          return settings;
      }
      return null;
    });
    setTestWindowSize(tester, const Size(900, 1600));
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '贴纸');
    expect(find.text('还没有贴纸'), findsOneWidget);
    await tester.ensureVisible(find.text('添加图片'));
    await tester.tap(find.text('添加图片'));
    await tester.pumpAndSettle();
    expect(find.text('默认大小 512 × 256 pt'), findsOneWidget);
    final handle = find.byKey(const ValueKey('sticker-handle-3'));
    final preview = find
        .ancestor(of: handle, matching: find.byType(SizedBox))
        .first;
    final center = tester.getCenter(preview);
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(-30, -30));
    await gesture.moveTo(center + const Offset(50, 10));
    await gesture.up();
    await tester.pumpAndSettle();
    final long = (100 / StickerUploadDialog.previewScale).round();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    final stickers = settings[PreferenceKeys.stickers] as List;
    expect(saved, hasLength(1));
    expect((stickers.single as Map)['id'], saved.single);
    expect(((stickers.single as Map)['width'] as num).round(), long);

    final thumbnail = find.byKey(ValueKey('sticker-${saved.single}'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(thumbnail));
    addTearDown(mouse.removePointer);
    await tester.pump();
    await tester.tap(find.byTooltip('删除贴纸'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(settings[PreferenceKeys.stickers], hasLength(1));

    await tester.tap(find.byTooltip('删除贴纸'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(settings[PreferenceKeys.stickers], isEmpty);
    expect(deleted, saved);
  });

  testWidgets('翻译语言分段：切到输入翻译只修改输入翻译的一组语言，全局不变（#99）', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var settings = <String, Object?>{
      ...defaultSettingsSnapshot,
      PreferenceKeys.primaryLanguage: 'zh-CN',
      PreferenceKeys.secondaryLanguage: 'en',
    };
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) return settings;
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map)
          ..remove('credentials');
        settings = {...draft, 'revision': (settings['revision'] as int) + 1};
        return settings;
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '语言与服务');
    await tester.tap(find.text('输入翻译').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本語').last);
    await tester.pumpAndSettle();
    expect(settings[PreferenceKeys.inputSecondaryLanguage], 'ja');
    expect(settings[PreferenceKeys.secondaryLanguage], 'en');
    expect(settings[PreferenceKeys.inputPrimaryLanguage], 'zh-CN');
    expect(tester.takeException(), isNull);
  });
  testWidgets('提示词：四个字段、恢复默认、空提示词不能保存，保存后自动提交提示词与思考开关', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var settings = <String, Object?>{
      ...defaultSettingsSnapshot,
      PreferenceKeys.prompts[TextMode.polish]!: '自定义润色',
    };
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) return settings;
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map)
          ..remove('credentials');
        settings = {...draft, 'revision': (settings['revision'] as int) + 1};
        return settings;
      }
      return null;
    });
    setTestWindowSize(tester, const Size(900, 1400));
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '语言与服务');
    await tester.ensureVisible(find.text('编辑提示词'));
    await tester.tap(find.text('编辑提示词'));
    await tester.pumpAndSettle();

    for (final label in ['翻译', '润色', '纠错', '解释']) {
      expect(find.byKey(ValueKey('提示词-$label')), findsOneWidget);
      expect(find.byKey(ValueKey('思考-$label')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('思考-润色')));
    await tester.pumpAndSettle();

    TextButton restore(String label) =>
        tester.widget<TextButton>(find.byKey(ValueKey('恢复默认-$label')));
    expect(restore('润色').onPressed, isNotNull);
    expect(restore('纠错').onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('恢复默认-润色')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(restore('润色').onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('恢复默认-润色')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '恢复默认'));
    await tester.pumpAndSettle();
    expect(restore('润色').onPressed, isNull);

    await tester.enterText(find.byKey(const ValueKey('提示词-纠错')), '');
    await tester.pumpAndSettle();
    expect(find.text('提示词不能为空。'), findsOneWidget);
    FilledButton save() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '保存'));
    expect(save().onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('提示词-纠错')), '只纠错');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(
      settings[PreferenceKeys.prompts[TextMode.polish]!],
      defaultPrompts[TextMode.polish],
    );
    expect(settings[PreferenceKeys.prompts[TextMode.correct]!], '只纠错');
    expect(settings[PreferenceKeys.thinking[TextMode.polish]!], isTrue);
    for (final mode in [
      TextMode.translate,
      TextMode.correct,
      TextMode.explain,
    ]) {
      expect(settings[PreferenceKeys.thinking[mode]!], isFalse);
    }
    expect(
      settings[PreferenceKeys.prompts[TextMode.explain]!],
      defaultPrompts[TextMode.explain],
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('截图子页确认动作：下拉只提供复制图片与复制并保存，选择后自动保存（#111）', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var settings = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) return settings;
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map)
          ..remove('credentials');
        settings = {...draft, 'revision': (settings['revision'] as int) + 1};
        return settings;
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '操作与工具栏');
    final scrollable = settingsContentScrollable();
    await tester.scrollUntilVisible(
      find.text('复制图片'),
      150,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制图片'));
    await tester.pumpAndSettle();
    expect(find.text('复制并保存'), findsWidgets);
    await tester.tap(find.text('复制并保存').last);
    await tester.pumpAndSettle();
    expect(settings[PreferenceKeys.screenshotConfirmAction], 'copyAndSave');
    expect(tester.takeException(), isNull);
  });
  testWidgets('术语表：管理弹窗内添加、编辑与删除即时自动保存，同一目标语言下重复时留在编辑弹窗提示', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var state = <String, Object?>{
      ...defaultSettingsSnapshot,
      PreferenceKeys.primaryLanguage: 'zh-CN',
    };
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) {
        return {...state, MethodNames.credentialIds: <String>[]};
      }
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map)
          ..remove('credentials');
        state = {...draft, 'revision': (state['revision'] as int) + 1};
        return {...state, MethodNames.credentialIds: <String>[]};
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '语言与服务');
    await tester.tap(find.text('管理术语（0）'));
    await tester.pumpAndSettle();
    expect(find.text('暂无术语'), findsOneWidget);

    Future<void> add(String term, String translation) async {
      await tester.tap(find.text('添加术语'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '确定'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byKey(const ValueKey('原文术语')), term);
      await tester.enterText(find.byKey(const ValueKey('译法')), translation);
      await tester.pump();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
    }

    List<Object?> saved() => state[PreferenceKeys.glossary] as List;

    await add('API', '应用接口');
    expect(saved(), [
      {'term': 'API', 'translation': '应用接口', 'language': 'zh-CN'},
    ]);
    expect(find.text('API → 应用接口'), findsOneWidget);

    await add('api', '接口');
    expect(find.text('该目标语言下已有此术语。'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('原文术语')), 'Kubernetes');
    await tester.enterText(find.byKey(const ValueKey('译法')), '');
    await tester.pump();
    expect(find.text('该目标语言下已有此术语。'), findsNothing);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('Kubernetes（保留原文）'), findsOneWidget);
    expect(saved(), hasLength(2));

    await tester.tap(find.byTooltip('编辑 API'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('译法')), '接口');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect((saved().first as Map)['translation'], '接口');

    await tester.tap(find.byTooltip('删除 Kubernetes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(saved(), hasLength(2));

    await tester.tap(find.byTooltip('删除 Kubernetes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(saved(), [
      {'term': 'API', 'translation': '接口', 'language': 'zh-CN'},
    ]);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('管理术语（1）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('截图子页「长截图 → 滚动方式」默认手动滚动，选自动滚动后自动保存到偏好（#112）', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var state = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) {
        return {...state, MethodNames.credentialIds: <String>[]};
      }
      if (call.method == DartEngineMethodNames.saveSettings) {
        final draft = Map<String, Object?>.from(call.arguments as Map)
          ..remove('credentials');
        state = {...draft, 'revision': (state['revision'] as int) + 1};
        return {...state, MethodNames.credentialIds: <String>[]};
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '操作与工具栏');
    await tester.scrollUntilVisible(
      find.text('手动滚动'),
      150,
      scrollable: settingsContentScrollable(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动滚动'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动滚动').last);
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.scrollCaptureMode], 'automatic');
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    '开发者模式：指针开关默认关闭，「录制包含点击特效」默认开启，修改自动保存；录制页 6 种样式可选并保存（#105、#143）',
    (tester) async {
      const channel = MethodChannel(ChannelNames.settings);
      var state = {...defaultSettingsSnapshot};
      mockChannel(channel, (call) async {
        if (call.method == DartEngineMethodNames.checkSystemTranslation) {
          return languagePackInstalledStatus;
        }
        if (call.method == MethodNames.systemStatus) {
          return {'accessibility': true};
        }
        if (call.method == DartEngineMethodNames.getSettings) {
          return {...state, MethodNames.credentialIds: <String>[]};
        }
        if (call.method == DartEngineMethodNames.saveSettings) {
          final draft = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          state = {...draft, 'revision': (state['revision'] as int) + 1};
          return {...state, MethodNames.credentialIds: <String>[]};
        }
        return null;
      });
      await tester.pumpWidget(
        SettingsApp(capabilities: PlatformCapability.values.toSet()),
      );
      await tester.pumpAndSettle();
      await openSettingsPage(tester, '开发者模式');

      final cursorTile = find.byWidgetPredicate(
        (w) => w is NativeGlassSwitchTile && w.title == '截图包含鼠标指针',
      );
      await tester.scrollUntilVisible(
        cursorTile,
        200,
        scrollable: settingsContentScrollable(),
      );
      expect(tester.widget<NativeGlassSwitchTile>(cursorTile).value, isFalse);
      await tester.tap(
        find.descendant(
          of: cursorTile,
          matching: find.byType(NativeGlassSwitch),
        ),
      );
      await tester.pumpAndSettle();
      expect(state[PreferenceKeys.screenshotIncludesCursor], isTrue);

      final effectTile = find.byWidgetPredicate(
        (w) => w is NativeGlassSwitchTile && w.title == '录制包含点击特效',
      );
      await tester.scrollUntilVisible(
        effectTile,
        200,
        scrollable: settingsContentScrollable(),
      );
      expect(tester.widget<NativeGlassSwitchTile>(effectTile).value, isTrue);
      expect(find.text('区分右键与拖动轨迹'), findsNothing);
      await tester.tap(
        find.descendant(
          of: effectTile,
          matching: find.byType(NativeGlassSwitch),
        ),
      );
      await tester.pumpAndSettle();
      expect(state[PreferenceKeys.recordingClickEffectEnabled], isFalse);

      await openSettingsPage(tester, '保存与录制');
      await tester.scrollUntilVisible(
        find.byKey(const Key('click-effect-liquid')),
        200,
        scrollable: settingsContentScrollable(),
      );
      expect(find.text('录制点击特效'), findsOneWidget);
      expect(find.text('关闭'), findsNothing);
      for (final effect in RecordingClickEffect.values) {
        expect(find.byKey(Key('click-effect-${effect.name}')), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('click-effect-liquid')));
      await tester.pumpAndSettle();
      expect(state[PreferenceKeys.recordingClickEffect], 'liquid');

      await openSettingsPage(tester, '个性化');
      expect(find.text('录制点击特效'), findsNothing);
    },
  );

  testWidgets('默认翻译服务下拉固定先列谷歌翻译与系统翻译，缺省为谷歌翻译，切换可保存对应内置 ID，服务列表不出现系统翻译', (
    tester,
  ) async {
    const channel = MethodChannel(ChannelNames.settings);
    var state = <String, Object?>{
      ...defaultSettingsSnapshot,
      PreferenceKeys.services: [
        const ServiceConfig(
          id: 'saved',
          kind: 'openai',
          name: 'OpenAI',
          baseUrl: 'https://api.openai.com',
          model: 'gpt-test',
        ).toMap(),
      ],
    };
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return {
            ...state,
            MethodNames.credentialIds: <String>['saved'],
          };
        case DartEngineMethodNames.saveSettings:
          final draft = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          state = {...draft, 'revision': (state['revision'] as int) + 1};
          return {
            ...state,
            MethodNames.credentialIds: <String>['saved'],
          };
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();

    await openSettingsPage(tester, '语言与服务');
    final selector = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is NativeGlassDropdown<String> && w.label == '默认翻译服务',
      ),
      matching: find.byType(TextButton),
    );
    await tester.tap(selector);
    await tester.pumpAndSettle();
    final items = find.byType(MenuItemButton);
    expect(items, findsNWidgets(3));
    double top(String label) =>
        tester.getTopLeft(find.widgetWithText(MenuItemButton, label)).dy;
    expect(top('谷歌翻译'), lessThan(top('系统翻译')));
    expect(top('系统翻译'), lessThan(top('OpenAI')));
    expect(find.widgetWithText(MenuItemButton, '系统翻译'), findsOneWidget);
    expect(find.widgetWithText(MenuItemButton, '谷歌翻译'), findsOneWidget);
    expect(find.widgetWithText(MenuItemButton, 'OpenAI'), findsOneWidget);
    await tester.tap(find.widgetWithText(MenuItemButton, '系统翻译'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.defaultServiceId], ServiceConfig.systemId);

    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '谷歌翻译'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.defaultServiceId], ServiceConfig.builtinId);

    await openSettingsPage(tester, '服务列表');
    expect(find.byTooltip('编辑 OpenAI'), findsOneWidget);
    expect(find.textContaining('系统翻译'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('内置说话人模型默认启用，关闭后可重新启用，菜单不提供下载、导入和卸载', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    setTestWindowSize(tester, const Size(960, 800));
    var state = <String, Object?>{...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return <String, Object>{};
        case DartEngineMethodNames.getSettings:
          return state;
        case DartEngineMethodNames.speechState:
          return {
            'models': {
              'diarization': {
                'engine': 'FluidAudio',
                'total': 18877669,
                'installed': true,
                'bundled': true,
              },
            },
          };
        case DartEngineMethodNames.saveSettings:
          state = {
            ...Map<String, Object?>.from(call.arguments as Map),
            'revision': (state['revision'] as int) + 1,
          };
          return state;
      }
      return null;
    });
    await tester.pumpWidget(
      const SettingsApp(
        capabilities: {
          PlatformCapability.speech,
          PlatformCapability.fluidAudio,
        },
      ),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '开发者模式');
    final trigger = find.byKey(const ValueKey('diarization-set-trigger'));
    expect(
      find.descendant(of: trigger, matching: find.text('FluidAudio')),
      findsOneWidget,
    );
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.tap(find.text('按录音来源标注'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.identifySpeakers], isFalse);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(find.text('内置'), findsOneWidget);
    expect(find.text('从文件夹导入…'), findsNothing);
    expect(find.text('在浏览器中下载'), findsNothing);
    expect(find.byTooltip('卸载'), findsNothing);
    await tester.tap(find.text('FluidAudio'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.identifySpeakers], isTrue);
    expect(find.text('FluidAudio'), findsOneWidget);
  });

  testWidgets('录音可直接管理服务，总结只列出共享的模型服务，刷新后按 ID 保留选择', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    setTestWindowSize(tester, const Size(800, 740));
    var state = <String, Object?>{...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return <String, Object>{};
        case DartEngineMethodNames.getSettings:
          return state;
        case DartEngineMethodNames.saveSettings:
          state = {
            ...Map<String, Object?>.from(call.arguments as Map),
            'revision': (state['revision'] as int) + 1,
          };
          return state;
      }
      return null;
    });
    await tester.pumpWidget(
      const SettingsApp(capabilities: {PlatformCapability.speech}),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '录音');
    expect(find.text('自动总结'), findsOneWidget);
    expect(find.text('还没有 AI 模型服务，录音只会转成文字'), findsOneWidget);
    expect(find.text('总结服务'), findsNothing);
    expect(find.text('总结提示词'), findsNothing);
    await tester.tap(find.text('添加服务'));
    await tester.pumpAndSettle();
    expect(find.text('添加服务'), findsOneWidget);
    expect(find.text('还没有自定义服务'), findsOneWidget);

    Future<void> changeServices(String name) async {
      state = {
        ...state,
        PreferenceKeys.services: [
          for (final (kind, label) in [
            ('google', '翻译专用'),
            ('openai', '会议模型'),
            ('anthropic', name),
          ])
            ServiceConfig(
              id: kind,
              kind: kind,
              name: label,
              baseUrl: ServiceConfig.endpoints[kind]!,
              model: 'test-model',
            ).toMap(),
        ],
      };
      await emitChannelCall(channel, MethodNames.refreshSettings);
      await tester.pumpAndSettle();
    }

    await changeServices('备用模型');
    expect(find.text('翻译专用'), findsOneWidget);
    await openSettingsPage(tester, '录音');
    expect(find.text('转写完成后自动总结'), findsOneWidget);
    expect(find.text('转写文字会发送给所选模型服务'), findsOneWidget);
    expect(find.text('总结服务'), findsOneWidget);
    expect(find.text('总结提示词'), findsOneWidget);
    await tester.tap(find.text('会议模型'));
    await tester.pumpAndSettle();
    expect(find.text('翻译专用'), findsNothing);
    await tester.tap(find.text('备用模型'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.summaryServiceId], 'anthropic');
    await changeServices('改名后的模型');
    expect(find.text('改名后的模型'), findsOneWidget);
    expect(find.text('备用模型'), findsNothing);
  });

  testWidgets('从字幕设置选定主要语言的译文语言后全局翻译同步生效', (tester) async {
    setTestWindowSize(tester, const Size(800, 700));
    var state = <String, Object?>{
      ...defaultSettingsSnapshot,
      PreferenceKeys.primaryLanguage: 'zh-CN',
      PreferenceKeys.speechLanguage: 'zh-CN',
    };
    mockChannel(const MethodChannel(ChannelNames.settings), (call) async {
      switch (call.method) {
        case DartEngineMethodNames.getSettings:
          return state;
        case MethodNames.systemStatus:
          return <String, Object>{};
        case DartEngineMethodNames.saveSettings:
          state = {
            ...Map<String, Object?>.from(call.arguments as Map),
            'revision': (state['revision'] as int) + 1,
          };
          return state;
      }
      return null;
    });
    await tester.pumpWidget(
      const SettingsApp(capabilities: {PlatformCapability.speech}),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '识别与字幕');
    expect(find.text('自动（English）'), findsOneWidget);
    await tester.tap(find.text('自动（English）'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'English'));
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.secondaryLanguage], 'en');
    expect(state[PreferenceKeys.speechLanguage], 'zh-CN');
    await openSettingsPage(tester, '语言与服务');
    expect(find.text('English'), findsOneWidget);
  });

  testWidgets('通用子页显示语言包状态：查询中为检查中，成功显示说明，失败显示异常说明', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var reply = Completer<String>();
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return reply.future;
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return defaultSettingsSnapshot;
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('正在检查语言包…'), findsOneWidget);
    expect(find.text('离线翻译语言包'), findsOneWidget);
    expect(find.text('管理'), findsOneWidget);

    reply.complete('语言包已安装：English → 简体中文');
    await tester.pumpAndSettle();
    expect(find.text('语言包已安装：English → 简体中文'), findsOneWidget);
    expect(find.text('正在检查语言包…'), findsNothing);

    reply = Completer<String>();
    await openSettingsPage(tester, '快捷键');
    await openSettingsPage(tester, '权限');
    expect(find.text('正在检查语言包…'), findsOneWidget);
    reply.completeError(
      PlatformException(
        code: ErrorCodes.testFailed,
        message: '日语 → 简体中文 语言包未安装',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('日语 → 简体中文 语言包未安装'), findsOneWidget);
    expect(find.text('正在检查语言包…'), findsNothing);
  });

  testWidgets('设置窗口重新获得焦点时复查语言包，复查期间保留原状态；停在其他子页时不复查', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var reply = Completer<String>()..complete('英语 → 简体中文 语言包未安装');
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return reply.future;
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return defaultSettingsSnapshot;
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    expect(find.text('英语 → 简体中文 语言包未安装'), findsOneWidget);

    Future<void> refocus() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    reply = Completer<String>();
    await refocus();
    expect(find.text('英语 → 简体中文 语言包未安装'), findsOneWidget);
    expect(find.text('正在检查语言包…'), findsNothing);
    reply.complete('语言包已安装：英语 → 简体中文');
    await tester.pumpAndSettle();
    expect(find.text('语言包已安装：英语 → 简体中文'), findsOneWidget);

    await openSettingsPage(tester, '快捷键');
    reply = Completer<String>()..complete('不应显示');
    await refocus();
    await tester.pumpAndSettle();
    reply = Completer<String>();
    await openSettingsPage(tester, '权限');
    expect(find.text('正在检查语言包…'), findsOneWidget);
    expect(find.text('不应显示'), findsNothing);
  });

  testWidgets('全局与输入快捷键录制状态隔离，切页取消录制且不阻塞非快捷键按钮（#144）', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    final pendingShortcut = Completer<Map<String, Object>?>();
    var saved = false;
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true, 'screenAccess': false};
        case DartEngineMethodNames.getSettings:
          return defaultSettingsSnapshot;
        case MethodNames.recordShortcut:
          return pendingShortcut.future;
        case DartEngineMethodNames.saveSettings:
          saved = true;
          return {...defaultSettingsSnapshot, 'revision': 1};
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '快捷键');

    await tester.tap(find.byKey(const ValueKey('全局翻译快捷键')));
    await tester.pump();
    expect(find.text('请按下组合键，Esc 取消…'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('输入翻译快捷键')))
          .onPressed,
      isNull,
    );

    await openSettingsPage(tester, '权限');
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '授权'))
          .onPressed,
      isNotNull,
    );

    pendingShortcut.complete({
      'key': 'KeyS',
      'modifiers': ['meta'],
      'label': '⌘ S',
    });
    await tester.pumpAndSettle();
    expect(saved, isFalse);

    await openSettingsPage(tester, '快捷键');
    expect(find.text('请按下组合键，Esc 取消…'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('服务空态提示、排除应用在弹窗内添加与移除、录屏特效联动禁用及 GIF 最大宽度就地校验（#144）', (
    tester,
  ) async {
    const channel = MethodChannel(ChannelNames.settings);
    var state = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true, 'screenAccess': true};
        case DartEngineMethodNames.getSettings:
          return state;
        case MethodNames.chooseExcludedApp:
          return {'id': 'com.apple.TextEdit', 'name': '文本编辑'};
        case DartEngineMethodNames.saveSettings:
          final draft = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          state = {...draft, 'revision': (state['revision'] as int) + 1};
          return state;
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();

    await openSettingsPage(tester, '服务列表');
    expect(find.text('默认使用谷歌翻译或系统翻译'), findsOneWidget);

    await openSettingsPage(tester, '语言与服务');
    await tester.ensureVisible(find.text('管理应用（0）'));
    await tester.tap(find.text('管理应用（0）'));
    await tester.pumpAndSettle();
    expect(find.text('添加后，在这些应用中不会自动触发选区翻译'), findsOneWidget);
    await tester.tap(find.text('添加应用'));
    await tester.pumpAndSettle();
    expect(find.text('文本编辑'), findsOneWidget);
    expect(state[PreferenceKeys.excludedApps], {'com.apple.TextEdit': '文本编辑'});
    await tester.tap(find.byTooltip('移除 文本编辑'));
    await tester.pumpAndSettle();
    expect(find.text('还没有排除应用'), findsOneWidget);
    expect(state[PreferenceKeys.excludedApps], isEmpty);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    await openSettingsPage(tester, '保存与录制');
    final width = find.byKey(const Key('gif-maximum-width'));
    await tester.ensureVisible(width);
    await tester.enterText(width, '0');
    await tester.pumpAndSettle();
    expect(find.text('请输入大于 0 的整数像素宽度，留空表示不限制。'), findsOneWidget);
    expect(tester.getSize(width).width, 120);
  });

  testWidgets('快捷键按钮在字符宽度不同时保持统一最小宽度与左右对齐（#67）', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true, 'screenAccess': true};
        case DartEngineMethodNames.getSettings:
          return {
            ...defaultSettingsSnapshot,
            PreferenceKeys.shortcut: {
              'key': 'Digit2',
              'modifiers': ['shift', 'meta'],
              'label': '@',
            },
            PreferenceKeys.inputShortcut: {
              'key': 'Digit1',
              'modifiers': ['shift', 'meta'],
              'label': '!',
            },
          };
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '快捷键');

    final globalRect = tester.getRect(find.byKey(const ValueKey('全局翻译快捷键')));
    final inputRect = tester.getRect(find.byKey(const ValueKey('输入翻译快捷键')));
    expect(
      globalRect.width,
      greaterThanOrEqualTo(GlassMetrics.shortcutButtonMinWidth),
    );
    expect(
      inputRect.width,
      greaterThanOrEqualTo(GlassMetrics.shortcutButtonMinWidth),
    );
    expect((globalRect.width - inputRect.width).abs(), lessThanOrEqualTo(0.01));
    expect((globalRect.left - inputRect.left).abs(), lessThanOrEqualTo(0.01));
    expect((globalRect.right - inputRect.right).abs(), lessThanOrEqualTo(0.01));
  });

  testWidgets('截图历史记录开关在设置页加载并可切换', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var screenshotHistoryRecording = false;
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true, 'screenAccess': true};
        case DartEngineMethodNames.getSettings:
          return defaultSettingsSnapshot;
        case MethodNames.screenshotHistoryRecording:
          return screenshotHistoryRecording;
        case DartEngineMethodNames.setScreenshotHistoryRecording:
          screenshotHistoryRecording =
              (call.arguments as Map)['enabled'] as bool;
          return null;
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();

    await openSettingsPage(tester, '开发者模式');
    final screenshotTile = find.byWidgetPredicate(
      (w) => w is NativeGlassSwitchTile && w.title == '记录截图历史',
    );
    await tester.scrollUntilVisible(
      screenshotTile,
      300,
      scrollable: settingsContentScrollable(),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<NativeGlassSwitchTile>(screenshotTile).value, isFalse);
    await tester.tap(
      find.descendant(
        of: screenshotTile,
        matching: find.byType(NativeGlassSwitch),
      ),
    );
    await tester.pumpAndSettle();
    expect(screenshotHistoryRecording, isTrue);
    expect(tester.widget<NativeGlassSwitchTile>(screenshotTile).value, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('开发者模式默认折叠在关于页，展开后显示开关，再点收起，重新进入关于页仍是折叠', (tester) async {
    mockChannel(
      const MethodChannel(ChannelNames.settings),
      (call) async => switch (call.method) {
        DartEngineMethodNames.getSettings => defaultSettingsSnapshot,
        MethodNames.systemStatus => <String, Object>{},
        _ => null,
      },
    );
    setTestWindowSize(tester, const Size(760, 640));
    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '关于');
    expect(find.text('登录时启动'), findsNothing);
    expect(find.text('检查更新'), findsOneWidget);

    await tester.tap(find.text('开发者模式'));
    await tester.pumpAndSettle();
    expect(find.text('登录时启动'), findsOneWidget);
    expect(find.text('关于'), findsNWidgets(2));

    await tester.tap(find.text('开发者模式'));
    await tester.pumpAndSettle();
    expect(find.text('登录时启动'), findsNothing);
    expect(find.text('检查更新'), findsOneWidget);

    await openSettingsPage(tester, '开发者模式');
    await openSettingsPage(tester, '快捷键');
    await openSettingsPage(tester, '关于');
    expect(find.text('登录时启动'), findsNothing);
  });

  testWidgets('按段落双语对照默认开启，一个开关管理全部模型服务，没有模型服务时不显示', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    ServiceConfig service(String id, String kind) => ServiceConfig(
      id: id,
      kind: kind,
      name: id,
      baseUrl: 'https://example.com',
      model: 'model',
    );
    var state = <String, Object?>{
      ...defaultSettingsSnapshot,
      PreferenceKeys.services: [
        service('百度', 'baidu').toMap(),
        service('甲', 'openai').toMap(),
        service('乙', 'anthropic').toMap(),
      ],
    };
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return <String, Object>{};
        case DartEngineMethodNames.getSettings:
          return state;
        case DartEngineMethodNames.saveSettings:
          return state = {
            ...Map<String, Object?>.from(call.arguments as Map),
            'revision': (state['revision'] as int) + 1,
          };
      }
      return null;
    });
    setTestWindowSize(tester, const Size(800, 800));
    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '开发者模式');
    final tile = find.byWidgetPredicate(
      (w) => w is NativeGlassSwitchTile && w.title == '按段落双语对照',
    );
    expect(tester.widget<NativeGlassSwitchTile>(tile).value, isTrue);
    await tester.tap(
      find.descendant(of: tile, matching: find.byType(NativeGlassSwitch)),
    );
    await tester.pumpAndSettle();
    expect(state[PreferenceKeys.semanticPairs], isFalse);

    state = {
      ...state,
      PreferenceKeys.services: [service('百度', 'baidu').toMap()],
    };
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const SettingsApp(capabilities: {}));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '开发者模式');
    expect(tile, findsNothing);
  });
}
