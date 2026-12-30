import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/settings/mcp/mcp_platforms.dart';
import 'package:transnap/src/settings/screenshot/screenshot_toolbar_editor.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/tutorial/tutorial_app.dart';
import 'package:transnap/src/tutorial/tutorial_constants.dart';
import 'package:transnap/src/tutorial/tutorial_host.dart';

import '../support/mock_channel.dart';
import '../support/window_harness.dart';

class _TutorialMcpService extends McpPlatformService {
  _TutorialMcpService(String helperPath)
    : super(helperPath: helperPath, home: '/');

  @override
  Future<McpInstallState> detect(McpPlatform platform) async =>
      McpInstallState.notInstalled;
}

void main() {
  Future<void> emitTutorialEvent(
    MethodChannel channel,
    Map<String, Object?> payload,
  ) => emitChannelCall(channel, TutorialMethods.tutorialEvent, payload);

  AppSettings defaultSettings({
    String systemLang = 'zh-CN',
    String primaryLanguage = 'zh-CN',
    String inputPrimary = 'en',
  }) => AppSettings(
    primaryLanguage: primaryLanguage,
    secondaryLanguage: primaryLanguage == 'zh-CN' ? 'en' : 'zh-CN',
    inputPrimaryLanguage: inputPrimary,
    inputSecondaryLanguage: inputPrimary == 'zh-CN' ? 'en' : 'zh-CN',
    shortcut: (key: 'KeyT', modifiers: 3, label: 'T'),
    inputShortcut: (key: 'KeyR', modifiers: 3, label: 'R'),
    screenshotShortcut: (key: 'KeyS', modifiers: 3, label: 'S'),
  );

  testWidgets('步骤 1 直接进入划词翻译，跳过教程记录完成并关窗', (tester) async {
    setTestWindowSize(tester, const Size(960, 760));

    const channel = MethodChannel(ChannelNames.settings);
    var finished = false;
    var closed = false;
    final state = {...defaultSettings().toMap(), 'revision': 0};
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return {
            'accessibility': true,
            'screenAccess': true,
            'systemLanguage': 'zh-CN',
          };
        case DartEngineMethodNames.getSettings:
          return state;
        case DartEngineMethodNames.checkSystemTranslation:
          return '已安装离线语言包';
        case TutorialMethods.finishTutorial:
          finished = true;
          return null;
        case TutorialMethods.closeTutorial:
          closed = true;
          return null;
      }
      return null;
    });

    await tester.pumpWidget(
      TutorialApp(capabilities: PlatformCapability.values.toSet()),
    );
    await pumpFrames(tester, 4);

    expect(find.text('划词翻译'), findsOneWidget);
    expect(find.text('第 1 / 8 步'), findsOneWidget);
    expect(find.text('上一步'), findsNothing);
    expect(find.text('跳过教程'), findsOneWidget);

    await tester.tap(find.text('跳过教程'));
    await pumpFrames(tester, 2);
    expect(finished, isTrue);
    expect(closed, isTrue);
  });

  testWidgets('依次完成 8 步：先划词翻译，再选服务与语言，切换到系统翻译时提供语言包入口，可返回上一步', (tester) async {
    setTestWindowSize(tester, const Size(960, 760));

    const channel = MethodChannel(ChannelNames.settings);
    var state = <String, Object?>{
      ...defaultSettings(inputPrimary: 'zh-CN').toMap(),
      'revision': 0,
    };
    var openedLanguages = false;
    var showSelectionText = '';
    var finished = false;
    var closed = false;
    final recordedSteps = <String?>[];

    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return {
            'accessibility': true,
            'screenAccess': true,
            'systemLanguage': 'zh-CN',
          };
        case DartEngineMethodNames.getSettings:
          return state;
        case DartEngineMethodNames.saveSettings:
          final next = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          state = {...next, 'revision': (state['revision'] as int) + 1};
          return state;
        case DartEngineMethodNames.checkSystemTranslation:
          return '需安装语言包';
        case MethodNames.openTranslationLanguages:
          openedLanguages = true;
          return null;
        case MethodNames.systemShortcuts:
          return <Object>[];
        case TutorialMethods.setTutorialStep:
          recordedSteps.add((call.arguments as Map)['step'] as String?);
          return null;
        case TutorialMethods.tutorialTranslate:
          return {
            'translatedText': 'Welcome',
            'targetLanguage': 'en',
            'detectedLanguage': 'zh-CN',
          };
        case TutorialMethods.tutorialShowSelectionCard:
          showSelectionText = (call.arguments as Map)['text'] as String;
          return null;
        case TutorialMethods.finishTutorial:
          finished = true;
          return null;
        case TutorialMethods.closeTutorial:
          closed = true;
          return null;
      }
      return null;
    });

    await tester.pumpWidget(
      TutorialApp(capabilities: PlatformCapability.values.toSet()),
    );
    await pumpFrames(tester, 4);

    expect(find.text('第 1 / 8 步'), findsOneWidget);
    expect(recordedSteps.last, TutorialStep.selection.name);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNull,
    );

    expect(find.text('Welcome to TranSnap'), findsOneWidget);
    expect(find.text('选中这句话'), findsOneWidget);
    expect(find.text('快捷键不顺手？'), findsOneWidget);
    expect(find.byType(NativeGlassGroup), findsOneWidget);
    final sentence = tester.widget<EditableText>(
      find.text('Welcome to TranSnap'),
    );
    expect(sentence.style.fontSize, 26);
    expect(sentence.style.fontWeight, FontWeight.w600);
    final keycaps = find.byType(NativeGlassKeycaps);
    double keyOpacity() => tester
        .widget<Opacity>(
          find.ancestor(of: keycaps, matching: find.byType(Opacity)).first,
        )
        .opacity;
    expect(tester.getSize(keycaps).height, 27);
    expect(keyOpacity(), 0.45);
    await tester.tap(find.byKey(const ValueKey('tutorial-selection-sample')));
    await pumpFrames(tester, 2);
    expect(find.text('按下快捷键'), findsOneWidget);
    expect(keyOpacity(), 1);
    await emitTutorialEvent(channel, {'type': 'selectionHotkey'});
    await pumpFrames(tester, 4);
    expect(showSelectionText, 'Welcome to TranSnap');
    expect(find.text('翻译好了'), findsOneWidget);
    expect(keyOpacity(), 0.45);
    expect(find.text('快捷键是否生效？'), findsOneWidget);

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);

    expect(find.text('第 2 / 8 步'), findsOneWidget);
    expect(find.text(ServiceConfig.builtinName), findsOneWidget);
    expect(find.text('选中文本，将它翻译为你所选中的语言'), findsOneWidget);
    expect(find.text('选中你输入的文字，将它翻译为你选中的语言'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('tutorial-apple-language-packs')),
      findsNothing,
    );

    await tester.tap(find.text(ServiceConfig.builtinName));
    await pumpFrames(tester, 4);
    await tester.tap(find.widgetWithText(MenuItemButton, '系统翻译'));
    await pumpFrames(tester, 4);
    expect(
      find.byKey(const ValueKey('tutorial-apple-language-packs')),
      findsOneWidget,
    );
    expect(find.text('离线翻译语言包'), findsOneWidget);
    await tester.tap(find.text('安装或管理语言包'));
    await pumpFrames(tester, 2);
    expect(openedLanguages, isTrue);

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 3 / 8 步'), findsOneWidget);
    expect(recordedSteps.last, TutorialStep.input.name);
    expect(find.text('检测到输入翻译主要语言与系统语言一致，请确认。'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNull,
    );

    await tester.tap(find.text('修改'));
    await pumpFrames(tester, 4);
    expect(find.text('第 2 / 8 步'), findsOneWidget);

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 3 / 8 步'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tutorial-input-sample')));
    await pumpFrames(tester, 2);
    await emitTutorialEvent(channel, {'type': 'inputHotkey'});
    await pumpFrames(tester, 4);

    expect(find.byKey(const ValueKey('tutorial-input-result')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('tutorial-input-result')),
          )
          .controller!
          .text,
      'Welcome',
    );
    expect(find.text('快捷键是否生效？'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 4 / 8 步'), findsOneWidget);
    expect(find.byType(ScreenshotToolbarEditor), findsOneWidget);
    expect(find.byKey(const ValueKey('toolbar-favorite-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('toolbar-slot-1-11')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.text('上一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 3 / 8 步'), findsOneWidget);
    await emitTutorialEvent(channel, {'type': 'inputHotkey'});
    await pumpFrames(tester, 3);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);

    expect(find.text('第 5 / 8 步'), findsOneWidget);
    expect(recordedSteps.last, TutorialStep.ocr.name);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNull,
    );
    await emitTutorialEvent(channel, {'type': 'ocrCompleted'});
    await pumpFrames(tester, 4);
    expect(find.text('快捷键是否生效？'), findsOneWidget);

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 6 / 8 步'), findsOneWidget);
    expect(recordedSteps.last, TutorialStep.recording.name);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNull,
    );

    await emitTutorialEvent(channel, {'type': 'liveStarted'});
    await pumpFrames(tester, 4);
    expect(find.text('快捷键是否生效？'), findsOneWidget);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 7 / 8 步'), findsOneWidget);
    expect(find.text('个性化'), findsOneWidget);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 8 / 8 步'), findsOneWidget);
    expect(find.text('MCP 接入'), findsOneWidget);
    expect(find.text('允许操控电脑'), findsOneWidget);
    expect(find.text('复制客户端配置'), findsOneWidget);
    expect(find.text('跳过此步'), findsOneWidget);
    expect(recordedSteps.last, isNull);
    expect(finished, isFalse);
    await tester.tap(find.text('确认后允许'));
    await pumpFrames(tester, 2);
    expect(state[PreferenceKeys.mcpControlMode], 'ask');
    await tester.tap(find.text('上一步'));
    await pumpFrames(tester, 2);
    expect(find.text('第 7 / 8 步'), findsOneWidget);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 2);
    await tester.tap(find.text('完成教程'));
    await pumpFrames(tester, 2);
    expect(finished, isTrue);
    expect(closed, isTrue);
  });

  testWidgets('同语言提示点确认即可解锁下一步，识图步骤恢复工具后可在默认窗口一屏查看并跳过 MCP 接入', (tester) async {
    setTestWindowSize(tester, const Size(960, 760));

    const channel = MethodChannel(ChannelNames.settings);
    final base = defaultSettings(inputPrimary: 'zh-CN');
    base.screenshotToolbar = base.screenshotToolbar.copyWith(
      hidden: {ScreenshotActions.ocrCopy, ScreenshotActions.ocrTranslate},
    );
    var state = <String, Object?>{...base.toMap(), 'revision': 0};
    var finished = false;
    var closed = false;
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return {
            'accessibility': true,
            'screenAccess': true,
            'systemLanguage': 'zh-CN',
          };
        case DartEngineMethodNames.getSettings:
          return state;
        case DartEngineMethodNames.saveSettings:
          final next = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          state = {...next, 'revision': (state['revision'] as int) + 1};
          return state;
        case MethodNames.mcpHelperPath:
          return '/test/transnap-mcp';
        case DartEngineMethodNames.checkSystemTranslation:
          return '已安装';
        case TutorialMethods.finishTutorial:
          finished = true;
          return null;
        case TutorialMethods.closeTutorial:
          closed = true;
          return null;
        case TutorialMethods.tutorialShowSelectionCard:
          return null;
      }
      return null;
    });

    await tester.pumpWidget(
      TutorialApp(
        capabilities: PlatformCapability.values.toSet(),
        createMcpService: _TutorialMcpService.new,
      ),
    );
    await pumpFrames(tester, 4);
    await emitTutorialEvent(channel, {'type': 'selectionHotkey'});
    await pumpFrames(tester, 3);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);

    await tester.tap(find.text('确认'));
    await pumpFrames(tester, 2);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);

    expect(find.text('在工具栏中恢复显示'), findsOneWidget);
    await tester.tap(find.text('在工具栏中恢复显示'));
    await pumpFrames(tester, 4);
    expect(find.text('在工具栏中恢复显示'), findsNothing);
    expect((state[PreferenceKeys.screenshotToolbarHidden] as List), isEmpty);
    await emitTutorialEvent(channel, {'type': 'ocrCompleted'});
    await pumpFrames(tester, 2);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 2);
    tester.view.physicalSize = const Size(760, 640);
    await emitTutorialEvent(channel, {'type': 'liveStarted'});
    await pumpFrames(tester, 2);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 2);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 2);
    expect(find.text('第 8 / 8 步'), findsOneWidget);
    final position = Scrollable.of(tester.element(find.text('接入平台'))).position;
    expect(position.maxScrollExtent, 0);
    for (final label in [
      '允许操控电脑',
      '关闭',
      '确认后允许',
      '完全允许',
      '复制客户端配置',
      for (final platform in mcpPlatforms) platform.name,
      '上一步',
      '跳过此步',
      '完成教程',
    ]) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('跳过此步'));
    await pumpFrames(tester, 2);
    expect(finished, isTrue);
    expect(closed, isTrue);
  });

  testWidgets('第一步未设置快捷键时可录制，点更换后按新键帽重新引导', (tester) async {
    setTestWindowSize(tester, const Size(680, 560));
    const channel = MethodChannel(ChannelNames.settings);
    var state = <String, Object?>{...defaultSettings().toMap(), 'revision': 0}
      ..remove(PreferenceKeys.shortcut);
    var letter = 'Q';
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return <String, Object>{};
        case DartEngineMethodNames.getSettings:
          return state;
        case MethodNames.recordShortcut:
          return {
            'key': 'Key$letter',
            'modifiers': ['control', 'alt'],
            'label': letter,
          };
        case DartEngineMethodNames.saveSettings:
          return state = {
            ...Map<String, Object?>.from(call.arguments as Map),
            'revision': (state['revision'] as int) + 1,
          };
      }
      return null;
    });
    await tester.pumpWidget(const TutorialApp(capabilities: {}));
    await pumpFrames(tester, 4);
    expect(find.byType(NativeGlassKeycaps), findsNothing);
    await tester.tap(find.byKey(const ValueKey('全局翻译快捷键')));
    await pumpFrames(tester, 4);
    expect(find.text('Q'), findsOneWidget);
    letter = 'B';
    await tester.tap(find.text('更换'));
    await pumpFrames(tester, 4);
    expect(find.text('B'), findsOneWidget);
    expect((state[PreferenceKeys.shortcut] as Map)['key'], 'KeyB');
    expect(find.text('选中这句话'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('全局主语言为英文时划词翻译展示中文示例文本', (tester) async {
    setTestWindowSize(tester, const Size(960, 760));

    const channel = MethodChannel(ChannelNames.settings);
    final state = <String, Object?>{
      ...defaultSettings(primaryLanguage: 'en', inputPrimary: 'zh-CN').toMap(),
      'revision': 0,
    };
    var showSelectionText = '';
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return {
            'accessibility': true,
            'screenAccess': true,
            'systemLanguage': 'en',
          };
        case DartEngineMethodNames.getSettings:
          return state;
        case DartEngineMethodNames.checkSystemTranslation:
          return '已安装';
        case TutorialMethods.tutorialShowSelectionCard:
          showSelectionText = (call.arguments as Map)['text'] as String;
          return null;
      }
      return null;
    });

    await tester.pumpWidget(
      TutorialApp(capabilities: PlatformCapability.values.toSet()),
    );
    await pumpFrames(tester, 4);

    expect(find.text('第 1 / 8 步'), findsOneWidget);
    expect(find.text('欢迎您的使用'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tutorial-selection-sample')));
    await pumpFrames(tester, 2);
    await emitTutorialEvent(channel, {'type': 'selectionHotkey'});
    await pumpFrames(tester, 4);
    expect(showSelectionText, '欢迎您的使用');
  });

  testWidgets('设置关于页提供使用教程入口且按权限能力显隐', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var openedTutorial = false;
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return {'accessibility': true, 'screenAccess': true};
        case DartEngineMethodNames.getSettings:
          return {...defaultSettings().toMap(), 'revision': 0};
        case DartEngineMethodNames.checkSystemTranslation:
          return '已安装';
        case TutorialMethods.openTutorial:
          openedTutorial = true;
          return null;
      }
      return null;
    });

    final fullCaps = PlatformCapability.values.toSet();
    await tester.pumpWidget(
      SettingsApp(
        capabilities: fullCaps,
        aboutLinks: TutorialHost.aboutLinks(fullCaps),
      ),
    );
    await pumpFrames(tester, 4);

    final tutorialFinder = find.text('使用教程');
    expect(tutorialFinder, findsNothing);
    await tester.tap(find.text('关于'));
    await pumpFrames(tester, 20);
    expect(tutorialFinder, findsOneWidget);
    await tester.ensureVisible(tutorialFinder);

    await tester.tap(tutorialFinder);
    await pumpFrames(tester, 2);
    expect(openedTutorial, isTrue);

    final windowsCaps = fullCaps.difference({PlatformCapability.permissions});
    expect(TutorialHost.aboutLinks(windowsCaps), isEmpty);
  });
}
