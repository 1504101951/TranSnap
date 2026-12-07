import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/shortcut_keys.dart';
import 'package:transnap/src/common/widgets/glass/native_glass.dart';
import 'package:transnap/src/common/widgets/motion/app_motion.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(
    theme: NativeGlassTheme.data(Brightness.light),
    home: Scaffold(body: Center(child: child)),
  );

  testWidgets('GlassCard 正确应用自定义圆角、内边距与边框样式', (tester) async {
    await tester.pumpWidget(
      wrap(
        const GlassCard(
          radius: 18,
          padding: EdgeInsets.all(20),
          borderColor: Colors.red,
          borderWidth: 2,
          child: Text('卡片内容'),
        ),
      ),
    );

    expect(find.text('卡片内容'), findsOneWidget);
    final box = tester.widget<DecoratedBox>(
      find.ancestor(
        of: find.text('卡片内容'),
        matching: find.byType(DecoratedBox),
      ).first,
    );
    final decoration = box.decoration as ShapeDecoration;
    final shape = decoration.shape as RoundedSuperellipseBorder;
    expect(shape.borderRadius, BorderRadius.circular(18));
    expect(shape.side.color, Colors.red);
    expect(shape.side.width, 2);

    final padding = tester.widget<Padding>(
      find.ancestor(
        of: find.text('卡片内容'),
        matching: find.byType(Padding),
      ).first,
    );
    expect(padding.padding, const EdgeInsets.all(20));
  });

  testWidgets('GlassButton 三种变体分别渲染对应底层按钮并支持点击、禁用与忙碌环状态', (
    tester,
  ) async {
    var primaryTaps = 0;
    var secondaryTaps = 0;
    var textTaps = 0;

    await tester.pumpWidget(
      wrap(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassButton.primary(
              buttonKey: const ValueKey('btn-primary'),
              onPressed: () => primaryTaps++,
              child: const Text('主按钮'),
            ),
            GlassButton.secondary(
              buttonKey: const ValueKey('btn-secondary'),
              busy: true,
              onPressed: () => secondaryTaps++,
              child: const Text('次按钮'),
            ),
            GlassButton.text(
              buttonKey: const ValueKey('btn-text'),
              onPressed: null,
              child: const Text('禁用文本按钮'),
            ),
            GlassButton.text(
              buttonKey: const ValueKey('btn-text-enabled'),
              onPressed: () => textTaps++,
              child: const Text('文本按钮'),
            ),
          ],
        ),
      ),
    );

    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.byType(OutlinedButton), findsOneWidget);
    expect(find.byType(TextButton), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('btn-primary')));
    await tester.tap(find.byKey(const ValueKey('btn-secondary')));
    await tester.tap(find.byKey(const ValueKey('btn-text')));
    await tester.tap(find.byKey(const ValueKey('btn-text-enabled')));
    await tester.pump();

    expect(primaryTaps, 1);
    expect(secondaryTaps, 1);
    expect(textTaps, 1);

    final secondaryBusy = tester.widget<BusyRing>(
      find.descendant(
        of: find.ancestor(
          of: find.byKey(const ValueKey('btn-secondary')),
          matching: find.byType(NativeGlassSurface),
        ),
        matching: find.byType(BusyRing),
      ),
    );
    expect(secondaryBusy.active, isTrue);

    final primaryBusy = tester.widget<BusyRing>(
      find.descendant(
        of: find.ancestor(
          of: find.byKey(const ValueKey('btn-primary')),
          matching: find.byType(NativeGlassSurface),
        ),
        matching: find.byType(BusyRing),
      ),
    );
    expect(primaryBusy.active, isFalse);
  });

  testWidgets('ShortcutRecordRow 正确展示快捷键、录制态文案并在禁用时阻止触发录制', (
    tester,
  ) async {
    var recordCalls = 0;

    await tester.pumpWidget(
      wrap(
        ShortcutRecordRow(
          title: '全局翻译快捷键',
          shortcut: (
            key: 'Digit2',
            modifiers: ShortcutModifiers.meta | ShortcutModifiers.shift,
            label: '2',
          ),
          isRecording: false,
          disabled: false,
          onRecord: () => recordCalls++,
        ),
      ),
    );

    expect(find.text('全局翻译快捷键'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('全局翻译快捷键')));
    await tester.pump();
    expect(recordCalls, 1);

    await tester.pumpWidget(
      wrap(
        ShortcutRecordRow(
          title: '全局翻译快捷键',
          shortcut: null,
          isRecording: true,
          disabled: false,
          recordingLabel: '按键录制中…',
          onRecord: () => recordCalls++,
        ),
      ),
    );
    expect(find.text('按键录制中…'), findsOneWidget);

    await tester.pumpWidget(
      wrap(
        ShortcutRecordRow(
          title: '全局翻译快捷键',
          shortcut: null,
          isRecording: false,
          disabled: true,
          onRecord: () => recordCalls++,
        ),
      ),
    );
    expect(find.text('未设置'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('全局翻译快捷键')));
    await tester.pump();
    expect(recordCalls, 1);
  });
}
