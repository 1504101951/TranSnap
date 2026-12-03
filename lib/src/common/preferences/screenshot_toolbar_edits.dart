import '../constants/screenshot/toolbar_grid.dart';
import 'screenshot_toolbar_preferences.dart';

typedef ToolbarSlotRef = ({int column, int slot});

typedef ToolbarReservedSlots = Map<({int modifiers, int digit}), String>;

abstract final class ToolbarEdits {
  static ToolbarSlotRef? slotOf(ScreenshotToolbarPreferences value, String id) {
    for (final (column, entry) in value.columns.indexed) {
      final slot = entry.slots.indexOf(id);
      if (slot >= 0) return (column: column, slot: slot);
    }
    return null;
  }

  static bool canBeChild(ScreenshotToolbarPreferences value, String id) =>
      (value.children[id] ?? const []).isEmpty;

  static Map<String, List<String>> _childrenCopy(
    ScreenshotToolbarPreferences value,
  ) => {
    for (final entry in value.children.entries) entry.key: [...entry.value],
  };

  static ScreenshotToolbarPreferences? placeInSlot(
    ScreenshotToolbarPreferences value,
    String id,
    ToolbarSlotRef target,
  ) {
    final columns = [...value.columns];
    final children = _childrenCopy(value);
    final favorites = [...value.favorites];
    final occupant = columns[target.column].slots[target.slot];
    if (occupant == id) return null;
    final from = slotOf(value, id);
    final parent = value.parentOf(id);
    final favorite = favorites.indexOf(id);
    if (from != null) {
      columns[from.column] = columns[from.column].withSlot(from.slot, occupant);
    } else if (favorite >= 0) {
      if (occupant == null) {
        favorites.removeAt(favorite);
      } else {
        favorites[favorite] = occupant;
      }
    } else {
      final siblings = children[parent]!;
      final index = siblings.indexOf(id);
      siblings.removeAt(index);
      if (occupant != null) {
        if (occupant == parent || !canBeChild(value, occupant)) return null;
        siblings.insert(index, occupant);
      }
      if (siblings.isEmpty) children.remove(parent);
    }
    columns[target.column] = columns[target.column].withSlot(target.slot, id);
    return value.copyWith(
      columns: columns,
      children: children,
      favorites: favorites,
    );
  }

  static ScreenshotToolbarPreferences? placeAsChild(
    ScreenshotToolbarPreferences value,
    String id,
    String parent,
    int index,
  ) {
    if (id == parent || !canBeChild(value, id)) return null;
    final columns = [...value.columns];
    final children = _childrenCopy(value);
    final favorites = [...value.favorites];
    final from = slotOf(value, id);
    var position = index;
    if (from != null) {
      columns[from.column] = columns[from.column].withSlot(from.slot, null);
    } else if (favorites.contains(id)) {
      favorites.remove(id);
    } else {
      final previousParent = value.parentOf(id);
      final siblings = children[previousParent]!;
      final old = siblings.indexOf(id);
      siblings.removeAt(old);
      if (previousParent == parent && old < position) position -= 1;
      if (siblings.isEmpty) children.remove(previousParent);
    }
    final list = children[parent] ??= [];
    list.insert(position.clamp(0, list.length), id);
    return value.copyWith(
      columns: columns,
      children: children,
      favorites: favorites,
    );
  }

  static ScreenshotToolbarPreferences? appendChild(
    ScreenshotToolbarPreferences value,
    String id,
    String parent,
  ) => placeAsChild(
    value,
    id,
    parent,
    (value.children[parent] ?? const []).length,
  );

  static ToolbarSlotRef? keyTarget(
    ScreenshotToolbarPreferences value,
    String id,
    int dColumn,
    int dSlot,
  ) {
    final from = slotOf(value, id)!;
    final column = from.column + dColumn;
    final slot = from.slot + dSlot;
    if (column < 0 ||
        column >= value.columns.length ||
        slot < 0 ||
        slot >= ToolbarGrid.slots) {
      return null;
    }
    return (column: column, slot: slot);
  }

  static ({int modifiers, int digit}) shortcutOf(
    ScreenshotToolbarPreferences value,
    ToolbarSlotRef slot,
  ) => (modifiers: value.columns[slot.column].modifiers, digit: slot.slot + 1);

  static ScreenshotToolbarPreferences? shiftChild(
    ScreenshotToolbarPreferences value,
    String id,
    int delta,
  ) {
    final parent = value.parentOf(id)!;
    final siblings = [...value.children[parent]!];
    final index = siblings.indexOf(id) + delta;
    if (index < 0 || index >= siblings.length) return null;
    siblings
      ..remove(id)
      ..insert(index, id);
    return value.copyWith(children: _childrenCopy(value)..[parent] = siblings);
  }

  static ToolbarSlotRef? firstAvailableSlot(
    ScreenshotToolbarPreferences value,
    ToolbarReservedSlots reserved,
  ) {
    for (final (columnIndex, column) in value.columns.indexed) {
      for (var slot = 0; slot < ToolbarGrid.slots; slot++) {
        final key = (modifiers: column.modifiers, digit: slot + 1);
        if (column.slots[slot] == null && !reserved.containsKey(key)) {
          return (column: columnIndex, slot: slot);
        }
      }
    }
    return null;
  }

