import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/shortcut_keys.dart';
import 'package:transnap/src/common/utils/shortcut_tokens.dart';

void main() {
  test('按 ⌃⌥⇧⌘ 顺序拆分修饰键并附加非空主键', () {
    expect(
      shortcutTokens((
        key: 'KeyA',
        modifiers: ShortcutModifiers.allowed,
        label: 'A',
      )),
      ['⌃', '⌥', '⇧', '⌘', 'A'],
    );
    expect(shortcutTokens((key: 'F1', modifiers: 0, label: 'F1')), ['F1']);
    expect(
      shortcutTokens((
        key: 'KeyA',
        modifiers: ShortcutModifiers.meta,
        label: '',
      )),
      ['⌘'],
    );
    expect(
      shortcutTokens((
        key: 'Digit2',
        modifiers: ShortcutModifiers.shift | ShortcutModifiers.meta,
        label: '@',
      )),
      ['⇧', '⌘', '2'],
    );
    expect(
      shortcutTokens((
        key: 'Digit0',
        modifiers: ShortcutModifiers.shift | ShortcutModifiers.control,
        label: ')',
      )),
      ['⌃', '⇧', '0'],
    );
  });

  test('Windows 上修饰键按 Ctrl、Alt、Shift、Win 显示，校验说明用同一组名称', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(
      shortcutTokens((
        key: 'KeyA',
        modifiers: ShortcutModifiers.allowed,
        label: 'A',
      )),
      ['Ctrl', 'Alt', 'Shift', 'Win', 'A'],
    );
    expect(ShortcutKeys.invalidMessage, contains('Ctrl、Alt 或 Win'));
  });

  test('修饰键名称与位互转：按 control、alt、shift、meta 顺序输出，未知名称报错', () {
    expect(
      ShortcutModifiers.encode(
        ShortcutModifiers.meta | ShortcutModifiers.control,
      ),
      ['control', 'meta'],
    );
    expect(ShortcutModifiers.encode(0), isEmpty);
    expect(
      ShortcutModifiers.parse(['meta', 'shift']),
      ShortcutModifiers.meta | ShortcutModifiers.shift,
    );
    expect(
      () => ShortcutModifiers.parse(['command']),
      throwsA(isA<TypeError>()),
    );
    expect(ShortcutKeys.parse(null), isNull);
    const Shortcut shortcut = (
      key: 'KeyS',
      modifiers: ShortcutModifiers.control | ShortcutModifiers.alt,
      label: 'S',
    );
    expect(ShortcutKeys.parse(ShortcutKeys.encode(shortcut)), shortcut);
  });
}
