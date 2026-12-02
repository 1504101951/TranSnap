import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/style/appearance_modes.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/translation/text_mode.dart';
import 'package:transnap/src/common/widgets/motion/app_motion.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/settings/translation/glossary_editor.dart';
import 'package:transnap/src/settings/translation/prompt_editor.dart';
import 'package:transnap/src/translation/providers/service_config.dart';
import 'package:transnap/src/settings/translation/service_editor.dart';
import 'package:transnap/src/settings/screenshot/sticker_upload_dialog.dart';
import 'package:transnap/src/translation/glossary/glossary.dart';

void main() {
  testWidgets('PromptEditor 消除重复标题、报错内联归属，恢复默认需二次确认（#144）', (tester) async {
    await tester.pumpWidget(
      NativeGlassApp(
        home: Scaffold(
          body: PromptEditor(
            prompts: {
              ...defaultPrompts,
              TextMode.polish: '自定义润色提示词',
            },
            thinking: {for (final mode in TextMode.values) mode: false},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('以下提示词所有模型服务共用。'), findsOneWidget);
    expect(find.textContaining('思考只对 DeepSeek'), findsNothing);
    for (final label in ['翻译', '润色', '纠错', '解释']) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.enterText(find.byKey(const ValueKey('提示词-纠错')), '  ');
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NativeGlassField &&
            widget.semanticLabel == '纠错' &&
            widget.errorText == '提示词不能为空。',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('恢复默认-润色')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('提示词-润色')))
          .controller!
          .text,
      '自定义润色提示词',
    );

    await tester.tap(find.byKey(const ValueKey('恢复默认-润色')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '恢复默认'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('提示词-润色')))
          .controller!
          .text,
      defaultPrompts[TextMode.polish],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('PromptEditor 矮窗可滚动且隐藏滚动条避免遮挡右侧操作按钮（#67）', (tester) async {
    tester.view.physicalSize = const Size(700, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      NativeGlassApp(
        home: Scaffold(
          body: PromptEditor(
            prompts: defaultPrompts,
            thinking: {for (final mode in TextMode.values) mode: false},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('恢复默认-翻译')),
        matching: find.byType(Scrollbar),
      ),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('恢复默认-翻译')),
        matching: find.byType(RawScrollbar),
      ),
      findsNothing,
    );
    expect(
      tester.widgetList(find.byType(Scrollbar)).length,
      tester
          .widgetList(
            find.descendant(
              of: find.byType(EditableText),
              matching: find.byType(Scrollbar),
            ),
          )
          .length,
    );

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();

    final explainField = find.byKey(const ValueKey('提示词-解释'));
    await tester.ensureVisible(explainField);
    await tester.pumpAndSettle();
    expect(explainField.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('StickerUploadDialog 480pt 矮窗可滚动无溢出、24pt 手柄命中区且支持滑块缩放与深色棋盘格（#144）', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    GlassAppearance.current.value = const GlassAppearance(
      mode: AppearanceModes.dark,
    );
    addTearDown(() {
      GlassAppearance.current.value = const GlassAppearance();
    });

    final pixel = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
    await tester.pumpWidget(
      NativeGlassApp(
        home: Scaffold(
          body: StickerUploadDialog(
            bytes: Uint8List.fromList(pixel),
            pixelWidth: 200,
            pixelHeight: 100,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final handleSize = tester.getSize(
      find.byKey(const ValueKey('sticker-handle-0')),
    );
    expect(handleSize.width, greaterThanOrEqualTo(24));
    expect(handleSize.height, greaterThanOrEqualTo(24));

    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(100);
    await tester.pumpAndSettle();
    expect(find.text('默认大小 100 × 50 pt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ServiceEditor 保留自定义名称、支持密钥显隐切换及测试连接忙碌态与横幅展示（#144）', (
    tester,
  ) async {
    const channel = MethodChannel(ChannelNames.settings);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pendingTest = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == MethodNames.testService) return pendingTest.future;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(const NativeGlassApp(home: Scaffold(body: ServiceEditor())));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('配置名称')), '自建名称');
    await tester.pump();
    await tester.tap(find.text('百度翻译'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('配置名称'))).controller!.text,
      '自建名称',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('API Base URL')))
          .controller!
          .text,
      ServiceConfig.endpoints['openai'],
    );

    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('API Key'))).obscureText,
      isTrue,
    );
    await tester.tap(find.byTooltip('显示密钥'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('API Key'))).obscureText,
      isFalse,
    );

    await tester.enterText(find.byKey(const ValueKey('模型名称')), 'gpt-4o-mini');
    await tester.enterText(find.byKey(const ValueKey('API Key')), 'sk-test');
    await tester.tap(find.text('测试连接'));
    await tester.pump();

    final busyRing = tester.widget<BusyRing>(
      find.ancestor(of: find.text('正在测试…'), matching: find.byType(BusyRing)).first,
    );
    expect(busyRing.active, isTrue);

    pendingTest.complete('连接正常');
    await tester.pumpAndSettle();
    expect(find.byType(NativeGlassBanner), findsOneWidget);
    expect(find.text('连接成功：连接正常'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GlossaryEditor 重复术语内联报错且 GlossaryManager 删除需二次确认（#144）', (
    tester,
  ) async {
    const channel = MethodChannel(ChannelNames.settings);
    await tester.pumpWidget(
      NativeGlassApp(
        home: Scaffold(
          body: GlossaryManager(
            glossary: const [
              GlossaryEntry(
                term: 'API',
                translation: '接口',
                language: 'zh-CN',
              ),
            ],
            defaultLanguage: 'zh-CN',
            channel: channel,
            onChanged: (_) {},
            onImport: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加术语'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('原文术语')), 'api');
    await tester.pump();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NativeGlassField &&
            widget.label == '原文术语' &&
            widget.errorText == '该目标语言下已有此术语。',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('删除 API'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('API → 接口'), findsOneWidget);

    await tester.tap(find.byTooltip('删除 API'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.text('暂无术语'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
