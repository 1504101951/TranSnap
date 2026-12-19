import '../constants/protocol/preference_keys.dart';
import '../constants/screenshot/screenshot_actions.dart';
import '../constants/screenshot/screenshot_enums.dart';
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
          ScreenshotActions.composable.containsKey(slot) ? slot : null,
      ]);

  Map<String, Object> toMap() => {
    'modifiers': ShortcutModifiers.encode(modifiers),
    'slots': [for (final slot in slots) slot ?? ''],
  };

  factory ToolbarColumn.unused(List<ToolbarColumn> columns) {
    final used = {for (final column in columns) column.modifiers};
    return ToolbarColumn(
      ToolbarModifiers.requiresAssignment
          ? 0
          : ToolbarModifiers.allowed.firstWhere(
              (value) => !used.contains(value),
            ),
      List.filled(ToolbarGrid.slots, null),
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
    List<String?>? favorites,
    List<ShapeVariant>? shapeOrder,
    Set<ShapeVariant>? hiddenShapes,
  }) : shapeOrder = List.unmodifiable(shapeOrder ?? ShapeVariant.values),
       hiddenShapes = Set.unmodifiable(hiddenShapes ?? const {}),
       columns = List.unmodifiable(columns ?? _defaultColumns),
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
    for (final modifiers in ToolbarGrid.defaultModifiers)
      ToolbarColumn(modifiers, List.filled(ToolbarGrid.slots, null)),
  ];

  final List<ToolbarColumn> columns;

  final Map<String, List<String>> children;

  final Set<String> hidden;

  final List<String?> favorites;
  final List<ShapeVariant> shapeOrder;
  final Set<ShapeVariant> hiddenShapes;

  List<ShapeVariant> get visibleShapes =>
      shapeOrder.where((mode) => !hiddenShapes.contains(mode)).toList();

  ShapeVariant availableShape(ShapeVariant current) =>
      hiddenShapes.contains(current) ? visibleShapes.first : current;

  List<String> get topLevel => [
    ...favorites.nonNulls,
    for (final column in columns) ...column.slots.whereType<String>(),
  ];

  String? parentOf(String id) {
    for (final entry in children.entries) {
      if (entry.value.contains(id)) return entry.key;
    }
    return null;
  }

  String? shortcutLabel(String id, {bool includeModifiers = true}) {
    final favorite = favorites.indexOf(id);
    if (favorite >= 0) return ToolbarGrid.keys[favorite].label;
    for (final column in columns) {
      final index = column.slots.indexOf(id);
      if (index >= 0) {
        if (column.modifiers == 0) return null;
        return includeModifiers
            ? ToolbarModifiers.shortcutLabel(column.modifiers, index + 1)
            : ToolbarGrid.keys[index].label;
      }
    }
    return null;
  }

  String? actionAt(int modifiers, int digit) {
    if (modifiers == 0) return favorites[digit - 1];
    final column = columns.where((c) => c.modifiers == modifiers).firstOrNull;
    return column?.slots[digit - 1];
  }

  ScreenshotToolbarPreferences copyWith({
    List<ToolbarColumn>? columns,
    Map<String, List<String>>? children,
    Set<String>? hidden,
    List<String?>? favorites,
    List<ShapeVariant>? shapeOrder,
    Set<ShapeVariant>? hiddenShapes,
  }) => ScreenshotToolbarPreferences(
    columns: columns ?? this.columns,
    children: children ?? this.children,
    hidden: hidden ?? this.hidden,
    favorites: favorites ?? this.favorites,
    shapeOrder: shapeOrder ?? this.shapeOrder,
    hiddenShapes: hiddenShapes ?? this.hiddenShapes,
  );

  factory ScreenshotToolbarPreferences.fromMap(Map<Object?, Object?> map) {
    final stored = map[PreferenceKeys.screenshotToolbarColumns] as List?;
    final shapes = map[PreferenceKeys.screenshotShapeModes] as List?;
    final order = shapes
        ?.map((item) => ShapeVariant.values.byName(item['mode'] as String))
        .toList();
    final hiddenShapes = {
      for (final item in shapes ?? const [])
        if (item['visible'] == false)
          ShapeVariant.values.byName(item['mode'] as String),
    };
    final favorites = map[PreferenceKeys.screenshotToolbarFavorites] as List?;
    if (stored == null ||
        stored.isEmpty ||
        favorites?.length != ToolbarGrid.slots ||
        stored.any(
          (item) => (item['slots'] as List?)?.length != ToolbarGrid.slots,
        )) {
      return ScreenshotToolbarPreferences(
        shapeOrder: order,
        hiddenShapes: hiddenShapes,
      )..validate();
    }
    final registered = ScreenshotActions.composable;
    return ScreenshotToolbarPreferences(
      columns: [
        for (final item in stored)
          ToolbarColumn.fromMap(Map<Object?, Object?>.from(item as Map)),
      ],
      children: {
        for (final entry
            in ((map[PreferenceKeys.screenshotToolbarChildren] as Map?) ?? {})
                .entries)
          if (registered.containsKey(entry.key))
            entry.key as String: (entry.value as List)
                .cast<String>()
                .where(registered.containsKey)
                .toList(),
      },
      shapeOrder: order,
      hiddenShapes: hiddenShapes,
      hidden: (map[PreferenceKeys.screenshotToolbarHidden] as List?)
          ?.cast<String>()
          .where(registered.containsKey)
          .toSet(),
      favorites: [
        for (final id in favorites!.cast<String>())
          registered.containsKey(id) ? id : null,
      ],
    ).withMissingActions()..validate();
  }

  ScreenshotToolbarPreferences withMissingActions() {
    final missing = ScreenshotActions.composable.keys.toSet()
      ..removeAll(topLevel)
      ..removeAll(this.children.values.expand((ids) => ids));
    if (missing.isEmpty) return this;

    final favorites = [...this.favorites];
    final columns = [...this.columns];
    final children = {...this.children};
    for (final id in missing) {
      final favorite = favorites.indexOf(null);
      if (favorite >= 0) {
        favorites[favorite] = id;
        continue;
      }
      final index = columns.indexWhere((column) => column.slots.contains(null));
      if (index >= 0) {
        final column = columns[index];
        columns[index] = column.withSlot(column.slots.indexOf(null), id);
        continue;
      }
      if (ToolbarGrid.canAddColumn(columns.length)) {
        columns.add(ToolbarColumn.unused(columns).withSlot(0, id));
        continue;
      }
      final parent = favorites.nonNulls
          .followedBy(columns.expand((column) => column.slots.nonNulls))
          .where(
            (tool) => ScreenshotActions.composable[tool]?.hostsChildren == true,
          )
          .firstOrNull;
      if (parent == null) break;
      children[parent] = [...?children[parent], id];
    }
    return copyWith(favorites: favorites, columns: columns, children: children);
  }

  Map<String, Object> toMap() => {
    PreferenceKeys.screenshotToolbarHidden: hidden.toList(),
    PreferenceKeys.screenshotToolbarColumns: [
      for (final column in columns) column.toMap(),
    ],
    PreferenceKeys.screenshotToolbarChildren: children,
    PreferenceKeys.screenshotToolbarFavorites: [
      for (final id in favorites) id ?? '',
    ],
    PreferenceKeys.screenshotShapeModes: [
      for (final mode in shapeOrder)
        {'mode': mode.name, 'visible': !hiddenShapes.contains(mode)},
    ],
  };

  void validate() {
    if (shapeOrder.length != ShapeVariant.values.length ||
        shapeOrder.toSet().length != shapeOrder.length ||
        visibleShapes.isEmpty) {
      throw const FormatException('图形模式必须各有一项且至少显示一种。');
    }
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
    if (favorites.length != ToolbarGrid.slots ||
        columns.any((column) => column.slots.length != ToolbarGrid.slots)) {
      throw FormatException('每组必须正好有 ${ToolbarGrid.slots} 格。');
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
  }
}
