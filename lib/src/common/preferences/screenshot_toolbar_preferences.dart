import '../constants/protocol/preference_keys.dart';
import '../constants/screenshot/screenshot_actions.dart';
import '../constants/protocol/shortcut_keys.dart';
import '../constants/screenshot/toolbar_grid.dart';

class ToolbarColumn {
  ToolbarColumn(this.modifiers, List<String?> slots)
    : slots = List.unmodifiable(slots);

  final int modifiers;
  final List<String?> slots;

  factory ToolbarColumn.fromMap(Map<Object?, Object?> map) =>
      ToolbarColumn(ShortcutModifiers.parse(map['modifiers'] as List), [
        for (final slot in (map['slots'] as List).cast<String>())
          slot.isEmpty ? null : slot,
      ]);

  Map<String, Object> toMap() => {
    'modifiers': ShortcutModifiers.encode(modifiers),
    'slots': [for (final slot in slots) slot ?? ''],
  };

  factory ToolbarColumn.unused(List<ToolbarColumn> columns, {String? first}) {
    final used = {for (final column in columns) column.modifiers};
    return ToolbarColumn(
      ToolbarModifiers.requiresAssignment
          ? 0
          : ToolbarModifiers.allowed.firstWhere(
              (value) => !used.contains(value),
            ),
      [first, ...List<String?>.filled(ToolbarGrid.slots - 1, null)],
    );
  }

  ToolbarColumn withSlot(int index, String? id) =>
      ToolbarColumn(modifiers, [...slots]..[index] = id);
}

class ScreenshotToolbarPreferences {
  ScreenshotToolbarPreferences({
    List<ToolbarColumn>? columns,
    Map<String, List<String>>? children,
    Set<String>? hidden,
    List<String>? favorites,
  }) : columns = List.unmodifiable(columns ?? _defaultColumns),
       favorites = List.unmodifiable(
         favorites ?? ScreenshotActions.defaultFavorites,
       ),
       children = Map.unmodifiable({
         for (final entry
             in (children ?? ScreenshotActions.defaultChildren).entries)
           if (entry.value.isNotEmpty)
             entry.key: List<String>.unmodifiable(entry.value),
       }),
       hidden = Set.unmodifiable(hidden ?? const {});

  static List<ToolbarColumn> get _defaultColumns => [
    for (final (index, modifiers) in ToolbarGrid.defaultModifiers.indexed)
      ToolbarColumn(modifiers, [
        for (var slot = 0; slot < ToolbarGrid.slots; slot++)
          ScreenshotActions.defaultGroups[index].elementAtOrNull(slot),
      ]),
  ];

  final List<ToolbarColumn> columns;

  final Map<String, List<String>> children;

  final Set<String> hidden;

  final List<String> favorites;

  List<String> get topLevel => [
    ...favorites,
    for (final column in columns) ...column.slots.whereType<String>(),
  ];

  String? parentOf(String id) {
    for (final entry in children.entries) {
      if (entry.value.contains(id)) return entry.key;
    }
    return null;
  }

  String? shortcutLabel(String id) {
    final favorite = favorites.indexOf(id);
    if (favorite >= 0) return '${favorite + 1}';
    for (final column in columns) {
      final index = column.slots.indexOf(id);
      if (index >= 0) {
        return column.modifiers == 0
            ? null
            : ToolbarModifiers.shortcutLabel(column.modifiers, index + 1);
      }
    }
    return null;
  }

  String? actionAt(int modifiers, int digit) {
    if (modifiers == 0) return favorites.elementAtOrNull(digit - 1);
    final column = columns.where((c) => c.modifiers == modifiers).firstOrNull;
    return column?.slots[digit - 1];
  }

  ScreenshotToolbarPreferences copyWith({
    List<ToolbarColumn>? columns,
    Map<String, List<String>>? children,
    Set<String>? hidden,
    List<String>? favorites,
  }) => ScreenshotToolbarPreferences(
    columns: columns ?? this.columns,
    children: children ?? this.children,
    hidden: hidden ?? this.hidden,
    favorites: favorites ?? this.favorites,
  );

