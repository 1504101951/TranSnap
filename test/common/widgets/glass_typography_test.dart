import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/style/font_sets.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/widgets/glass/glass_empty_state.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/settings/settings_app.dart';

import '../../support/settings_pages.dart';

void main() {
  testWidgets('GlassText 与 GlassTextStyles 按规格映射字阶、字重与字体族', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(
          Brightness.light,
          const GlassAppearance(fontSet: FontSet.character),
        ),
        home: Builder(
          builder: (context) {
            final readingZh = GlassTextStyles.reading(context, language: 'zh-CN');
            final readingJa = GlassTextStyles.reading(context, language: 'ja');
            expect(readingZh.fontFamily, 'TranSnap SpaceGrotesk');
            expect(readingZh.fontFamilyFallback, ['TranSnap NotoSansSC']);
            expect(readingJa.fontFamily, 'TranSnap SpaceGrotesk');
            expect(readingJa.fontFamilyFallback, isEmpty);
            expect(readingJa.locale?.languageCode, 'ja');
            return const Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GlassText.pageTitle('页标题'),
                  GlassText.dialogTitle('弹窗标题'),
                  GlassText.cardHeader('卡片首行'),
                  GlassText.sectionTitle('区块标题'),
                  GlassText.body('设置行正文'),
                  GlassText.fieldLabel('表单标签'),
                  GlassText.caption('说明文案'),
                  GlassText.eyebrow('外置眉标'),
                ],
              ),
            );
          },
        ),
      ),
    );

    for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
      expect(text.text.style!.letterSpacing, 0);
    }

    final pageTitle = tester.widget<Text>(find.text('页标题')).style!;
    expect(pageTitle.fontSize, GlassMetrics.pageTitleFont);
    expect(pageTitle.fontWeight, FontWeight.w600);
    expect(pageTitle.fontFamilyFallback, ['TranSnap SmileySans-Oblique']);

    final dialogTitle = tester.widget<Text>(find.text('弹窗标题')).style!;
    expect(dialogTitle.fontSize, 17);
    expect(dialogTitle.height, 24 / 17);
    expect(dialogTitle.fontWeight, FontWeight.w600);

    final cardHeader = tester.widget<Text>(find.text('卡片首行')).style!;
    expect(cardHeader.fontSize, 15);
    expect(cardHeader.fontWeight, FontWeight.w600);
    expect(cardHeader.fontFamilyFallback, ['TranSnap SmileySans-Oblique']);

    final sectionTitle = tester.widget<Text>(find.text('区块标题')).style!;
    expect(sectionTitle.fontSize, 15);
    expect(sectionTitle.fontWeight, FontWeight.w600);
    expect(sectionTitle.fontFamilyFallback, ['TranSnap SmileySans-Oblique']);

    final body = tester.widget<Text>(find.text('设置行正文')).style!;
    expect(body.fontSize, GlassMetrics.bodyFont);
    expect(body.fontFamily, 'TranSnap SpaceGrotesk');
    expect(body.fontFamilyFallback, ['TranSnap NotoSansSC']);

    final fieldLabel = tester.widget<Text>(find.text('表单标签')).style!;
    expect(fieldLabel.fontSize, GlassMetrics.bodyFont);
    expect(fieldLabel.fontWeight, FontWeight.w600);
    expect(fieldLabel.fontFamily, 'TranSnap SpaceGrotesk');

    final caption = tester.widget<Text>(find.text('说明文案')).style!;
    expect(caption.fontSize, GlassMetrics.captionFont);
    expect(caption.fontFamily, 'TranSnap SpaceGrotesk');

    final eyebrow = tester.widget<Text>(find.text('外置眉标')).style!;
    expect(eyebrow.fontSize, GlassMetrics.microFont);
    expect(eyebrow.fontWeight, FontWeight.w600);
  });

  testWidgets('NativeGlassCardHeader 归位 titleSmall 且展示右侧操作', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(
          Brightness.light,
          const GlassAppearance(fontSet: FontSet.character),
        ),
        home: const Scaffold(
          body: NativeGlassCardHeader(
            title: '翻译服务',
            trailing: Text('添加服务'),
          ),
        ),
      ),
    );
    final header = tester.widget<Text>(find.text('翻译服务')).style!;
    expect(header.fontSize, 15);
    expect(header.fontWeight, FontWeight.w600);
    expect(header.fontFamilyFallback, ['TranSnap SmileySans-Oblique']);
    expect(find.text('添加服务'), findsOneWidget);
  });

  testWidgets('设置页快捷键行与开关行字重一致，列表子页不重复标题、添加按钮与标题同行、空状态在卡片内居中', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == MethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == MethodNames.getSettings) {
        return <String, Object?>{
          'revision': 0,
          MethodNames.credentialIds: <String>[],
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();

    await openSettingsPage(tester, '快捷键');
    TextStyle resolvedStyleOf(String text) {
      final element = tester.element(find.text(text));
      final widget = tester.widget<Text>(find.text(text));
      return DefaultTextStyle.of(element).style.merge(widget.style);
    }

    final switchTitle = resolvedStyleOf('仅使用快捷键');
    final globalShortcutTitle = resolvedStyleOf('全局翻译快捷键');
    final inputShortcutTitle = resolvedStyleOf('输入翻译快捷键');
    expect(globalShortcutTitle.fontWeight, switchTitle.fontWeight);
    expect(inputShortcutTitle.fontWeight, switchTitle.fontWeight);
    expect(globalShortcutTitle.fontWeight, isNot(FontWeight.w600));

    await openSettingsPage(tester, '操作');
    final screenshotShortcutTitle = resolvedStyleOf('区域截图快捷键');
    expect(screenshotShortcutTitle.fontWeight, switchTitle.fontWeight);
    expect(screenshotShortcutTitle.fontWeight, isNot(FontWeight.w600));

    await openSettingsPage(tester, '语言与服务');
    expect(
      find.ancestor(
        of: find.text('翻译语言'),
        matching: find.byType(NativeGlassCardHeader),
      ),
      findsOneWidget,
    );

    for (final (page, action) in [
      ('服务列表', '添加服务'),
      ('排除应用', '添加应用'),
      ('贴纸', '添加图片'),
    ]) {
      await openSettingsPage(tester, page);
      expect(find.byType(NativeGlassCardHeader), findsNothing);
      final title = find.descendant(
        of: find.byWidgetPredicate((widget) => widget is GlassText),
        matching: find.text(page),
      );
      expect(
        tester.getCenter(find.text(action)).dy,
        moreOrLessEquals(tester.getCenter(title).dy, epsilon: 1),
      );
      final empty = tester.getRect(find.byType(GlassEmptyState));
      final card = tester.getRect(find.byType(NativeGlassGroup));
      expect(empty.center.dx, moreOrLessEquals(card.center.dx, epsilon: 0.5));
    }
  });
}
