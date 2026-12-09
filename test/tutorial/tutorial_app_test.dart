import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/settings/screenshot/screenshot_toolbar_editor.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/tutorial/tutorial_app.dart';
import 'package:transnap/src/tutorial/tutorial_constants.dart';
import 'package:transnap/src/tutorial/tutorial_host.dart';
import 'package:transnap/src/tutorial/tutorial_motion.dart';

import '../support/mock_channel.dart';
import '../support/window_harness.dart';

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

  testWidgets('步骤 1 个性化直入且跳过教程记录完成并关窗', (tester) async {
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
        case MethodNames.getSettings:
          return state;
        case MethodNames.checkSystemTranslation:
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

    expect(find.text('个性化'), findsOneWidget);
    expect(find.text('第 1 / 8 步'), findsOneWidget);
    expect(find.text('上一步'), findsNothing);
    expect(find.text('跳过教程'), findsOneWidget);

    await tester.tap(find.text('跳过教程'));
    await pumpFrames(tester, 2);
    expect(finished, isTrue);
    expect(closed, isTrue);
  });

  testWidgets('步骤 2 默认内置谷歌翻译、展示最新 Tips、切 Apple 时提供语言包入口，并完成步骤 3 至 8 全流程与返回', (
    tester,
  ) async {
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
        case MethodNames.getSettings:
          return state;
        case MethodNames.saveSettings:
          final next = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          state = {...next, 'revision': (state['revision'] as int) + 1};
          return state;
        case MethodNames.checkSystemTranslation:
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
    await tester.tap(find.widgetWithText(MenuItemButton, ServiceConfig.systemName));
    await pumpFrames(tester, 4);
    expect(
      find.byKey(const ValueKey('tutorial-apple-language-packs')),
      findsOneWidget,
    );
    await tester.tap(find.text('安装或管理语言包'));
    await pumpFrames(tester, 2);
    expect(openedLanguages, isTrue);

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 3 / 8 步'), findsOneWidget);
    expect(recordedSteps.last, TutorialSteps.input);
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
          .widget<TextField>(find.byKey(const ValueKey('tutorial-input-result')))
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
    expect(recordedSteps.last, TutorialSteps.selection);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNull,
    );

    expect(find.text('Welcome to TranSnap'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tutorial-selection-sample')));
    await pumpFrames(tester, 2);
    await emitTutorialEvent(channel, {'type': 'selectionHotkey'});
    await pumpFrames(tester, 4);
    expect(showSelectionText, 'Welcome to TranSnap');
    expect(find.text('快捷键是否生效？'), findsOneWidget);

    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 5 / 8 步'), findsOneWidget);
    expect(find.byType(ScreenshotToolbarEditor), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '下一步'))
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.text('上一步'));
    await pumpFrames(tester, 4);
    expect(find.text('第 4 / 8 步'), findsOneWidget);
    await emitTutorialEvent(channel, {'type': 'selectionHotkey'});
    await pumpFrames(tester, 3);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);

    expect(find.text('第 6 / 8 步'), findsOneWidget);
    expect(recordedSteps.last, TutorialSteps.ocr);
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
    expect(find.text('第 7 / 8 步'), findsOneWidget);
    expect(recordedSteps.last, TutorialSteps.recording);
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

  testWidgets('步骤 3 同语言气泡点击确认即可解锁下一步，步骤 6 恢复工具后可跳过最后的 MCP 接入', (tester) async {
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
        case MethodNames.getSettings:
          return state;
        case MethodNames.saveSettings:
          final next = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials');
          state = {...next, 'revision': (state['revision'] as int) + 1};
          return state;
        case MethodNames.checkSystemTranslation:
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
      TutorialApp(capabilities: PlatformCapability.values.toSet()),
    );
    await pumpFrames(tester, 4);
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
    await emitTutorialEvent(channel, {'type': 'selectionHotkey'});
    await pumpFrames(tester, 3);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);

    expect(find.text('在工具栏中恢复显示'), findsOneWidget);
    await tester.tap(find.text('在工具栏中恢复显示'));
    await pumpFrames(tester, 4);
    expect(find.text('在工具栏中恢复显示'), findsNothing);
    expect(
      (state[PreferenceKeys.screenshotToolbarHidden] as List),
      isEmpty,
    );
    await emitTutorialEvent(channel, {'type': 'ocrCompleted'});
    await pumpFrames(tester, 2);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 2);
    await emitTutorialEvent(channel, {'type': 'liveStarted'});
    await pumpFrames(tester, 2);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 2);
    expect(find.text('第 8 / 8 步'), findsOneWidget);
    await tester.tap(find.text('跳过此步'));
    await pumpFrames(tester, 2);
    expect(finished, isTrue);
    expect(closed, isTrue);
  });

  testWidgets('步骤 4 当全局主语言为英文时展示中文示例文本', (tester) async {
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
        case MethodNames.getSettings:
          return state;
        case MethodNames.checkSystemTranslation:
          return '已安装';
        case TutorialMethods.tutorialTranslate:
          return {
            'translatedText': '欢迎使用',
            'targetLanguage': 'zh-CN',
            'detectedLanguage': 'en',
          };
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
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('tutorial-input-sample')));
    await pumpFrames(tester, 2);
    await emitTutorialEvent(channel, {'type': 'inputHotkey'});
    await pumpFrames(tester, 4);
    await tester.tap(find.text('下一步'));
    await pumpFrames(tester, 4);

    expect(find.text('第 4 / 8 步'), findsOneWidget);
    expect(find.text('欢迎您的使用'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tutorial-selection-sample')));
    await pumpFrames(tester, 2);
    await emitTutorialEvent(channel, {'type': 'selectionHotkey'});
    await pumpFrames(tester, 4);
    expect(showSelectionText, '欢迎您的使用');
  });

  testWidgets('MCP 动画按原始比例填宽，减少动态效果切回并保持首帧', (tester) async {
    final reference = await tester.runAsync(() async {
      final data = await rootBundle.load(TutorialMotionMetrics.mcpDemoAsset);
      final image = await decodeImageFromList(Uint8List.sublistView(data));
      try {
        return (
          ratio: image.width / image.height,
          pixels: (await image.toByteData())!.buffer.asUint8List(),
        );
      } finally {
        image.dispose();
      }
    });
    Future<void> showDemo(bool reduced) => tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: const Center(
            child: SizedBox(width: 400, child: TutorialMcpDemo()),
          ),
        ),
      ),
    );
    ui.Image? frame() => tester.widget<RawImage>(find.byType(RawImage)).image;
    Future<void> waitForFrame() async {
      for (var i = 0; frame() == null && i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(frame(), isNotNull);
    }

    await showDemo(false);
    await waitForFrame();
    expect(
      tester.getSize(find.byType(RawImage)),
      Size(400, 400 / reference!.ratio),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await showDemo(true);
    await waitForFrame();
    final still = frame()!;
    final pixels = await tester.runAsync(() => still.toByteData());
    expect(pixels!.buffer.asUint8List(), orderedEquals(reference.pixels));
    await tester.pump(const Duration(seconds: 1));
    expect(frame()!.isCloneOf(still), isTrue);
  });

  testWidgets('设置侧边栏底部在在 GitHub 点星上方注入使用教程入口且按权限能力显隐', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var openedTutorial = false;
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.systemStatus:
          return {'accessibility': true, 'screenAccess': true};
        case MethodNames.getSettings:
          return {...defaultSettings().toMap(), 'revision': 0};
        case MethodNames.checkSystemTranslation:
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
        extraSidebarFooters: TutorialHost.settingsFooters(fullCaps),
      ),
    );
    await pumpFrames(tester, 4);

    final tutorialFinder = find.text('使用教程');
    final starFinder = find.text('在 GitHub 点星');
    expect(tutorialFinder, findsOneWidget);
    expect(starFinder, findsOneWidget);
    expect(
      tester.getTopLeft(tutorialFinder).dy,
      lessThan(tester.getTopLeft(starFinder).dy),
    );

    await tester.tap(tutorialFinder);
    await pumpFrames(tester, 2);
    expect(openedTutorial, isTrue);

    final windowsCaps = fullCaps.difference({PlatformCapability.permissions});
    expect(TutorialHost.settingsFooters(windowsCaps), isEmpty);
  });
}