  factory ScreenshotToolbarPreferences.fromMap(Map<Object?, Object?> map) {
    final stored = map[PreferenceKeys.screenshotToolbarColumns] as List?;
    if (stored == null) return ScreenshotToolbarPreferences()..validate();
    final columns = [
      for (final item in stored)
        ToolbarColumn.fromMap(Map<Object?, Object?>.from(item as Map)),
    ];
    final children = {
      for (final entry
          in ((map[PreferenceKeys.screenshotToolbarChildren] as Map?) ?? {})
              .entries)
        entry.key as String: (entry.value as List).cast<String>().toList(),
    };
    final favorites = (map[PreferenceKeys.screenshotToolbarFavorites] as List?)
        ?.cast<String>()
        .toList();
    final placed = {
      ...?favorites,
      for (final column in columns) ...column.slots.whereType<String>(),
      for (final list in children.values) ...list,
    };
    for (final id in ScreenshotActions.composable.keys) {
      if (placed.contains(id)) continue;
      final parent = ScreenshotActions.defaultChildren.entries
          .where((entry) => entry.value.contains(id))
          .map((entry) => entry.key)
          .firstOrNull;
      final topLevel = {
        ...?favorites,
        for (final column in columns) ...column.slots.whereType<String>(),
      };
      if (parent != null && topLevel.contains(parent)) {
        (children[parent] ??= []).add(id);
      } else {
        _placeInFirstEmpty(columns, id);
      }
      placed.add(id);
    }
    final result = ScreenshotToolbarPreferences(
      columns: columns,
      children: children,
      hidden: (map[PreferenceKeys.screenshotToolbarHidden] as List?)
          ?.cast<String>()
          .toSet(),
      favorites: favorites ?? const [],
    );
    result.validate();
    return result;
  }

  static void _placeInFirstEmpty(List<ToolbarColumn> columns, String id) {
    for (final (index, column) in columns.indexed) {
      final empty = column.slots.indexOf(null);
      if (empty >= 0) {
        columns[index] = column.withSlot(empty, id);
        return;
      }
    }
    columns.add(ToolbarColumn.unused(columns, first: id));
  }

  Map<String, Object> toMap() => {
    PreferenceKeys.screenshotToolbarHidden: hidden.toList(),
    PreferenceKeys.screenshotToolbarColumns: [
      for (final column in columns) column.toMap(),
    ],
    PreferenceKeys.screenshotToolbarChildren: children,
    PreferenceKeys.screenshotToolbarFavorites: favorites,
  };

  void validate() {
    if (columns.isEmpty || columns.length > ToolbarGrid.maxColumns) {
      throw const FormatException('工具栏需要 1 到 8 列。');
    }
    final modifiers = [
      for (final column in columns)
        if (column.modifiers != 0 || !ToolbarModifiers.requiresAssignment)
          column.modifiers,
    ];
    if (modifiers.any((value) => !ToolbarModifiers.allowed.contains(value))) {
      throw FormatException(
        ToolbarModifiers.requiresAssignment
            ? '每组的组合键只允许 Ctrl、Alt、Shift 和 Win。'
            : '每组的组合键必须是 ⌘、⌥、⌃ 的组合，不能无修饰或含 ⇧。',
      );
    }
    if (modifiers.toSet().length != modifiers.length) {
      throw const FormatException('每一列的组合键不能重复。');
    }
    if (columns.any((column) => column.slots.length != ToolbarGrid.slots)) {
      throw const FormatException('每一列必须正好有 6 格。');
    }
    final topLevel = this.topLevel;
    final all = [...topLevel, for (final list in children.values) ...list];
    if (all.length != ScreenshotActions.composable.length ||
        all.toSet().length != all.length ||
        all.any((id) => !ScreenshotActions.composable.containsKey(id))) {
      throw const FormatException('工具栏必须包含每个功能且不能重复。');
    }
    for (final parent in children.keys) {
      if (!topLevel.contains(parent) ||
          !ScreenshotActions.composable[parent]!.hostsChildren) {
        throw const FormatException('只有一级的工具可以包含子级。');
      }
    }
    if (hidden.any((id) => !ScreenshotActions.composable.containsKey(id))) {
      throw const FormatException('只能隐藏可拼接的截图功能。');
    }
    if (favorites.length > ToolbarGrid.slots) {
      throw const FormatException('常用工具最多 6 个。');
    }
  }
}
