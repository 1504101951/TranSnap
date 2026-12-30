import 'package:flutter/foundation.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/constants/screenshot/toolbar_grid.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/preferences/screenshot_toolbar_edits.dart';
import 'package:transnap/src/screenshot/toolbar/toolbar_layout.dart';
import 'package:transnap/src/common/constants/protocol/shortcut_keys.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/settings/screenshot/screenshot_toolbar_editor.dart';
import 'package:transnap/src/common/preferences/screenshot_toolbar_preferences.dart';

import '../support/toolbar.dart';

void main() {
  const cmd = ShortcutModifiers.meta;
  const opt = ShortcutModifiers.alt;
  const ctrl = ShortcutModifiers.control;

  test('常用组默认 11 个工具，等号留空，两个修饰键组各 12 个空格', () {
    final value = ScreenshotToolbarPreferences();
    expect(value.favorites, [
      ScreenshotActions.crop,
      ScreenshotActions.rect,
      ScreenshotActions.record,
      ScreenshotActions.ocrCopy,
      ScreenshotActions.ocrTranslate,
      ScreenshotActions.pin,
      ScreenshotActions.text,
      ScreenshotActions.brush,
      ScreenshotActions.beautify,
      ScreenshotActions.ratio,
      ScreenshotActions.save,
      null,
    ]);
    expect(value.columns.map((c) => c.modifiers), [cmd, opt]);
    for (final column in value.columns) {
      expect(column.slots, List<String?>.filled(12, null));
    }
    expect(
      ScreenshotActions.composable.containsKey(ScreenshotActions.cursor),
      isFalse,
    );
    final grid = [for (final c in value.columns) ...c.slots.nonNulls];
    expect(grid.toSet().intersection(value.favorites.toSet()), isEmpty);
    expect(value.shortcutLabel(ScreenshotActions.crop), '1');
    expect(value.shortcutLabel(ScreenshotActions.pin), '6');
    expect(value.shortcutLabel(ScreenshotActions.text), '7');
    expect(value.shortcutLabel(ScreenshotActions.beautify), '9');
    expect(value.shortcutLabel(ScreenshotActions.close), isNull);
    expect(value.shortcutLabel(ScreenshotActions.scrolling), isNull);
    expect(value.actionAt(0, 2), ScreenshotActions.rect);
    expect(value.actionAt(0, 6), ScreenshotActions.pin);
    expect(value.shortcutLabel(ScreenshotActions.ratio), '0');
    expect(value.shortcutLabel(ScreenshotActions.save), '-');
    expect(value.actionAt(0, 12), isNull);
    expect(value.actionAt(opt, 6), isNull);
    expect(value.actionAt(ctrl, 1), isNull);
  });

  test('网格、子级、隐藏与常用往返保存；空格存为空字符串', () {
    final base = groupedToolbar();
    final value = base.copyWith(
      hidden: {ScreenshotActions.save},
      favorites: toolbarRow([ScreenshotActions.text, ScreenshotActions.crop]),
      columns: [
        ToolbarColumn(
          cmd,
          toolbarRow([
            ScreenshotActions.rect,
            null,
            null,
            ScreenshotActions.brush,
            ScreenshotActions.record,
          ]),
        ),
        ToolbarColumn(
          opt,
          toolbarRow([
            ScreenshotActions.beautify,
            ScreenshotActions.ratio,
            ScreenshotActions.save,
            null,
            null,
            ScreenshotActions.pin,
          ]),
        ),
        ToolbarColumn(
          ctrl,
          toolbarRow([
            ScreenshotActions.ocrCopy,
            ScreenshotActions.ocrTranslate,
          ]),
        ),
      ],
    );
    expect(value.validate, returnsNormally);
    final map = value.toMap();
    expect(
      (map[PreferenceKeys.screenshotToolbarColumns] as List).last,
      allOf(
        containsPair('slots', contains('')),
        containsPair('modifiers', ['control']),
      ),
    );
    expect(ToolbarColumn(cmd | opt | ctrl, const []).toMap()['modifiers'], [
      'control',
      'alt',
      'meta',
    ]);
    final restored = ScreenshotToolbarPreferences.fromMap(map);
    expect(
      restored.columns.map((c) => c.slots),
      value.columns.map((c) => c.slots),
    );
    expect(restored.columns.map((c) => c.modifiers), [cmd, opt, ctrl]);
    expect(restored.children, value.children);
    expect(restored.hidden, {ScreenshotActions.save});
    expect(restored.favorites, value.favorites);
  });

  test('没有网格的旧结构整体重置为默认网格，不迁移旧顺序与快捷键', () {
    final restored = ScreenshotToolbarPreferences.fromMap({
      'screenshotToolbarOrder': [ScreenshotActions.close],
      'screenshotToolbarShortcuts': {
        ScreenshotActions.close: {'keyId': 0x31, 'modifiers': 0},
      },
      'screenshotToolbarHidden': [ScreenshotActions.copy],
      'screenshotToolbarColumns': [
        ToolbarColumn(0, [ScreenshotActions.close]).toMap(),
      ],
      'screenshotToolbarGroups': [
        ToolbarColumn(cmd, [ScreenshotActions.crop]).toMap(),
      ],
      'screenshotToolbarFavorites': [ScreenshotActions.crop],
      'screenshotToolbarChildren': {
        ScreenshotActions.crop: [ScreenshotActions.record],
      },
    });
    final defaults = ScreenshotToolbarPreferences();
    expect(
      restored.columns.map((c) => c.slots),
      defaults.columns.map((c) => c.slots),
    );
    expect(restored.children, defaults.children);
    expect(restored.hidden, isEmpty);
    expect(restored.favorites, defaults.favorites);
  });

  test('任意一组格数不等于 12 时重置整张网格，保留独立的图形模式配置', () {
    final value = groupedToolbar().copyWith(
      hidden: {ScreenshotActions.text},
      hiddenShapes: {ShapeVariant.circle},
    );
    for (final size in [6, 11, 13]) {
      for (final favorite in [true, false]) {
        final map = value.toMap();
        final slots = List.filled(size, '');
        if (favorite) {
          map[PreferenceKeys.screenshotToolbarFavorites] = slots;
        } else {
          (map[PreferenceKeys.screenshotToolbarColumns] as List).last['slots'] =
              slots;
        }
        final restored = ScreenshotToolbarPreferences.fromMap(map);
        expect(
          restored.toMap(),
          ScreenshotToolbarPreferences(hiddenShapes: {ShapeVariant.circle})
              .toMap(),
        );
      }
    }
  });

  test('读取时把缺少的功能补在首个常用空格，不更改原配置，重复读取保持位置', () {
    final base = groupedToolbar();
    final missing = base.copyWith(
      hidden: {ScreenshotActions.brush},
      children: {...base.children}..remove(ScreenshotActions.beautify),
    );
    expect(missing.validate, throwsFormatException);
    final map = missing.toMap();
    final restored = ScreenshotToolbarPreferences.fromMap(map);
    expect(restored.validate, returnsNormally);
    expect(
      restored.toMap(),
      missing
          .copyWith(
            favorites: [...missing.favorites]..[6] = ScreenshotActions.sticker,
          )
          .toMap(),
    );
    expect(map, missing.toMap());
    expect(
      ScreenshotToolbarPreferences.fromMap(restored.toMap()).toMap(),
      restored.toMap(),
    );
  });

  test('移除一级、子级、父级和隐藏项，原子级与缺项按登记顺序补齐，保留其余关系', () {
    final base = groupedToolbar();
    final value = base.copyWith(
      favorites: [...base.favorites]
        ..[2] = 'gone'
        ..[6] = 'parent',
      columns: [base.columns.first.withSlot(3, 'old'), base.columns.last],
      children: {
        'parent': [ScreenshotActions.ruler, ScreenshotActions.scrolling],
        ScreenshotActions.crop: ['child', ScreenshotActions.eyedropper],
        ScreenshotActions.beautify: [ScreenshotActions.sticker],
      },
      hidden: {
        'gone',
        'parent',
        'child',
        ScreenshotActions.ruler,
        ScreenshotActions.save,
      },
    );
    final restored = ScreenshotToolbarPreferences.fromMap(value.toMap());
    expect(
      restored.toMap(),
      base
          .copyWith(
            favorites: [...base.favorites]
              ..[6] = ScreenshotActions.scrolling
              ..[7] = ScreenshotActions.ruler,
            children: {
              ScreenshotActions.crop: [ScreenshotActions.eyedropper],
              ScreenshotActions.beautify: [ScreenshotActions.sticker],
            },
            hidden: {ScreenshotActions.ruler, ScreenshotActions.save},
          )
          .toMap(),
    );
    expect(
      ScreenshotToolbarPreferences.fromMap(restored.toMap()).toMap(),
      restored.toMap(),
    );
  });

  test('常用组满时从首列开始补，重复登记的有效功能仍拒绝读取', () {
    final base = ScreenshotToolbarPreferences();
    final value = base.copyWith(
      favorites: [...base.favorites]..[11] = ScreenshotActions.sticker,
      columns: [
        base.columns.first.withSlot(0, ScreenshotActions.eyedropper),
        base.columns.last,
      ],
      children: {
        ScreenshotActions.crop: [ScreenshotActions.ruler],
      },
    );
    final restored = ScreenshotToolbarPreferences.fromMap(value.toMap());
    expect(
      restored.columns.first.slots,
      toolbarRow([ScreenshotActions.eyedropper, ScreenshotActions.scrolling]),
    );
    expect(restored.favorites, value.favorites);
    final duplicate = value.copyWith(
      columns: [
        value.columns.first,
        value.columns.last.withSlot(0, ScreenshotActions.crop),
      ],
    );
    expect(
      () => ScreenshotToolbarPreferences.fromMap(duplicate.toMap()),
      throwsFormatException,
    );
  });

  ScreenshotToolbarPreferences fullGrid(List<int> modifiers) {
    final ids = [
      ScreenshotActions.record,
      ScreenshotActions.crop,
      ...ScreenshotActions.composable.keys.where(
        (id) => !{
          ScreenshotActions.crop,
          ScreenshotActions.record,
          ScreenshotActions.scrolling,
          ScreenshotActions.ocrTranslate,
        }.contains(id),
      ),
    ];
    List<String> row(int group) => List.generate(ToolbarGrid.slots, (index) {
      final slot = group * ToolbarGrid.slots + index;
      return ids.elementAtOrNull(slot) ?? 'extra-$slot';
    });
    return ScreenshotToolbarPreferences(
      favorites: row(0),
      columns: [
        for (final (index, mask) in modifiers.indexed)
          ToolbarColumn(mask, row(index + 1)),
      ],
      children: {
        ScreenshotActions.crop: [ScreenshotActions.scrolling],
      },
    );
  }

  test('常用组和已有列都满时追加首个未用组合，保留用户列顺序', () {
    final value = fullGrid([opt, cmd]);
    final restored = value.withMissingActions();
    expect(
      restored.toMap(),
      value
          .copyWith(
            columns: [
              ...value.columns,
              ToolbarColumn(ctrl, toolbarRow([ScreenshotActions.ocrTranslate])),
            ],
          )
          .toMap(),
    );
  });

  test('macOS 七个组合均已用尽时补入首个可带子级的一级工具', () {
    final value = fullGrid(ToolbarModifiers.allowed);
    expect(value.withMissingActions().children, {
      ScreenshotActions.crop: [
        ScreenshotActions.scrolling,
        ScreenshotActions.ocrTranslate,
      ],
    });
  });

  test('图形按保存顺序显示，隐藏当前模式回到首个可见模式，禁止全部隐藏', () {
    final defaults = ScreenshotToolbarPreferences.fromMap({});
    expect(defaults.visibleShapes, [
      ShapeVariant.rectangle,
      ShapeVariant.circle,
      ShapeVariant.arrow,
      ShapeVariant.step,
      ShapeVariant.filledRectangle,
      ShapeVariant.filledCircle,
    ]);
    final changed = defaults.copyWith(
      shapeOrder: [...defaults.shapeOrder.reversed],
      hiddenShapes: {ShapeVariant.filledCircle, ShapeVariant.rectangle},
    );
    final restored = ScreenshotToolbarPreferences.fromMap(changed.toMap());
    expect(restored.visibleShapes, [
      ShapeVariant.filledRectangle,
      ShapeVariant.step,
      ShapeVariant.arrow,
      ShapeVariant.circle,
    ]);
    expect(
      restored.availableShape(ShapeVariant.rectangle),
      ShapeVariant.filledRectangle,
    );
    expect(restored.availableShape(ShapeVariant.arrow), ShapeVariant.arrow);
    expect(
      defaults.copyWith(hiddenShapes: ShapeVariant.values.toSet()).validate,
      throwsFormatException,
    );
  });

  test('校验修饰键组合、重复分组、每组 12 格和最多 8 组', () {
    final base = ScreenshotToolbarPreferences();
    ScreenshotToolbarPreferences withModifiers(List<int> modifiers) =>
        base.copyWith(
          columns: [
            for (final (index, column) in base.columns.indexed)
              ToolbarColumn(modifiers[index], column.slots),
          ],
        );
    for (final invalid in [
      [0, opt, cmd | opt],
      [ShortcutModifiers.shift, opt, cmd | opt],
      [cmd | ShortcutModifiers.shift, opt, cmd | opt],
      [cmd, cmd, opt],
    ]) {
      expect(
        () => withModifiers(invalid).validate(),
        throwsFormatException,
        reason: '$invalid',
      );
    }
    expect(
      () => withModifiers([ctrl, cmd | opt | ctrl, opt | ctrl]).validate(),
      returnsNormally,
    );
    expect(
      () => base
          .copyWith(
            columns: [
              ToolbarColumn(cmd, base.columns[0].slots.take(5).toList()),
              ...base.columns.skip(1),
            ],
          )
          .validate(),
      throwsFormatException,
    );
    final nine = [
      ...base.columns,
      for (final modifiers in ToolbarModifiers.allowed)
        if (!base.columns.any((column) => column.modifiers == modifiers))
          ToolbarColumn(modifiers, List.filled(ToolbarGrid.slots, null)),
      ToolbarColumn(cmd | opt, List.filled(ToolbarGrid.slots, null)),
      ToolbarColumn(cmd, List.filled(ToolbarGrid.slots, null)),
    ];
    expect(nine.length, 9);
    expect(
      () => base.copyWith(columns: nine).validate(),
      throwsFormatException,
    );
    for (final favorites in [
      [...base.favorites, ScreenshotActions.close],
      [ScreenshotActions.crop, ScreenshotActions.crop],
      [ScreenshotActions.scrolling],
    ]) {
      expect(
        () => base.copyWith(favorites: favorites).validate(),
        throwsFormatException,
        reason: '$favorites',
      );
    }
  });

  test('校验：每个功能在格位与子级中恰好一次，只有一级的工具可以带子级', () {
    final base = ScreenshotToolbarPreferences();
    final duplicate = base.copyWith(
      columns: [
        base.columns[0],
        base.columns[1].withSlot(5, ScreenshotActions.close),
      ],
    );
    expect(duplicate.validate, throwsFormatException);
    final favoriteTwice = base.copyWith(
      columns: [
        base.columns[0],
        base.columns[1].withSlot(5, ScreenshotActions.crop),
      ],
    );
    expect(favoriteTwice.validate, throwsFormatException);
    expect(
      () => base
          .copyWith(
            children: {
              ...base.children,
              ScreenshotActions.save: [ScreenshotActions.sticker],
            }..remove(ScreenshotActions.beautify),
          )
          .validate(),
      throwsFormatException,
    );
  });

  test('全局快捷键与系统快捷键按数字行键名换算为格位，带 ⇧ 或数字行 12 键以外的键不落在网格', () {
    expect(ToolbarGrid.slotOf('Digit1', cmd), (modifiers: cmd, digit: 1));
    expect(ToolbarGrid.slotOf('Digit6', ctrl | opt), (
      modifiers: ctrl | opt,
      digit: 6,
    ));
    for (final (index, code) in [
      'Digit7',
      'Digit8',
      'Digit9',
      'Digit0',
      'Minus',
      'Equal',
    ].indexed) {
      expect(ToolbarGrid.slotOf(code, cmd), (modifiers: cmd, digit: index + 7));
    }
    expect(ToolbarGrid.slotOf('NumpadEqual', cmd), isNull);
    expect(ToolbarGrid.slotOf('KeyA', cmd), isNull);
    expect(ToolbarGrid.slotOf('Digit1', cmd | ShortcutModifiers.shift), isNull);
  });

  test('全局快捷键允许与截图工具栏格位重复且不影响校验', () {
    AppSettings withTranslate(String key, int modifiers) => AppSettings(
      primaryLanguage: 'zh-CN',
      screenshotToolbar: groupedToolbar(),
      shortcut: (key: key, modifiers: modifiers, label: 'x'),
    );
    expect(withTranslate('Digit1', cmd).validate, returnsNormally);
    expect(withTranslate('Digit5', cmd | opt).validate, returnsNormally);
    expect(withTranslate('Digit7', cmd).validate, returnsNormally);
  });

  group('Windows 工具栏', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('补齐时追加的 Windows 列不设置组合键', () {
      final value = fullGrid([ctrl]);
      final restored = value.withMissingActions();
      expect(
        restored.toMap(),
        value
            .copyWith(
              columns: [
                ...value.columns,
                ToolbarColumn(0, toolbarRow([ScreenshotActions.ocrTranslate])),
              ],
            )
            .toMap(),
      );
    });

    test('八列全满时保留所有格位，跳过不可带子级的首项并追加到已有子级后', () {
      final value = fullGrid(List.filled(8, 0));
      final restored = value.withMissingActions();
      expect(
        restored.toMap(),
        value
            .copyWith(
              children: {
                ScreenshotActions.crop: [
                  ScreenshotActions.scrolling,
                  ScreenshotActions.ocrTranslate,
                ],
              },
            )
            .toMap(),
      );
      expect(restored.withMissingActions().toMap(), restored.toMap());
    });

    test('未设置的组保留工具位置，常用格位独立生效', () {
      final value = ToolbarEdits.addColumn(groupedToolbar());
      final loaded = ScreenshotToolbarPreferences.fromMap(value.toMap());
      expect(loaded.columns.map((column) => column.modifiers), [0, 0, 0]);
      expect(loaded.columns.first.slots.first, ScreenshotActions.text);
      expect(ToolbarLayout.grid(loaded), isEmpty);
      expect(loaded.shortcutLabel(ScreenshotActions.text), isNull);
      expect(loaded.actionAt(0, 1), ScreenshotActions.crop);
      expect(loaded.actionAt(cmd, 1), isNull);
    });

    test('Windows 组合可含 Shift，允许与工具格位重复，拒绝组间或全局快捷键之间重复', () {
      const mask = ctrl | ShortcutModifiers.shift;
      final value = ToolbarEdits.withModifiers(groupedToolbar(), 0, mask);
      final loaded = ScreenshotToolbarPreferences.fromMap(value.toMap());
      expect(loaded.shortcutLabel(ScreenshotActions.text), 'Ctrl+Shift+1');
      expect(loaded.actionAt(mask, 1), ScreenshotActions.text);
      expect(
        ToolbarLayout.grid(loaded).single.cells.first,
        ScreenshotActions.text,
      );
      expect(
        ToolbarEdits.withModifiers(loaded, 1, mask).validate,
        throwsFormatException,
      );
      final settings = AppSettings(
        primaryLanguage: 'zh',
        screenshotToolbar: loaded,
        screenshotShortcut: (key: 'Digit1', modifiers: mask, label: '1'),
      );
      expect(settings.validate, returnsNormally);
      settings.screenshotToolbar = ToolbarEdits.placeInSlot(
        loaded,
        ScreenshotActions.text,
        (column: 0, slot: 11),
      )!;
      settings.screenshotShortcut = (key: 'Equal', modifiers: mask, label: '=');
      expect(settings.validate, returnsNormally);
      final restored = AppSettings.fromMap(settings.toMap());
      expect(restored.screenshotShortcut, settings.screenshotShortcut);
      expect(
        restored.screenshotToolbar.actionAt(mask, 12),
        ScreenshotActions.text,
      );
      restored.shortcut = restored.screenshotShortcut;
      expect(restored.validate, throwsFormatException);
    });
  });

  group('网格编辑器', () {
    Future<ScreenshotToolbarPreferences Function()> pumpEditor(
      WidgetTester tester,
      ScreenshotToolbarPreferences value, {
      Set<ToolbarShortcut> systemSlots = const {},
      Map<ToolbarShortcut, String> globalSlots = const {},
    }) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var saved = value;
      await tester.pumpWidget(
        MaterialApp(
          theme: NativeGlassTheme.data(Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScreenshotToolbarEditor(
                value: value,
                onChanged: (next) => saved = next,
                systemSlots: systemSlots,
                globalSlots: globalSlots,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return () => saved;
    }

    Future<TestGesture> hover(WidgetTester tester, String id) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(ValueKey('drag-$id'))));
      await tester.pumpAndSettle();
      return mouse;
    }

    Future<void> drag(WidgetTester tester, String id, Finder target) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey('drag-$id'))),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(tester.getCenter(target));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('Windows 多个未设置分组可分别设置和清除，不丢失工具', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final saved = await pumpEditor(tester, groupedToolbar());
        expect(find.text('未设置'), findsNWidgets(2));
        final first = find.byKey(const ValueKey('toolbar-modifiers-0'));
        await tester.tap(first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ctrl').last);
        await tester.pumpAndSettle();
        expect(saved().actionAt(ctrl, 1), ScreenshotActions.text);
        await tester.tap(first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('未设置').hitTestable());
        await tester.pumpAndSettle();
        expect(saved().actionAt(ctrl, 1), isNull);
        expect(saved().columns.first.slots.first, ScreenshotActions.text);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('全局占用空格显示用途，拖入第 12 格后提示工具名称、系统优先与用途', (tester) async {
      final saved = await pumpEditor(
        tester,
        groupedToolbar(),
        systemSlots: {(modifiers: opt, digit: 12)},
        globalSlots: {(modifiers: opt, digit: 12): '输入翻译'},
      );
      expect(find.byTooltip('已用于输入翻译'), findsOneWidget);
      await drag(
        tester,
        ScreenshotActions.save,
        find.byKey(const ValueKey('toolbar-slot-1-11')),
      );
      expect(saved().shortcutLabel(ScreenshotActions.save), '⌥=');
      expect(find.byTooltip('保存 · 系统优先 · 已用于输入翻译'), findsOneWidget);
      expect(find.text('系统优先'), findsNothing);
    });

    testWidgets('空格位使用浅色底，无描边，圆角为 9', (tester) async {
      await pumpEditor(tester, groupedToolbar());
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(const ValueKey('toolbar-slot-0-5')),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final decoration = box.decoration as ShapeDecoration;
      final colors = Theme.of(
        tester.element(find.byKey(const ValueKey('toolbar-slot-0-5'))),
      ).colorScheme;
      expect(decoration.color, colors.onSurface.withValues(alpha: 0.05));
      final shape = decoration.shape as RoundedSuperellipseBorder;
      expect(shape.side, BorderSide.none);
      expect(shape.borderRadius, BorderRadius.circular(9));
    });

    testWidgets('拖动组头手柄调整组顺序，组合与格位随组移动、快捷键不变；方向键上下移动组', (tester) async {
      final saved = await pumpEditor(tester, groupedToolbar());
      await drag(
        tester,
        'column-1',
        find.byKey(const ValueKey('toolbar-column-0')),
      );
      expect(saved().columns.map((c) => c.modifiers), [opt, cmd]);
      expect(saved().shortcutLabel(ScreenshotActions.beautify), '⌥1');
      expect(saved().shortcutLabel(ScreenshotActions.text), '⌘1');

      await tester.tap(find.byKey(const ValueKey('drag-column-0')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(saved().columns.map((c) => c.modifiers), [opt, cmd]);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(saved().columns.map((c) => c.modifiers), [cmd, opt]);
      expect(saved().shortcutLabel(ScreenshotActions.beautify), '⌥1');
    });

    testWidgets('表头标出 1–9、0、-、=；拖到有工具的格子交换，拖到空格留下原位空格', (tester) async {
      final saved = await pumpEditor(tester, groupedToolbar());
      final digits = find.descendant(
        of: find.byKey(const ValueKey('toolbar-digits')),
        matching: find.byType(Text),
      );
      expect(
        [for (final text in tester.widgetList<Text>(digits)) text.data],
        ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-', '='],
      );
      expect(
        tester.getCenter(digits.first).dx,
        tester.getCenter(find.byKey(const ValueKey('toolbar-slot-0-0'))).dx,
      );
      await drag(
        tester,
        ScreenshotActions.text,
        find.byKey(const ValueKey('toolbar-slot-1-0')),
      );
      expect(saved().shortcutLabel(ScreenshotActions.text), '⌥1');
      expect(saved().shortcutLabel(ScreenshotActions.beautify), '⌘1');

      await drag(
        tester,
        ScreenshotActions.save,
        find.byKey(const ValueKey('toolbar-slot-1-5')),
      );
      expect(saved().shortcutLabel(ScreenshotActions.save), '⌥6');
      expect(saved().columns[1].slots[2], isNull);
    });

    testWidgets('添加组用第一个未使用的组合，只有空组可删除，组合下拉不含其他组已用的组合', (tester) async {
      final saved = await pumpEditor(tester, groupedToolbar());
      expect(
        find.byKey(const ValueKey('toolbar-remove-column-0')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('toolbar-add-column')));
      await tester.pumpAndSettle();
      expect(saved().columns.last.modifiers, ctrl);
      final menu = tester.widget<NativeGlassMenuButton<int>>(
        find.byKey(const ValueKey('toolbar-modifiers-2')),
      );
      expect(menu.items.keys, isNot(contains(cmd)));
      expect(menu.items.keys, contains(ctrl));
      await tester.tap(find.byKey(const ValueKey('toolbar-remove-column-2')));
      await tester.pumpAndSettle();
      expect(saved().columns.length, 2);
    });

    testWidgets('点按可承载子级的工具显示子级列表；格位工具拖入成为子级，子级拖出到格位成为一级', (tester) async {
      final saved = await pumpEditor(tester, groupedToolbar());
      await tester.tap(
        find.byKey(
          const ValueKey('toolbar-favorite-cell-${ScreenshotActions.crop}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('截图的子级'), findsOneWidget);
      final end = find.byKey(
        const ValueKey('toolbar-children-end-${ScreenshotActions.crop}'),
      );
      await tester.ensureVisible(end);
      await drag(tester, 'favorite-${ScreenshotActions.pin}', end);
      expect(
        saved().children[ScreenshotActions.crop]!.last,
        ScreenshotActions.pin,
      );
      expect(saved().shortcutLabel(ScreenshotActions.pin), isNull);
      expect(saved().favorites, isNot(contains(ScreenshotActions.pin)));

      await drag(tester, ScreenshotActions.beautify, end);
      expect(
        saved().children[ScreenshotActions.crop]!.contains(
          ScreenshotActions.beautify,
        ),
        isFalse,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('drag-${ScreenshotActions.scrolling}')),
      );
      await drag(
        tester,
        ScreenshotActions.scrolling,
        find.byKey(const ValueKey('toolbar-slot-1-5')),
      );
      expect(saved().shortcutLabel(ScreenshotActions.scrolling), '⌥6');
      expect(
        saved().children[ScreenshotActions.crop],
        isNot(contains(ScreenshotActions.scrolling)),
      );
    });

    testWidgets('图形子级面板可以隐藏和拖动排序，点击外部收起后保留编辑结果', (tester) async {
      final saved = await pumpEditor(tester, ScreenshotToolbarPreferences());
      final shapes = find.byKey(
        const ValueKey('toolbar-favorite-cell-${ScreenshotActions.rect}'),
      );
      await tester.tap(shapes);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('隐藏圆形纯色填充'));
      await tester.pumpAndSettle();
      expect(saved().hiddenShapes, {ShapeVariant.filledCircle});
      final handle = find.descendant(
        of: find.byKey(const ValueKey(ShapeVariant.rectangle)),
        matching: find.byType(ReorderableDragStartListener),
      );
      final arrow = find.byKey(const ValueKey(ShapeVariant.arrow));
      await tester.timedDrag(
        handle,
        Offset(0, tester.getCenter(arrow).dy - tester.getCenter(handle).dy),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(saved().shapeOrder.take(3), [
        ShapeVariant.circle,
        ShapeVariant.arrow,
        ShapeVariant.rectangle,
      ]);
      await tester.tapAt(const Offset(10, 1100));
      await tester.pumpAndSettle();
      expect(find.text('图形的子级'), findsNothing);
      await tester.tap(shapes);
      await tester.pumpAndSettle();
      expect(find.byTooltip('显示圆形纯色填充'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('箭头')).dy,
        lessThan(tester.getTopLeft(find.text('矩形框')).dy),
      );
    });

    testWidgets('隐藏保留格位与键位；方向键与相邻格交换', (tester) async {
      final saved = await pumpEditor(tester, groupedToolbar());
      await hover(tester, ScreenshotActions.text);
      await tester.tap(
        find.byKey(const ValueKey('visibility-${ScreenshotActions.text}')),
      );
      await tester.pumpAndSettle();
      expect(saved().hidden, {ScreenshotActions.text});
      expect(saved().shortcutLabel(ScreenshotActions.text), '⌘1');

      await tester.tap(
        find.byKey(const ValueKey('drag-${ScreenshotActions.text}')),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(saved().shortcutLabel(ScreenshotActions.text), '⌘2');
      expect(saved().shortcutLabel(ScreenshotActions.brush), '⌘1');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(saved().shortcutLabel(ScreenshotActions.text), '⌥2');
    });

    testWidgets('组头眼睛一次隐藏整组，全部隐藏时一次全部显示；格子按内容宽等分不横向滚动', (tester) async {
      final saved = await pumpEditor(tester, groupedToolbar());
      final column = groupedToolbar().columns[1];
      final ids = column.slots.nonNulls.toSet();
      final first = ids.first;
      final label = groupedToolbar().shortcutLabel(first);
      if (!saved().hidden.contains(first)) {
        await hover(tester, first);
        await tester.tap(find.byKey(ValueKey('visibility-$first')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('toolbar-hide-column-1')));
      await tester.pumpAndSettle();
      expect(saved().hidden.containsAll(ids), isTrue);
      expect(saved().shortcutLabel(first), label);
      await tester.tap(find.byKey(const ValueKey('toolbar-hide-column-1')));
      await tester.pumpAndSettle();
      expect(saved().hidden.intersection(ids), isEmpty);

      final grid = find.byKey(const ValueKey('toolbar-grid'));
      expect(tester.getSize(grid).width, 604);
      expect(
        tester.getSize(find.byKey(const ValueKey('toolbar-favorite-11'))),
        const Size.square(40),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('toolbar-slot-0-0'))).width,
        ScreenshotToolbarEditor.cellWidth,
      );
      tester.view.physicalSize = const Size(400, 1200);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('toolbar-slot-0-0'))).width,
        23,
      );
      expect(
        find.descendant(of: grid, matching: find.byType(Scrollable)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('方向键移动工具与切换组修饰键可自由生效（#144）', (tester) async {
      final base = groupedToolbar();
      final customColumns = [
        ToolbarColumn(cmd, [
          ScreenshotActions.text,
          null,
          ...base.columns[0].slots.skip(2),
        ]),
        base.columns[1].withSlot(5, ScreenshotActions.brush),
      ];
      final custom = base.copyWith(columns: customColumns);
      final saved = await pumpEditor(tester, custom);

      await tester.tap(
        find.byKey(const ValueKey('drag-${ScreenshotActions.text}')),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.byType(NativeGlassBanner), findsNothing);
      expect(saved().shortcutLabel(ScreenshotActions.text), '⌘2');

      await tester.tap(find.byKey(const ValueKey('toolbar-modifiers-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, '⌃').last);
      await tester.pumpAndSettle();
      expect(find.byType(NativeGlassBanner), findsNothing);
      expect(saved().columns.first.modifiers, ctrl);
    });

    testWidgets('Enter/Space 展开子级面板、键盘按钮移出与移入子级工作正常（#144）', (tester) async {
      final saved = await pumpEditor(tester, groupedToolbar());

      Focus.of(
        tester.element(
          find.byKey(
            const ValueKey('toolbar-favorite-cell-${ScreenshotActions.crop}'),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      expect(find.text('截图的子级'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('截图的子级'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('截图的子级'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('截图的子级'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(
          const ValueKey('promote-child-${ScreenshotActions.scrolling}'),
        ),
      );
      await tester.tap(
        find.byKey(
          const ValueKey('promote-child-${ScreenshotActions.scrolling}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(saved().shortcutLabel(ScreenshotActions.scrolling), '⌘3');
      expect(
        saved().children[ScreenshotActions.crop],
        isNot(contains(ScreenshotActions.scrolling)),
      );

      await tester.ensureVisible(
        find.byKey(
          const ValueKey('toolbar-add-child-${ScreenshotActions.crop}'),
        ),
      );
      await tester.tap(
        find.byKey(
          const ValueKey('toolbar-add-child-${ScreenshotActions.crop}'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('贴图').last);
      await tester.pumpAndSettle();
      expect(
        saved().children[ScreenshotActions.crop],
        contains(ScreenshotActions.pin),
      );
      expect(saved().shortcutLabel(ScreenshotActions.pin), isNull);
      expect(saved().favorites, isNot(contains(ScreenshotActions.pin)));
    });

    testWidgets('恢复默认空闲时禁用，编辑后需确认且恢复出厂排布（#144）', (tester) async {
      final saved = await pumpEditor(tester, ScreenshotToolbarPreferences());
      TextButton resetButton() => tester.widget<TextButton>(
        find.byKey(const ValueKey('toolbar-reset-default')),
      );
      expect(resetButton().onPressed, isNull);
      await hover(tester, 'favorite-${ScreenshotActions.text}');
      await tester.tap(
        find.byKey(const ValueKey('visibility-${ScreenshotActions.text}')),
      );
      await tester.pumpAndSettle();
      expect(resetButton().onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('toolbar-reset-default')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(saved().hidden, {ScreenshotActions.text});

      await tester.tap(find.byKey(const ValueKey('toolbar-reset-default')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '恢复默认'));
      await tester.pumpAndSettle();
      expect(saved().hidden, isEmpty);
      expect(resetButton().onPressed, isNull);
    });

    testWidgets('可见工具悬停显示 16pt 眼睛命中区，隐藏后移出仍显示', (tester) async {
      await pumpEditor(tester, ScreenshotToolbarPreferences());
      const id = ScreenshotActions.text;
      final eye = find.byKey(const ValueKey('visibility-$id'));
      expect(eye, findsNothing);
      final mouse = await hover(tester, 'favorite-$id');
      expect(tester.getSize(eye), const Size.square(16));
      final cell = find.byKey(const ValueKey('toolbar-favorite-cell-$id'));
      expect(
        tester.getTopRight(eye) - tester.getTopRight(cell),
        const Offset(-2, 2),
      );
      await tester.tap(eye);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(eye, findsOneWidget);
      expect(
        find.descendant(
          of: cell,
          matching: find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity == 0.4,
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      '常用组：表头 1–9、0、-、=，与网格之间拖动为移动且工具只占一个键位，常用之间交换，拖到别处不变，方向键调整顺序（#1）',
      (tester) async {
        final saved = await pumpEditor(tester, groupedToolbar());
        final digits = find.descendant(
          of: find.byKey(const ValueKey('toolbar-digits')),
          matching: find.byType(Text),
        );
        expect(
          [for (final text in tester.widgetList<Text>(digits)) text.data],
          ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-', '='],
        );
        for (final (index, id) in saved().favorites.nonNulls.indexed) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey('toolbar-favorite-$index')),
              matching: find.byKey(ValueKey('toolbar-favorite-cell-$id')),
            ),
            findsOneWidget,
          );
        }

        await drag(
          tester,
          ScreenshotActions.text,
          find.byKey(const ValueKey('toolbar-favorite-5')),
        );
        expect(saved().favorites[5], ScreenshotActions.text);
        expect(saved().shortcutLabel(ScreenshotActions.text), '6');
        expect(saved().shortcutLabel(ScreenshotActions.pin), '⌘1');

        await drag(
          tester,
          'favorite-${ScreenshotActions.text}',
          find.byKey(const ValueKey('toolbar-favorite-0')),
        );
        expect(saved().favorites.first, ScreenshotActions.text);
        expect(saved().favorites[5], ScreenshotActions.crop);

        await drag(
          tester,
          'favorite-${ScreenshotActions.record}',
          find.byKey(const ValueKey('toolbar-slot-1-5')),
        );
        expect(saved().favorites, isNot(contains(ScreenshotActions.record)));
        expect(saved().shortcutLabel(ScreenshotActions.record), '⌥6');
        final afterMove = saved().favorites;

        await drag(
          tester,
          'favorite-${ScreenshotActions.ocrCopy}',
          find.byKey(const ValueKey('toolbar-digits')),
        );
        expect(saved().favorites, afterMove);

        Focus.of(
          tester.element(
            find.byKey(
              const ValueKey('toolbar-favorite-cell-${ScreenshotActions.crop}'),
            ),
          ),
        ).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(
          saved().favorites.indexOf(ScreenshotActions.crop),
          afterMove.indexOf(ScreenshotActions.crop) - 1,
        );
      },
    );
  });
}
