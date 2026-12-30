import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:motor/motor.dart';
import 'package:transnap/src/common/constants/style/app_colors.dart';
import 'package:transnap/src/common/constants/style/appearance_modes.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/common/constants/style/interaction_metrics.dart';
import 'package:transnap/src/common/widgets/feedback/focus_visibility.dart';
import 'package:transnap/src/common/widgets/glass/glass_icon_button.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/common/widgets/icon/line_icon.dart';

void main() {
  testWidgets('同文案主要按钮与普通按钮均为 64×28，圆角为 8', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: Row(
            children: [
              GlassButton.primary(onPressed: () {}, child: const Text('OK')),
              GlassButton.text(onPressed: () {}, child: const Text('OK')),
            ],
          ),
        ),
      ),
    );
    for (final type in [FilledButton, TextButton]) {
      expect(tester.getSize(find.byType(type)), const Size(64, 28));
      final feedback = tester.widget<NativeGlassButtonFeedback>(
        find.ancestor(
          of: find.byType(type),
          matching: find.byType(NativeGlassButtonFeedback),
        ),
      );
      expect(feedback.radius, 8);
    }
  });

  testWidgets('分段未选项在鼠标悬停时呈现柔和悬停叠层且区别于实底选中项，移出后复原', (tester) async {
    final boundary = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: RepaintBoundary(
            key: boundary,
            child: NativeGlassSegments<String>(
              value: 'light',
              options: const {'system': '跟随系统', 'light': '浅色', 'dark': '深色'},
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<List<int>> pixels() async {
      final image =
          await (boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List().toList();
    }

    final before = await tester.runAsync(pixels);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(tester.getCenter(find.text('跟随系统')));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(pixels), isNot(before));
    await mouse.moveTo(const Offset(700, 500));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(pixels), before);
    await mouse.removePointer();
  });

  testWidgets('分段按钮悬停轻提示、按下加深且微缩，释放选择生效后复原', (tester) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => NativeGlassSegments<int>(
              value: selected,
              options: const {0: '第一项', 1: '第二项'},
              onChanged: (v) => update(() => selected = v),
            ),
          ),
        ),
      ),
    );
    List<Color?> colors() => tester
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .map((w) => (w.decoration as ShapeDecoration?)?.color)
        .toList();
    final before = colors();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final target = tester.getCenter(find.text('第二项'));
    await mouse.moveTo(target);
    await tester.pumpAndSettle();
    final hovered = colors();
    expect(hovered, isNot(before));
    await mouse.down(target);
    await tester.pumpAndSettle();
    final pressed = colors();
    expect(pressed, isNot(hovered));
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(colors(), before);
    await mouse.removePointer();
  });

  testWidgets('短按钮轮廓28pt且透明边缘可点击，输入32pt', (tester) async {
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: Column(
            children: [
              NativeGlassSurface(
                material: true,
                child: TextButton(
                  onPressed: () => presses++,
                  child: const Text('操作'),
                ),
              ),
              const NativeGlassField(label: '名称', child: TextField()),
            ],
          ),
        ),
      ),
    );
    final button = find.byType(TextButton);
    expect(tester.getSize(button).height, 28);
    expect(tester.getSize(button).width, 64);
    final bounds = tester.getRect(button);
    await tester.tapAt(Offset(bounds.center.dx, bounds.top - 1));
    expect(presses, 1);
    expect(tester.getSize(find.byType(TextField)).height, 32);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长当前值和菜单项换行完整展示，键盘能选择', (tester) async {
    const longName = '用于验收长中文内容能够完整展示的翻译服务名称';
    var selected = 'long';
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 520,
            child: StatefulBuilder(
              builder: (context, setState) => NativeGlassDropdown<String>(
                label: '默认翻译服务',
                value: selected,
                items: const {'long': longName, 'short': '短名称'},
                onChanged: (value) => setState(() => selected = value),
              ),
            ),
          ),
        ),
      ),
    );
    final trigger = find.byType(TextButton);
    expect(tester.getSize(trigger).width, lessThanOrEqualTo(240));
    expect(tester.getSize(trigger).height, greaterThan(28));
    final paragraph = tester.renderObject<RenderParagraph>(find.text(longName));
    expect(paragraph.didExceedMaxLines, isFalse);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    final shortOption = find.widgetWithText(MenuItemButton, '短名称');
    expect(shortOption, findsOneWidget);
    await tester.tap(shortOption);
    await tester.pumpAndSettle();
    expect(selected, 'short');
    expect(find.byType(MenuItemButton), findsNothing);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, 'long');
    expect(tester.takeException(), isNull);
  });

  testWidgets('图片选项整项可点击，键盘选择后同步可访问名称和选中状态', (tester) async {
    var value = AppearanceModes.light;
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => NativeGlassImageOptions<String>(
              value: value,
              options: AppearanceModes.labels,
              preview: (mode) => SizedBox(key: ValueKey(mode)),
              onChanged: (mode) => setState(() => value = mode),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final light = find.byKey(const ValueKey(AppearanceModes.light));
    final dark = find.byKey(const ValueKey(AppearanceModes.dark));
    expect(tester.getSize(light), const Size(72, 46));
    expect(tester.getTopLeft(dark).dx - tester.getTopRight(light).dx, 12);
    expect(
      tester.getTopLeft(find.text('浅色')).dy - tester.getBottomLeft(light).dy,
      4,
    );
    void selected(String name, bool value) => expect(
      tester.getSemantics(find.widgetWithText(TextButton, name)),
      isSemantics(
        label: name,
        isButton: true,
        hasSelectedState: true,
        isSelected: value,
      ),
    );
    selected('浅色', true);
    selected('跟随系统', false);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    selected('跟随系统', true);
    selected('浅色', false);
    await tester.tapAt(tester.getCenter(dark));
    await tester.pumpAndSettle();
    selected('深色', true);
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    selected('浅色', true);
  });

  testWidgets('开关键盘反转状态且焦点不缩小滑块', (tester) async {
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => NativeGlassSwitch(
              label: '启用',
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(NativeGlassSwitch)), const Size(36, 32));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(value, true);
    final thumb = find.byWidgetPredicate(
      (widget) =>
          widget is SizedBox && widget.width == 16 && widget.height == 16,
    );
    expect(tester.getSize(thumb), const Size(16, 16));
    expect(tester.takeException(), isNull);
  });

  testWidgets('分段控件弹簧滑块对齐各宽不等的目标段，减少动态效果直接切换（#142）', (tester) async {
    var selected = 0;
    Widget buildSegments({required bool disableAnimations}) => MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => NativeGlassSegments<int>(
              value: selected,
              options: const {0: '短', 1: '较长的分段选项标签'},
              onChanged: (next) => setState(() => selected = next),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(buildSegments(disableAnimations: false));
    await tester.pumpAndSettle();
    final indicator = find.byKey(
      const ValueKey('native-glass-segments-indicator'),
    );
    final shortButton = find.widgetWithText(TextButton, '短');
    final longButton = find.widgetWithText(TextButton, '较长的分段选项标签');
    expect(tester.getRect(indicator), tester.getRect(shortButton));
    expect(tester.getSize(longButton).width, greaterThan(76));

    await tester.tap(longButton);
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(tester.getRect(indicator), tester.getRect(longButton));

    await tester.pumpWidget(buildSegments(disableAnimations: true));
    await tester.pump();
    expect(find.byType(SingleMotionBuilder), findsNothing);
    await tester.tap(shortButton);
    await tester.pump();
    expect(selected, 0);
    expect(tester.getRect(indicator), tester.getRect(shortButton));
    expect(tester.takeException(), isNull);
  });

  testWidgets('NativeGlassStatus：已开启为成功色，未开启为警告色，两者在内容面上对比度不低于 4.5（#67）', (
    tester,
  ) async {
    Future<void> pumpStatus({
      required Brightness brightness,
      required bool granted,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: NativeGlassTheme.data(brightness),
          home: Scaffold(
            body: Center(child: NativeGlassStatus.permission(granted: granted)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final (brightness, granted, color) in [
      (Brightness.light, true, const Color(0xFF1E7B3E)),
      (Brightness.dark, true, const Color(0xFF5FD07F)),
      (Brightness.light, false, const Color(0xFF8A5A00)),
      (Brightness.dark, false, const Color(0xFFF0B44B)),
    ]) {
      await pumpStatus(brightness: brightness, granted: granted);
      final status = find.byType(NativeGlassStatus);
      expect(tester.getSemantics(status).label, granted ? '已开启' : '未开启');
      expect(find.text('已开启'), findsNothing);
      expect(find.text('未开启'), granted ? findsNothing : findsOneWidget);
      expect(
        tester
            .widget<LineIcon>(
              find.descendant(of: status, matching: find.byType(LineIcon)),
            )
            .color,
        color,
      );
      expect(
        NativeGlassTheme.contrastRatio(
          color,
          AppColors.face(brightness == Brightness.dark),
        ),
        greaterThanOrEqualTo(4.5),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'NativeGlassStatus：五种状态的文字色取各自语义色，在内容面上不低于 4.5，检测中显示 14pt 进度环（#67）',
    (tester) async {
      for (final dark in [false, true]) {
        for (final (tone, color) in [
          (NativeGlassStatusTone.done, AppColors.success(dark)),
          (NativeGlassStatusTone.pending, AppColors.warning(dark)),
          (NativeGlassStatusTone.failed, AppColors.error(dark)),
          (NativeGlassStatusTone.absent, AppColors.onSurfaceTertiary(dark)),
          (NativeGlassStatusTone.checking, AppColors.onSurfaceVariant(dark)),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: NativeGlassTheme.data(
                dark ? Brightness.dark : Brightness.light,
              ),
              themeAnimationDuration: Duration.zero,
              home: Scaffold(
                body: Center(
                  child: NativeGlassStatus(tone: tone, label: '状态'),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.widget<Text>(find.text('状态')).style!.color, color);
          expect(
            NativeGlassTheme.contrastRatio(color, AppColors.face(dark)),
            greaterThanOrEqualTo(4.5),
          );
          final ring = find.byType(CircularProgressIndicator);
          if (tone == NativeGlassStatusTone.checking) {
            expect(tester.getSize(ring), const Size.square(14));
          } else {
            expect(ring, findsNothing);
          }
        }
      }
    },
  );

  testWidgets('NativeGlassGroup 在相邻子项之间自动插入 0.5pt 分割线，单行无分割线（#142）', (
    tester,
  ) async {
    Future<void> pumpGroup(int count) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: NativeGlassGroup(
                  children: [for (var i = 0; i < count; i++) Text('Row $i')],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pumpGroup(1);
    expect(
      find.descendant(
        of: find.byType(NativeGlassGroup),
        matching: find.byType(Divider),
      ),
      findsNothing,
    );

    await pumpGroup(3);
    final dividers = tester.widgetList<Divider>(
      find.descendant(
        of: find.byType(NativeGlassGroup),
        matching: find.byType(Divider),
      ),
    );
    expect(dividers, hasLength(2));
    for (final divider in dividers) {
      expect(divider.height, 0.5);
      expect(divider.thickness, 0.5);
    }
    expect(tester.takeException(), isNull);
  });

  test('强调色实底与前景保留所选颜色，包括对比度不足的组合', () {
    const accents = [Color(0xFF007AFF), Color(0xFF0A84FF), Color(0xFFFFCC00)];
    for (final accent in accents) {
      expect(NativeGlassTheme.accentColorsFor(accent), (
        fill: accent,
        foreground: Colors.white,
      ));
    }
    expect(
      NativeGlassTheme.accentColorsFor(
        const Color(0xFFFFCC00),
        foreground: AccentForegrounds.black,
      ),
      (fill: const Color(0xFFFFCC00), foreground: const Color(0xFF1C1C1E)),
    );
    expect(
      NativeGlassTheme.accentColorsFor(
        const Color(0xFFFFCC00),
        foreground: AccentForegrounds.white,
      ),
      (fill: const Color(0xFFFFCC00), foreground: Colors.white),
    );
    expect(
      NativeGlassTheme.accentColorsFor(
        const Color(0xFF2F6FE4),
        foreground: '#FF0000',
      ),
      (fill: const Color(0xFF2F6FE4), foreground: const Color(0xFFFF0000)),
    );
  });

  test('窗口和控件的静息边框维持可辨认的对比度', () {
    final lightTheme = NativeGlassTheme.data(Brightness.light);
    final darkTheme = NativeGlassTheme.data(Brightness.dark);
    for (final (theme, dark) in [(lightTheme, false), (darkTheme, true)]) {
      for (final background in [
        AppColors.surface(dark),
        AppColors.face(dark),
        AppColors.solid(dark),
      ]) {
        expect(
          NativeGlassTheme.contrastRatio(
            theme.colorScheme.outlineVariant,
            background,
          ),
          greaterThanOrEqualTo(3.0),
          reason: 'dark=$dark background=$background',
        );
        for (final text in [
          theme.colorScheme.onSurfaceVariant,
          AppColors.onSurfaceTertiary(dark),
          theme.colorScheme.error,
          AppColors.success(dark),
          AppColors.warning(dark),
        ]) {
          expect(
            NativeGlassTheme.contrastRatio(text, background),
            greaterThanOrEqualTo(4.5),
            reason: 'dark=$dark text=$text background=$background',
          );
        }
      }
      expect(
        NativeGlassTheme.contrastRatio(
          theme.colorScheme.onError,
          theme.colorScheme.error,
        ),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  testWidgets('滑块、开关、复选框与文本选区全部跟随系统强调色（#144）', (tester) async {
    const amber = Color(0xFFFF9500);
    const appearance = GlassAppearance(
      mode: 'light',
      accentLight: amber,
      accentDark: Color(0xFFFF9F0A),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light, appearance),
        home: Scaffold(
          body: Column(
            children: [
              Slider(value: 0.5, onChanged: (_) {}),
              NativeGlassSwitch(value: true, onChanged: (_) {}, label: '开关'),
              Checkbox(value: true, onChanged: (_) {}),
              const TextField(),
            ],
          ),
        ),
      ),
    );
    final context = tester.element(find.byType(Slider));
    final theme = Theme.of(context);
    expect(theme.sliderTheme.activeTrackColor, amber);
    expect(theme.sliderTheme.overlayColor, amber.withValues(alpha: 0.24));
    expect(theme.sliderTheme.inactiveTrackColor!.a, closeTo(0.2, 0.01));
    expect(
      theme.sliderTheme.overlayShape,
      isNot(SliderComponentShape.noOverlay),
    );
    expect(
      theme.checkboxTheme.fillColor?.resolve({WidgetState.selected}),
      amber,
    );
    expect(theme.textSelectionTheme.cursorColor, amber);
    expect(theme.progressIndicatorTheme.color, amber);
    final switchContainer = tester
        .widgetList<AnimatedContainer>(
          find.descendant(
            of: find.byType(NativeGlassSwitch),
            matching: find.byType(AnimatedContainer),
          ),
        )
        .first;
    expect((switchContainer.decoration as BoxDecoration).color, amber);
  });

  testWidgets(
    'NativeGlassSurface 穿透包装层识别按钮并提供悬停、0.96 按压微缩与 2pt 焦点环（U-01、#144）',
    (tester) async {
      FocusVisibility.install();
      const accent = Color(0xFFAF52DE);
      final appearance = const GlassAppearance(
        mode: 'light',
        accentLight: accent,
        accentDark: accent,
      );
      Widget buildButton({required bool reduced}) => MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: MaterialApp(
          theme: NativeGlassTheme.data(Brightness.light, appearance),
          home: Scaffold(
            body: Center(
              child: NativeGlassSurface(
                material: true,
                child: Semantics(
                  button: true,
                  label: '矩形标注',
                  child: SizedBox.square(
                    dimension: 32,
                    child: TextButton(
                      onPressed: () {},
                      child: const Icon(LucideIcons.square),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildButton(reduced: false));
      await tester.pumpAndSettle();
      expect(find.byType(NativeGlassButtonFeedback), findsOneWidget);

      final target = tester.getCenter(find.byType(TextButton));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(target);
      await tester.pumpAndSettle();
      var overlay = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect((overlay.decoration as ShapeDecoration).color!.a, greaterThan(0));

      await mouse.down(target);
      await tester.pumpAndSettle();
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        InteractionMetrics.pressedScale,
      );
      await mouse.up();
      await tester.pumpAndSettle();
      await mouse.removePointer();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      overlay = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      final border =
          (overlay.decoration as ShapeDecoration).shape
              as RoundedSuperellipseBorder;
      expect(border.side.width, GlassMetrics.focusRingWidth);
      expect(border.side.color, accent);

      await tester.pumpWidget(buildButton(reduced: true));
      await tester.pump();
      final press = await tester.startGesture(
        tester.getCenter(find.byType(TextButton)),
      );
      await tester.pump();
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        1.0,
      );
      await press.up();
    },
  );

  testWidgets('鼠标选完下拉菜单后焦点回到按钮但不显示焦点框，按 Tab 切到下一个按钮时显示 2pt 焦点框', (
    tester,
  ) async {
    FocusVisibility.install();
    const accent = Color(0xFFAF52DE);
    const appearance = GlassAppearance(
      mode: 'light',
      accentLight: accent,
      accentDark: accent,
    );
    BorderSide ring(String key) {
      final overlay = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(AnimatedContainer),
        ),
      );
      return ((overlay.decoration as ShapeDecoration).shape
              as RoundedSuperellipseBorder)
          .side;
    }

    bool focusedIn(String key) {
      var found = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
        element,
      ) {
        found = element.widget.key == ValueKey(key);
        return !found;
      });
      return found;
    }

    var mode = 'translate';
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light, appearance),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Row(
              children: [
                NativeGlassMenuButton<String>(
                  key: const ValueKey('first'),
                  quiet: true,
                  value: mode,
                  items: const {'translate': '翻译', 'polish': '润色'},
                  onChanged: (value) => setState(() => mode = value),
                ),
                NativeGlassMenuButton<String>(
                  key: const ValueKey('second'),
                  quiet: true,
                  value: 'zh',
                  items: const {'zh': '简体中文', 'en': 'English'},
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('翻译'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('润色').last);
    await tester.pumpAndSettle();
    expect(mode, 'polish');
    expect(focusedIn('first'), isTrue);
    expect(ring('first'), BorderSide.none);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedIn('second'), isTrue);
    expect(ring('second').width, GlassMetrics.focusRingWidth);
    expect(ring('second').color, accent);
  });

  testWidgets('菜单空项容错、flat 反馈、长菜单滚动、行内报错与危险确认对话框与横幅（U-04、U-13、U-21、U-26）', (
    tester,
  ) async {
    var confirmedResult = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => SingleChildScrollView(
              child: Column(
                children: [
                  NativeGlassMenuButton<int>(
                    value: 2,
                    items: const {},
                    flat: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    onChanged: (_) {},
                  ),
                  NativeGlassMenuPanel(
                    children: [
                      for (var i = 0; i < 30; i++)
                        NativeGlassMenuItem(label: '$i fps', onPressed: () {}),
                    ],
                  ),
                  const NativeGlassField(
                    errorText: '提示词不能为空。',
                    child: TextField(),
                  ),
                  const NativeGlassBanner(message: '无法连接翻译服务'),
                  TextButton(
                    onPressed: () async {
                      confirmedResult = await NativeGlassDialog.confirm(
                        context: context,
                        title: '清空截图历史？',
                        message: '将永久删除所有截图记录和本地文件。',
                        confirmLabel: '全部清空',
                        destructive: true,
                      );
                    },
                    child: const Text('打开确认'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('提示词不能为空。'), findsOneWidget);
    expect(find.text('无法连接翻译服务'), findsOneWidget);
    expect(
      tester.getSize(find.byType(NativeGlassMenuPanel)).height,
      lessThanOrEqualTo(GlassMetrics.menuMaxHeight + 2),
    );
    expect(
      find.descendant(
        of: find.byType(NativeGlassMenuButton<int>),
        matching: find.byType(NativeGlassButtonFeedback),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('打开确认'));
    await tester.pumpAndSettle();
    expect(find.text('清空截图历史？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '全部清空'));
    await tester.pumpAndSettle();
    expect(confirmedResult, isTrue);
  });

  testWidgets('普通按钮为内容面底不创建原生玻璃视图，主要按钮不叠加底色，图标按钮静息无底（#67）', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: NativeGlassTheme.data(brightness),
          home: Scaffold(
            body: Row(
              children: [
                NativeGlassSurface(
                  key: const ValueKey('plain'),
                  material: true,
                  child: TextButton(onPressed: () {}, child: const Text('普通')),
                ),
                NativeGlassSurface(
                  key: const ValueKey('primary'),
                  material: true,
                  child: FilledButton(
                    onPressed: () {},
                    child: const Text('主要'),
                  ),
                ),
                GlassIconButton(
                  key: const ValueKey('icon'),
                  tooltip: '编辑',
                  icon: const Icon(LucideIcons.pencil),
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppKitView), findsNothing);
      List<Color?> fills(String key) => tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<ShapeDecoration>()
          .map((decoration) => decoration.color)
          .where((color) => color!.a > 0)
          .toList();
      expect(fills('plain'), [AppColors.face(brightness == Brightness.dark)]);
      expect(fills('primary'), isEmpty);
      expect(fills('icon'), isEmpty);
      expect(
        tester.getSize(find.byKey(const ValueKey('icon'))),
        const Size(32, 32),
      );
      expect(
        tester.getSize(
          find.descendant(
            of: find.byKey(const ValueKey('icon')),
            matching: find.byType(IconButton),
          ),
        ),
        const Size(28, 28),
      );
    }
  });

  testWidgets('打开菜单时当前项高亮为强调色实底，鼠标移到另一项后只高亮该项（#67）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.light),
        home: Scaffold(
          body: NativeGlassMenuButton<String>(
            value: 'en',
            items: const {'en': '英语', 'zh': '中文'},
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    final highlight = find.byKey(const ValueKey('native-glass-menu-highlight'));
    Finder item(String label) => find.widgetWithText(MenuItemButton, label);
    void expectHighlighted(String label) {
      final rect = tester.getRect(item(label));
      expect(highlight, findsOneWidget);
      expect(
        tester.getRect(highlight),
        Rect.fromLTRB(rect.left, rect.top + 1, rect.right, rect.bottom - 1),
      );
    }

    expectHighlighted('英语');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(item('中文')));
    await tester.pumpAndSettle();
    expectHighlighted('中文');
    await mouse.removePointer();
  });

  testWidgets('行内提示显示操作并响应点击，没有操作时只显示文字（#67）', (tester) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.dark),
        home: Scaffold(
          body: Column(
            children: [
              NativeGlassBanner(
                message: '服务连接超时',
                actionLabel: '重试',
                onAction: () => retries++,
              ),
              const NativeGlassBanner(
                message: '已导出',
                tone: NativeGlassBannerTone.info,
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(NativeGlassBanner).first).height, 32);
    expect(
      tester.widget<Text>(find.text('服务连接超时')).style!.color,
      AppColors.error(true),
    );
    expect(
      tester.widget<Text>(find.text('已导出')).style!.color,
      AppColors.onSurfaceVariant(true),
    );
    await tester.tap(find.text('重试'));
    expect(retries, 1);
    expect(find.byType(TextButton), findsOneWidget);
  });

  testWidgets('整行悬停：底色内缩 4 且不改行高，两侧分隔线淡出，移出复原', (tester) async {
    const accent = Color(0xFFB45309);
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(
          Brightness.light,
          const GlassAppearance(accentLight: accent),
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: NativeGlassGroup(
                children: [
                  for (var i = 0; i < 4; i++)
                    NativeGlassTapRow(
                      onTap: () {},
                      builder: (_, detail) => SizedBox(
                        height: 48,
                        child: Text('行 $i', style: TextStyle(color: detail)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final rows = find.byType(NativeGlassTapRow);
    final card = tester.getRect(find.byType(NativeGlassGroup));
    final fill = find.descendant(
      of: rows.at(1),
      matching: find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.decoration is ShapeDecoration,
      ),
    );
    double alpha() =>
        (tester.widget<DecoratedBox>(fill).decoration as ShapeDecoration)
            .color!
            .a;
    List<double> dividers() => [
      for (final item in tester.widgetList<AnimatedOpacity>(
        find.ancestor(
          of: find.byType(Divider),
          matching: find.byType(AnimatedOpacity),
        ),
      ))
        item.opacity,
    ];
    Color? detail() => tester.widget<Text>(find.text('行 1')).style!.color;
    expect(alpha(), 0);
    expect(dividers(), [1, 1, 1]);
    expect(detail(), AppColors.onSurfaceTertiary(false));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(rows.at(1)));
    await tester.pumpAndSettle();
    expect(alpha(), closeTo(0.09, 0.001));
    expect(dividers(), [0, 0, 1]);
    expect(detail(), AppColors.onSurfaceVariant(false));
    expect(tester.getRect(find.byType(NativeGlassGroup)), card);
    final row = tester.getRect(rows.at(1));
    final box = tester.getRect(fill);
    expect(box.left - card.left, 4);
    expect(card.right - box.right, 4);
    expect(box.top - row.top, 4);
    expect(row.bottom - box.bottom, 4);

    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(alpha(), 0);
    expect(dividers(), [1, 1, 1]);
  });

  testWidgets('整行悬停在减弱动态效果时一帧内切换，按下不缩放', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NativeGlassTheme.data(Brightness.dark),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: NativeGlassGroup(
              children: [
                NativeGlassTapRow(
                  onTap: () {},
                  builder: (_, _) => const SizedBox(height: 48),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final row = find.byType(NativeGlassTapRow);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(row));
    addTearDown(mouse.removePointer);
    await tester.pump();
    await tester.pump();
    final fill = tester.widget<DecoratedBox>(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && w.decoration is ShapeDecoration,
        ),
      ),
    );
    expect((fill.decoration as ShapeDecoration).color!.a, closeTo(0.2, 0.001));
    await mouse.down(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widget<AnimatedScale>(
            find.descendant(of: row, matching: find.byType(AnimatedScale)),
          )
          .scale,
      1,
    );
    await mouse.up();
    await tester.pump();
  });

  test('悬停底色上的小字对预设色与系统强调色保持 4.5 对比度，深色系统黄为最低值', () {
    for (final (dark, colors) in [
      (
        false,
        [
          0xFF007AFF,
          0xFFFFCC00,
          0xFF8E8E93,
          0xFF2F6FE4,
          0xFF6E56CF,
          0xFFC9356E,
          0xFFC2560F,
          0xFF0B7F72,
          0xFF57606C,
        ],
      ),
      (
        true,
        [
          0xFF0A84FF,
          0xFFFFD60A,
          0xFF98989D,
          0xFF4C8DFF,
          0xFF9B8AFB,
          0xFFF06A97,
          0xFFFF8F4D,
          0xFF2EC4AE,
          0xFFA3AAB4,
        ],
      ),
    ]) {
      for (final color in colors) {
        final fill = Color.alphaBlend(
          Color(color)
              .withValues(alpha: InteractionMetrics.rowHoverOpacity(dark)),
          AppColors.face(dark),
        );
        expect(
          NativeGlassTheme.contrastRatio(
            AppColors.onSurfaceVariant(dark),
            fill,
          ),
          greaterThanOrEqualTo(4.5),
          reason: 'dark=$dark ${color.toRadixString(16)}',
        );
      }
    }
  });
}
