import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/screenshot/toolbar_grid.dart';
import 'package:transnap/src/common/preferences/screenshot_toolbar_edits.dart';
import 'package:transnap/src/common/preferences/screenshot_toolbar_preferences.dart';

List<String?> row(List<String?> ids) => [
  for (var slot = 0; slot < ToolbarGrid.slots; slot++)
    ids.elementAtOrNull(slot),
];

ScreenshotToolbarPreferences grid({
  Map<String, List<String>> children = const {},
  List<String> favorites = const [],
  Set<String> hidden = const {},
}) => ScreenshotToolbarPreferences(
  columns: [
    ToolbarColumn(ToolbarModifiers.allowed[0], row(['a', 'b'])),
    ToolbarColumn(ToolbarModifiers.allowed[1], row(['p'])),
  ],
  children: children,
  favorites: favorites,
  hidden: hidden,
);

void main() {
  test('格位之间互换占用项，拖到自身所在格位视为无变化', () {
    final value = grid();
    final swapped = ToolbarEdits.placeInSlot(value, 'a', (column: 0, slot: 1))!;
    expect(swapped.columns[0].slots.take(2), ['b', 'a']);
    expect(ToolbarEdits.placeInSlot(value, 'a', (column: 0, slot: 0)), isNull);
  });

  test('子级拖到有父级身份的格位被拒绝，拖到空格位后父级子列表为空时移除该父级', () {
    final value = grid(
      children: {
        'p': ['c'],
      },
    );
    expect(ToolbarEdits.placeInSlot(value, 'c', (column: 1, slot: 0)), isNull);
    final promoted = ToolbarEdits.placeInSlot(value, 'c', (
      column: 0,
      slot: 2,
    ))!;
    expect(promoted.children.containsKey('p'), isFalse);
    expect(promoted.columns[0].slots[2], 'c');
  });

  test('同一父级内向后移动子级时插入位置扣除自身原位置', () {
    final value = grid(
      children: {
        'p': ['c', 'd', 'e'],
      },
    );
    final moved = ToolbarEdits.placeAsChild(value, 'c', 'p', 2)!;
    expect(moved.children['p'], ['d', 'c', 'e']);
    expect(ToolbarEdits.placeAsChild(value, 'p', 'p', 0), isNull);
  });

  test('有子级的项不能成为其他项的子级', () {
    final value = grid(
      children: {
        'p': ['c'],
      },
    );
    expect(ToolbarEdits.placeAsChild(value, 'p', 'a', 0), isNull);
    expect(ToolbarEdits.appendChild(value, 'b', 'p')!.children['p'], [
      'c',
      'b',
    ]);
  });

  test('常用组：子级拖到已占用位置被拒绝，拖到空位追加到末尾', () {
    final value = grid(
      children: {
        'p': ['c'],
      },
      favorites: ['f'],
    );
    expect(ToolbarEdits.placeFavorite(value, 'c', 0), isNull);
    final added = ToolbarEdits.placeFavorite(value, 'c', 3)!;
    expect(added.favorites, ['f', 'c']);
    expect(added.children.containsKey('p'), isFalse);
    expect(ToolbarEdits.moveFavorite(value, 'f', 1), isNull);
  });

  test('首个可用格位跳过被全局快捷键占用的空格位', () {
    final value = grid();
    final reserved = {(modifiers: ToolbarModifiers.allowed[0], digit: 3): '截图'};
    expect(ToolbarEdits.firstAvailableSlot(value, reserved), (
      column: 0,
      slot: 3,
    ));
  });

  test('方向键越过网格边界时没有目标格位', () {
    final value = grid();
    expect(ToolbarEdits.keyTarget(value, 'a', -1, 0), isNull);
    expect(ToolbarEdits.keyTarget(value, 'a', 0, -1), isNull);
    expect(ToolbarEdits.keyTarget(value, 'a', 1, 0), (column: 1, slot: 0));
  });

  test('切换修饰键与全局快捷键冲突时返回占用者，只检查已放置按钮的格位', () {
    final value = grid();
    final modifiers = ToolbarModifiers.allowed[2];
    expect(
      ToolbarEdits.modifiersConflict(value, 1, modifiers, {
        (modifiers: modifiers, digit: 2): '翻译',
      }),
      isNull,
    );
    expect(
      ToolbarEdits.modifiersConflict(value, 1, modifiers, {
        (modifiers: modifiers, digit: 1): '翻译',
      }),
      '翻译',
    );
  });

  test('整列全部隐藏时切换为显示，部分隐藏时切换为全部隐藏；空列不算隐藏', () {
    final partial = grid(hidden: {'a'});
    final hidden = ToolbarEdits.toggleColumnVisible(
      partial,
      partial.columns[0],
    );
    expect(hidden.hidden, {'a', 'b'});
    expect(
      ToolbarEdits.toggleColumnVisible(hidden, hidden.columns[0]).hidden,
      isEmpty,
    );
    expect(
      ToolbarEdits.columnHidden(
        partial,
        ToolbarColumn(ToolbarModifiers.allowed[0], row([])),
      ),
      isFalse,
    );
  });

  test('移动列超出范围或原地时无变化，新增列使用第一个未用的修饰键', () {
    final value = grid();
    expect(ToolbarEdits.moveColumn(value, 0, 2), isNull);
    expect(ToolbarEdits.moveColumn(value, 1, 1), isNull);
    expect(
      ToolbarEdits.addColumn(value).columns.last.modifiers,
      ToolbarModifiers.allowed[2],
    );
    expect(ToolbarEdits.isDefault(value), isFalse);
    expect(ToolbarEdits.isDefault(ScreenshotToolbarPreferences()), isTrue);
  });
}
