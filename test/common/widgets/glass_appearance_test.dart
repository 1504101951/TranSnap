import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/style/appearance_modes.dart';
import 'package:transnap/src/common/constants/style/app_colors.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/history/history_list_card.dart';
import 'package:transnap/src/settings/settings_app.dart';

import '../../support/settings_pages.dart';
import '../../support/mock_channel.dart';

void main() {
  testWidgets('透明度两端经过表单校验后成功保存并重新加载', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var saved = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      if (call.method == DartEngineMethodNames.checkSystemTranslation) {
        return languagePackInstalledStatus;
      }
      if (call.method == MethodNames.systemStatus) {
        return {'accessibility': true};
      }
      if (call.method == DartEngineMethodNames.getSettings) return saved;
      if (call.method == DartEngineMethodNames.saveSettings) {
        saved = Map<String, Object?>.from(call.arguments as Map)
          ..remove('credentials')
          ..['revision'] = (saved['revision'] as int) + 1;
        return saved;
      }
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '个性化');
    expect(find.text('保存设置'), findsNothing);
    final slider = find.byType(Slider);
    for (final transparency in [0.8, 0.1]) {
      final bounds = tester.getRect(slider);
      await tester.tapAt(
        Offset(
          transparency == 0.8 ? bounds.right - 1 : bounds.left + 1,
          bounds.center.dy,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        saved[PreferenceKeys.glassOpacity],
        transparency == 0.8 ? 0.2 : 0.9,
      );
      expect(find.text('已自动保存'), findsNothing);
      expect(find.text('正在自动保存…'), findsNothing);
      await tester.scrollUntilVisible(
        slider,
        -200,
        scrollable: settingsContentScrollable(),
      );
      await tester.pumpAndSettle();
      expect(find.text('窗口透明度'), findsOneWidget);
      expect(find.text('${(transparency * 100).round()}%'), findsOneWidget);
    }
    final focus = tester.widget<FocusableActionDetector>(
      find.descendant(
        of: slider,
        matching: find.byType(FocusableActionDetector),
      ),
    );
    focus.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('11%'), findsOneWidget);
    expect(saved[PreferenceKeys.glassOpacity], 0.89);
  });

  testWidgets('保存外观广播更新材料与明暗，不覆盖未保存表单', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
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
      return null;
    });
    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '个性化');
    final slider = find.byType(Slider);
    tester.widget<Slider>(slider).onChanged!(60);
    await tester.pump();
    expect(find.text('60%'), findsOneWidget);
    await messenger.handlePlatformMessage(
      ChannelNames.appearance,
      codec.encodeMethodCall(
        const MethodCall(MethodNames.appearanceChanged, {
          PreferenceKeys.glassAppearance: 'dark',
          PreferenceKeys.glassOpacity: 0.2,
          AppearanceKeys.prefersOpaqueGlass: false,
          AppearanceKeys.accentLight: 0xFF007AFF,
          AppearanceKeys.accentDark: 0xFF0A84FF,
        }),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Slider));
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(Theme.of(context).colorScheme.onSurface, Colors.white);
    expect(find.text('60%'), findsOneWidget);
    expect(find.byType(AppKitView), findsNothing);
    Color groupFill() =>
        (tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: find.byType(NativeGlassGroup).first,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as ShapeDecoration)
            .color!;
    expect(groupFill(), AppColors.face(true));
    expect(find.textContaining('此项不生效'), findsNothing);

    Future<void> opaque(String material, {bool contrast = false}) async {
      await messenger.handlePlatformMessage(
        ChannelNames.appearance,
        codec.encodeMethodCall(
          MethodCall(MethodNames.appearanceChanged, {
            PreferenceKeys.glassAppearance: 'dark',
            PreferenceKeys.glassOpacity: 0.2,
            AppearanceKeys.glassMaterial: material,
            AppearanceKeys.prefersOpaqueGlass: true,
            AppearanceKeys.highContrast: contrast,
            AppearanceKeys.accentLight: 0xFF007AFF,
            AppearanceKeys.accentDark: 0xFF0A84FF,
          }),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await opaque(GlassMaterials.native);
    expect(find.text('系统已开启“降低透明度”，此项不生效'), findsOneWidget);
    await opaque(GlassMaterials.native, contrast: true);
    expect(find.text('系统已开启“增强对比度”，此项不生效'), findsOneWidget);
    await opaque(GlassMaterials.acrylic);
    expect(find.text('系统透明效果不可用，此项不生效'), findsOneWidget);
    await opaque(GlassMaterials.opaque);
    expect(find.text('当前系统不支持窗口透明效果，此项不生效'), findsOneWidget);
    await messenger.handlePlatformMessage(
      ChannelNames.appearance,
      codec.encodeMethodCall(
        const MethodCall(MethodNames.appearanceChanged, {
          PreferenceKeys.glassAppearance: 'light',
          PreferenceKeys.glassOpacity: 0.9,
          AppearanceKeys.prefersOpaqueGlass: false,
          AppearanceKeys.accentLight: 0xFF953D96,
          AppearanceKeys.accentDark: 0xFFA550A7,
        }),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(Theme.of(context).brightness, Brightness.light);
    expect(Theme.of(context).colorScheme.onSurface, Colors.black);
    expect(find.text('60%'), findsOneWidget);
    expect(groupFill(), AppColors.face(false));
    expect(find.textContaining('此项不生效'), findsNothing);
    expect(NativeGlassTheme.accentOf(context), const Color(0xFF953D96));
    expect(
      Theme.of(context).colorScheme.primary,
      Color.lerp(const Color(0xFF953D96), Colors.black, 0.25),
    );
  });

  test('外观快照的玻璃材质缺省为原生，接受亚克力与不透明，未知值报错', () {
    Map<String, Object> snapshot([String? material]) => {
      PreferenceKeys.glassAppearance: AppearanceModes.system,
      PreferenceKeys.glassOpacity: 0.8,
      AppearanceKeys.prefersOpaqueGlass: false,
      AppearanceKeys.accentLight: 0xFF007AFF,
      AppearanceKeys.accentDark: 0xFF0A84FF,
      AppearanceKeys.glassMaterial: ?material,
    };
    expect(GlassAppearance.fromMap(snapshot()).material, GlassMaterials.native);
    for (final material in [GlassMaterials.acrylic, GlassMaterials.opaque]) {
      expect(GlassAppearance.fromMap(snapshot(material)).material, material);
    }
    expect(
      () => GlassAppearance.fromMap(snapshot('mica')),
      throwsFormatException,
    );
  });

  testWidgets('普通控件按原不透明度和高对比度染色，译文外壳按窗口公式染色', (tester) async {
    addTearDown(() => GlassAppearance.current.value = const GlassAppearance());
    Future<void> pump(
      String material,
      Brightness brightness, {
      bool windowTint = false,
      bool highContrast = false,
      double opacity = 0.5,
    }) async {
      GlassAppearance.current.value = GlassAppearance(
        opacity: opacity,
        material: material,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: NativeGlassTheme.data(brightness),
          home: MediaQuery(
            data: MediaQueryData(highContrast: highContrast),
            child: Center(
              child: NativeGlassSurface(
                material: true,
                windowTint: windowTint,
                child: const Text('玻璃'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Iterable<Color> fills() => tester
        .widgetList<ColoredBox>(
          find.descendant(
            of: find.byType(NativeGlassSurface),
            matching: find.byType(ColoredBox),
          ),
        )
        .map((box) => box.color);

    await pump(GlassMaterials.acrylic, Brightness.light);
    expect(find.byType(AppKitView), findsNothing);
    expect(fills().single, Colors.white.withValues(alpha: 0.08));
    await pump(GlassMaterials.acrylic, Brightness.dark, opacity: 0.9);
    expect(fills().single.a, closeTo(0.144, 1e-12));
    await pump(GlassMaterials.acrylic, Brightness.dark, highContrast: true);
    expect(fills().single, Colors.black.withValues(alpha: 0.16));
    await pump(
      GlassMaterials.acrylic,
      Brightness.light,
      windowTint: true,
      highContrast: true,
    );
    expect(fills().single, AppColors.surface(false));
    await pump(GlassMaterials.acrylic, Brightness.dark, windowTint: true);
    final darkTint = fills().single;
    expect(darkTint.withValues(alpha: 1), const Color(0xFF1C1D21));
    expect(darkTint.a, closeTo(0.39375, 1e-12));
    await pump(GlassMaterials.opaque, Brightness.dark, windowTint: true);
    expect(find.byType(AppKitView), findsNothing);
    expect(fills(), contains(const Color(0xFF1C1D20)));
    await pump(GlassMaterials.native, Brightness.light, windowTint: true);
    expect(find.byType(AppKitView), findsOneWidget);
    expect(
      (tester.widget<AppKitView>(find.byType(AppKitView)).creationParams
          as Map)[AppearanceKeys.windowTint],
      isTrue,
    );
  });

  testWidgets('非整窗页面保留亚克力和不透明应用底色，原生材料不加底色', (tester) async {
    addTearDown(() => GlassAppearance.current.value = const GlassAppearance());
    mockChannel(GlassAppearance.channel, (_) async => null);
    for (final material in [
      GlassMaterials.acrylic,
      GlassMaterials.opaque,
      GlassMaterials.native,
    ]) {
      GlassAppearance.current.value = GlassAppearance(
        material: material,
        mode: AppearanceModes.light,
        opacity: 0.5,
      );
      await tester.pumpWidget(const NativeGlassApp(home: Text('非整窗页')));
      await tester.pumpAndSettle();
      final boxes = tester.widgetList<ColoredBox>(
        find.ancestor(of: find.text('非整窗页'), matching: find.byType(ColoredBox)),
      );
      if (material == GlassMaterials.native) {
        expect(boxes, isEmpty);
      } else {
        expect(
          boxes.single.color,
          material == GlassMaterials.opaque
              ? AppColors.surface(false)
              : Colors.white.withValues(alpha: 0.08),
        );
      }
    }
  });

  testWidgets('未安装强调色主题扩展时遵循所选前景色', (tester) async {
    addTearDown(() => GlassAppearance.current.value = const GlassAppearance());
    GlassAppearance.current.value = const GlassAppearance(
      accentForeground: AccentForegrounds.black,
    );
    await tester.pumpWidget(const MaterialApp(home: Text('前景色')));
    expect(
      NativeGlassTheme.onAccentOf(tester.element(find.text('前景色'))),
      AppColors.ink,
    );
  });

  testWidgets('侧边栏右缘分隔线取 hairline，窗口透明度两端一致', (tester) async {
    addTearDown(() => GlassAppearance.current.value = const GlassAppearance());
    for (final brightness in Brightness.values) {
      for (final opacity in [0.2, 0.9]) {
        GlassAppearance.current.value = GlassAppearance(
          opacity: opacity,
          material: GlassMaterials.acrylic,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: NativeGlassTheme.data(brightness),
            home: Align(
              alignment: Alignment.topLeft,
              child: NativeGlassSidebar<int>(
                value: 1,
                sections: const [
                  (
                    title: '分组',
                    icon: Icons.add,
                    value: null,
                    children: {1: '子页'},
                  ),
                ],
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(NativeGlassSidebar<int>),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container &&
                  widget.foregroundDecoration ==
                      BoxDecoration(
                        border: Border(
                          right: BorderSide(
                            color: AppColors.hairline(
                              brightness == Brightness.dark,
                            ),
                            width: 0.5,
                          ),
                        ),
                      ),
            ),
          ),
          findsOneWidget,
        );
      }
    }
  });

  testWidgets('整窗亚克力只染一层，历史卡片始终不透明，辅助功能恢复实色', (tester) async {
    const channel = MethodChannel(ChannelNames.appearance);
    addTearDown(() {
      GlassAppearance.current.value = const GlassAppearance();
    });
    Future<(Color, Color)> fills(
      String material,
      double opacity, {
      bool dark = false,
      bool prefersOpaque = false,
    }) async {
      mockChannel(
        channel,
        (_) async => {
          PreferenceKeys.glassAppearance: dark
              ? AppearanceModes.dark
              : AppearanceModes.light,
          PreferenceKeys.glassOpacity: opacity,
          AppearanceKeys.accentLight: 0xFF007AFF,
          AppearanceKeys.accentDark: 0xFF0A84FF,
          AppearanceKeys.glassMaterial: material,
          AppearanceKeys.prefersOpaqueGlass: prefersOpaque,
        },
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        const NativeGlassApp(
          home: NativeGlassWindowPage(
            glass: true,
            child: HistoryGroupCard(children: [Text('记录')]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boxes = tester.widgetList<ColoredBox>(
        find.ancestor(of: find.text('记录'), matching: find.byType(ColoredBox)),
      );
      final card = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(HistoryGroupCard),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return (boxes.single.color, (card.decoration as ShapeDecoration).color!);
    }

    for (final (opacity, light, dark) in [
      (0.9, 0.614625, 0.55875),
      (0.55, 0.4558125, 0.414375),
      (0.2, 0.297, 0.27),
    ]) {
      for (final isDark in [false, true]) {
        final (window, card) = await fills(
          GlassMaterials.acrylic,
          opacity,
          dark: isDark,
        );
        expect(window.withValues(alpha: 1), AppColors.glassTint(isDark));
        expect(window.a, closeTo(isDark ? dark : light, 1e-12));
        expect(card, AppColors.face(isDark));
        expect(
          await fills(
            GlassMaterials.acrylic,
            opacity,
            dark: isDark,
            prefersOpaque: true,
          ),
          (AppColors.surface(isDark), AppColors.face(isDark)),
        );
      }
    }
    expect(await fills(GlassMaterials.opaque, 0.2), (
      AppColors.surface(false),
      AppColors.face(false),
    ));
    expect(await fills(GlassMaterials.native, 0.2, prefersOpaque: true), (
      Colors.transparent,
      AppColors.face(false),
    ));
  });

  test('外观快照缺少系统强调色时拒绝，系统蓝时 primary 与原定值一致', () {
    expect(
      () => GlassAppearance.fromMap({
        PreferenceKeys.glassAppearance: 'system',
        PreferenceKeys.glassOpacity: 0.8,
        AppearanceKeys.prefersOpaqueGlass: false,
        AppearanceKeys.accentLight: 0xFF007AFF,
      }),
      throwsFormatException,
    );
    final light = NativeGlassTheme.data(Brightness.light).colorScheme.primary;
    final dark = NativeGlassTheme.data(Brightness.dark).colorScheme.primary;
    expect((light.r * 255).round(), 0);
    expect((light.b * 255).round(), closeTo(0xBF, 2));
    expect((dark.r * 255).round(), closeTo(0x5F, 2));
    expect((dark.b * 255).round(), 0xFF);
  });

  testWidgets('个性化页切换强调色后立即持久化，支持 6 种经典色与跟随系统（#144）', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var saved = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return saved;
        case DartEngineMethodNames.saveSettings:
          saved = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials')
            ..['revision'] = (saved['revision'] as int) + 1;
          return saved;
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '个性化');

    expect(find.text('强调色'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('accent-color-purple')));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.accentColor], AccentColors.purple);

    await tester.tap(find.byKey(const ValueKey('accent-color-system')));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.accentColor], AccentColors.system);
  });

  testWidgets('前景色对比不足时说明行提示，更换颜色后可正常保存', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    mockChannel(
      const MethodChannel(ChannelNames.appearance),
      (_) async => {
        PreferenceKeys.glassOpacity: 0.8,
        AppearanceKeys.prefersOpaqueGlass: false,
        AppearanceKeys.accentLight: 0xFFFFCC00,
        AppearanceKeys.accentDark: 0xFFFFCC00,
      },
    );
    var saved = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return saved;
        case DartEngineMethodNames.saveSettings:
          saved = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials')
            ..['revision'] = (saved['revision'] as int) + 1;
          return saved;
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '个性化');
    expect(saved[PreferenceKeys.accentForeground], isNull);
    expect(find.textContaining('低于 4.5:1，可能看不清'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('accent-foreground-white')));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.accentForeground], AccentForegrounds.white);
    expect(find.textContaining('低于 4.5:1，可能看不清'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('accent-foreground-auto')));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.accentForeground], AccentForegrounds.auto);
    expect(find.textContaining('低于 4.5:1，可能看不清'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('accent-foreground-black')));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.accentForeground], AccentForegrounds.black);
    expect(find.text('强调色上的文字'), findsOneWidget);
    expect(find.textContaining('低于 4.5:1，可能看不清'), findsNothing);
  });

  testWidgets('自定义强调色：调色盘「应用」保存大写 HEX，「取消」不改变已保存值（#144）', (tester) async {
    const channel = MethodChannel(ChannelNames.settings);
    var saved = {...defaultSettingsSnapshot};
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.checkSystemTranslation:
          return languagePackInstalledStatus;
        case MethodNames.systemStatus:
          return {'accessibility': true};
        case DartEngineMethodNames.getSettings:
          return saved;
        case DartEngineMethodNames.saveSettings:
          saved = Map<String, Object?>.from(call.arguments as Map)
            ..remove('credentials')
            ..['revision'] = (saved['revision'] as int) + 1;
          return saved;
      }
      return null;
    });

    await tester.pumpWidget(
      SettingsApp(capabilities: PlatformCapability.values.toSet()),
    );
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '个性化');

    await tester.tap(find.byKey(const ValueKey('accent-color-custom')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('color-hex')), '2ea3d6');
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.accentColor], '#2EA3D6');
    expect(find.byKey(const Key('color-hex')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('accent-color-custom')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('color-hex')), '112233');
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(saved[PreferenceKeys.accentColor], '#2EA3D6');
  });
}