  static bool isDefault(ScreenshotToolbarPreferences value) {
    final defaults = ScreenshotToolbarPreferences();
    if (value.columns.length != defaults.columns.length) return false;
    for (var i = 0; i < value.columns.length; i++) {
      final current = value.columns[i];
      final baseline = defaults.columns[i];
      if (current.modifiers != baseline.modifiers) return false;
      for (var s = 0; s < ToolbarGrid.slots; s++) {
        if (current.slots[s] != baseline.slots[s]) return false;
      }
    }
    if (value.children.length != defaults.children.length) return false;
    for (final entry in defaults.children.entries) {
      final currentList = value.children[entry.key];
      if (currentList == null || currentList.length != entry.value.length) {
        return false;
      }
      for (var i = 0; i < entry.value.length; i++) {
        if (currentList[i] != entry.value[i]) return false;
      }
    }
    return value.hidden.length == defaults.hidden.length &&
        value.hidden.containsAll(defaults.hidden) &&
        value.favorites.length == defaults.favorites.length &&
        [
          for (var i = 0; i < defaults.favorites.length; i++)
            value.favorites[i] == defaults.favorites[i],
        ].every((same) => same);
  }

  static String? defaultsConflict(ToolbarReservedSlots reserved) {
    for (final column in ScreenshotToolbarPreferences().columns) {
      for (var slot = 0; slot < ToolbarGrid.slots; slot++) {
        if (column.slots[slot] == null) continue;
        final owner = reserved[(modifiers: column.modifiers, digit: slot + 1)];
        if (owner != null) return owner;
      }
    }
    return null;
  }

  static ScreenshotToolbarPreferences? placeFavorite(
    ScreenshotToolbarPreferences value,
    String id,
    int index,
  ) {
    final favorites = [...value.favorites];
    final columns = [...value.columns];
    final children = _childrenCopy(value);
    final occupant = favorites.elementAtOrNull(index);
    if (occupant == id) return null;
    final from = favorites.indexOf(id);
    final slot = slotOf(value, id);
    final parent = value.parentOf(id);
    if (from >= 0) {
      if (occupant == null) {
        favorites
          ..removeAt(from)
          ..add(id);
      } else {
        favorites[from] = occupant;
        favorites[index] = id;
      }
      return value.copyWith(favorites: favorites);
    }
    if (slot != null) {
      columns[slot.column] = columns[slot.column].withSlot(slot.slot, occupant);
    } else if (parent != null) {
      if (occupant != null) return null;
      final siblings = children[parent]!..remove(id);
      if (siblings.isEmpty) children.remove(parent);
    }
    if (occupant == null) {
      favorites.add(id);
    } else {
      favorites[index] = id;
    }
    return value.copyWith(
      columns: columns,
      children: children,
      favorites: favorites,
    );
  }

  static ScreenshotToolbarPreferences? moveFavorite(
    ScreenshotToolbarPreferences value,
    String id,
    int delta,
  ) {
    final index = value.favorites.indexOf(id) + delta;
    if (index < 0 || index >= value.favorites.length) return null;
    return placeFavorite(value, id, index);
  }

  static ScreenshotToolbarPreferences addColumn(
    ScreenshotToolbarPreferences value,
  ) {
    final used = {for (final column in value.columns) column.modifiers};
    final modifiers = ToolbarModifiers.allowed.firstWhere(
      (candidate) => !used.contains(candidate),
    );
    return value.copyWith(
      columns: [
        ...value.columns,
        ToolbarColumn(modifiers, List<String?>.filled(ToolbarGrid.slots, null)),
      ],
    );
  }

  static ScreenshotToolbarPreferences? moveColumn(
    ScreenshotToolbarPreferences value,
    int from,
    int to,
  ) {
    if (from == to || to < 0 || to >= value.columns.length) return null;
    final columns = [...value.columns];
    columns.insert(to, columns.removeAt(from));
    return value.copyWith(columns: columns);
  }

  static ScreenshotToolbarPreferences removeColumn(
    ScreenshotToolbarPreferences value,
    int column,
  ) => value.copyWith(columns: [...value.columns]..removeAt(column));

  static String? modifiersConflict(
    ScreenshotToolbarPreferences value,
    int column,
    int modifiers,
    ToolbarReservedSlots reserved,
  ) {
    for (var slot = 0; slot < ToolbarGrid.slots; slot++) {
      if (value.columns[column].slots[slot] == null) continue;
      final owner = reserved[(modifiers: modifiers, digit: slot + 1)];
      if (owner != null) return owner;
    }
    return null;
  }

  static ScreenshotToolbarPreferences withModifiers(
    ScreenshotToolbarPreferences value,
    int column,
    int modifiers,
  ) {
    final columns = [...value.columns];
    columns[column] = ToolbarColumn(modifiers, columns[column].slots);
    return value.copyWith(columns: columns);
  }

  static ScreenshotToolbarPreferences toggleVisible(
    ScreenshotToolbarPreferences value,
    String id,
  ) => value.copyWith(
    hidden: value.hidden.contains(id)
        ? ({...value.hidden}..remove(id))
        : {...value.hidden, id},
  );

  static bool columnHidden(
    ScreenshotToolbarPreferences value,
    ToolbarColumn column,
  ) {
    final ids = column.slots.nonNulls;
    return ids.isNotEmpty && ids.every(value.hidden.contains);
  }

  static ScreenshotToolbarPreferences toggleColumnVisible(
    ScreenshotToolbarPreferences value,
    ToolbarColumn column,
  ) {
    final ids = column.slots.nonNulls.toSet();
    return value.copyWith(
      hidden: columnHidden(value, column)
          ? value.hidden.difference(ids)
          : {...value.hidden, ...ids},
    );
  }
}
