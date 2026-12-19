import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../common/widgets/icon/line_icon.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/screenshot/screenshot_actions.dart';
import '../../common/constants/screenshot/toolbar_grid.dart';
import '../../common/widgets/feedback/app_tooltip.dart';
import '../../common/widgets/glass/glass_icon_button.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../../common/preferences/screenshot_toolbar_edits.dart';
import '../../common/preferences/screenshot_toolbar_preferences.dart';
import '../../common/constants/style/app_colors.dart';

class ScreenshotToolbarEditor extends StatefulWidget {
  const ScreenshotToolbarEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.systemSlots = const {},
    this.globalSlots = const {},
  });
  final ScreenshotToolbarPreferences value;
  final ValueChanged<ScreenshotToolbarPreferences> onChanged;

  final Set<ToolbarShortcut> systemSlots;
  final Map<ToolbarShortcut, String> globalSlots;

  static const cellWidth = 40.0;
  static const cellHeight = 40.0;
  static const headerHeight = 64.0;
  static const cellGap = 4.0;
  static const headerWidth = 72.0;
  static const headerGap = 8.0;
  static const rowGap = 8.0;
  static final gridWidth =
      headerWidth +
      headerGap +
      ToolbarGrid.slots * cellWidth +
      (ToolbarGrid.slots - 1) * cellGap;

  static const headerRowHeight = 20.0;
  static const labelFont = 11.0;
  static const noteFont = 11.0;
  static const eyeIcon = 12.0;
  static const eyeHit = 16.0;

  static const childRowHeight = 40.0;

  static Color conflictColor(BuildContext context) =>
      AppColors.shortcutConflict;

  static const hairline = 0.5;
  static const cellRadius = 9.0;

  static ({Color fill, Color line}) cellColors(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return (fill: AppColors.face(dark), line: AppColors.hairline(dark));
  }

  static const draggingOpacity = 0.6;
  static const targetBorder = 2.0;

  @override
  State<ScreenshotToolbarEditor> createState() =>
      _ScreenshotToolbarEditorState();
}

class _ScreenshotToolbarEditorState extends State<ScreenshotToolbarEditor> {
  late ScreenshotToolbarPreferences _value = widget.value;
  String? _error;

  String? _selected;
  String? _hovered;

  final Map<String, FocusNode> _handles = {};

  final Map<int, FocusNode> _columnHandles = {};

  @override
  void dispose() {
    for (final node in [..._handles.values, ..._columnHandles.values]) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ScreenshotToolbarEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _value = widget.value;
  }

  void _submit(ScreenshotToolbarPreferences next) {
    try {
      next.validate();
      setState(() {
        _value = next;
        _error = null;
      });
      widget.onChanged(next);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  void _focusLater(String id) => WidgetsBinding.instance.addPostFrameCallback(
    (_) => _handles[id]?.requestFocus(),
  );

  void _moveByKey(String id, int dColumn, int dSlot) {
    final target = ToolbarEdits.keyTarget(_value, id, dColumn, dSlot);
    if (target == null) return;
    final next = ToolbarEdits.placeInSlot(_value, id, target);
    if (next == null) return;
    _submit(next);
    _focusLater(id);
  }

  void _shiftChild(String id, int delta) {
    final next = ToolbarEdits.shiftChild(_value, id, delta);
    if (next == null) return;
    _submit(next);
    _focusLater(id);
  }

  void _promoteChild(String id) {
    final target = ToolbarEdits.firstAvailableSlot(_value);
    if (target == null) {
      setState(() => _error = '当前网格没有可用的空格位，请先添加组或腾出格位。');
      return;
    }
    final next = ToolbarEdits.placeInSlot(_value, id, target);
    if (next != null) _submit(next);
  }

  void _submitIfChanged(ScreenshotToolbarPreferences? next) {
    if (next != null) _submit(next);
  }

  Future<void> _pickChildToDemote(String parent, List<String> movable) async {
    final chosen = await NativeGlassDialog.show<String>(
      context: context,
      builder: (dialogContext) => NativeGlassDialog(
        maxWidth: 420,
        title: Text('移入到“${ScreenshotActions.labels[parent]}”子级'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final id in movable)
                Padding(
                  padding: const EdgeInsets.only(bottom: GlassMetrics.space4),
                  child: GlassButton.text(
                    onPressed: () => Navigator.pop(dialogContext, id),
                    child: Row(
                      children: [
                        ScreenshotActionIcon(id, size: GlassMetrics.icon),
                        const SizedBox(width: GlassMetrics.space8),
                        Text(ScreenshotActions.labels[id]!),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          GlassButton.text(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    _submitIfChanged(ToolbarEdits.appendChild(_value, chosen, parent));
  }

  Widget _digitsRow(BuildContext context, Key key) => Row(
    key: key,
    children: [
      const SizedBox(
        width:
            ScreenshotToolbarEditor.headerWidth +
            ScreenshotToolbarEditor.headerGap,
      ),
      Expanded(
        child: Row(
          spacing: ScreenshotToolbarEditor.cellGap,
          children: [
            for (final key in ToolbarGrid.keys)
              Expanded(
                child: SizedBox(
                  height: ScreenshotToolbarEditor.headerRowHeight,
                  child: Center(
                    child: Text(
                      key.label,
                      style: TextStyle(
                        fontSize: ScreenshotToolbarEditor.labelFont,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _favorites(BuildContext context) {
    return Column(
      key: const ValueKey('toolbar-favorites'),
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: ScreenshotToolbarEditor.rowGap,
      children: [
        _digitsRow(context, const ValueKey('toolbar-favorite-digits')),
        Row(
          children: [
            SizedBox(
              width: ScreenshotToolbarEditor.headerWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '常用',
                    style: TextStyle(
                      fontSize: GlassMetrics.bodyFont,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '无修饰键',
                    style: TextStyle(
                      fontSize: ScreenshotToolbarEditor.noteFont,
                      color: AppColors.onSurfaceTertiary(
                        Theme.of(context).brightness == Brightness.dark,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: ScreenshotToolbarEditor.headerGap),
            Expanded(
              child: Row(
                spacing: ScreenshotToolbarEditor.cellGap,
                children: [
                  for (var index = 0; index < ToolbarGrid.slots; index++)
                    Expanded(child: _cell(index)),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _confirmReset() async {
    final confirmed = await NativeGlassDialog.confirm(
      context: context,
      title: '恢复默认工具栏',
      message: '确定将截图工具栏恢复为默认分组与快捷键吗？当前自定义排列将被替换。',
      confirmLabel: '恢复默认',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    _submit(ScreenshotToolbarPreferences());
    setState(() => _selected = null);
  }

  void _moveColumn(int from, int to) {
    final next = ToolbarEdits.moveColumn(_value, from, to);
    if (next == null) return;
    _submit(next);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _columnHandles[to]?.requestFocus(),
    );
  }

  void _setModifiers(int column, int modifiers) {
    _submit(ToolbarEdits.withModifiers(_value, column, modifiers));
  }

  @override
  Widget build(BuildContext context) {
    final selected =
        _selected != null &&
            (ToolbarEdits.slotOf(_value, _selected!) != null ||
                _value.favorites.contains(_selected) ||
                _selected == ScreenshotActions.rect)
        ? _selected
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: GlassMetrics.space8),
            child: NativeGlassBanner(message: _error!),
          ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: ScreenshotToolbarEditor.gridWidth,
          ),
          child: _favorites(context),
        ),
        const SizedBox(height: ScreenshotToolbarEditor.rowGap),
        ConstrainedBox(
          key: const ValueKey('toolbar-grid'),
          constraints: BoxConstraints(
            maxWidth: ScreenshotToolbarEditor.gridWidth,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: ScreenshotToolbarEditor.rowGap,
            children: [
              _digitsRow(context, const ValueKey('toolbar-digits')),
              for (final (index, column) in _value.columns.indexed)
                _column(context, index, column),
            ],
          ),
        ),
        const SizedBox(height: GlassMetrics.space8),
        Wrap(
          spacing: GlassMetrics.actionGap,
          runSpacing: GlassMetrics.space8,
          children: [
            if (_value.columns.length < ToolbarGrid.maxColumns &&
                (ToolbarModifiers.requiresAssignment ||
                    _value.columns.length < ToolbarModifiers.allowed.length))
              GlassButton.text(
                buttonKey: const ValueKey('toolbar-add-column'),
                onPressed: () => _submit(ToolbarEdits.addColumn(_value)),
                child: const Text('添加组'),
              ),
            GlassButton.text(
              buttonKey: const ValueKey('toolbar-reset-default'),
              onPressed: ToolbarEdits.isDefault(_value) ? null : _confirmReset,
              child: const Text('恢复默认'),
            ),
          ],
        ),
        if (selected != null) ...[
          const SizedBox(height: GlassMetrics.actionGap),
          _childrenList(context, _value.parentOf(selected) ?? selected),
          if (selected == ScreenshotActions.rect) _shapeModes(),
        ],
      ],
    );
  }

  Widget _column(BuildContext context, int index, ToolbarColumn column) {
    final used = {
      for (final other in _value.columns)
        if (other != column) other.modifiers,
    };
    final empty = column.slots.every((slot) => slot == null);
    final label = column.modifiers == 0
        ? '未设置组'
        : '${ToolbarModifiers.label(column.modifiers)} 组';
    return DragTarget<int>(
      key: ValueKey('toolbar-column-$index'),
      onWillAcceptWithDetails: (details) => details.data != index,
      onAcceptWithDetails: (details) => _moveColumn(details.data, index),
      builder: (context, candidates, rejected) {
        final from = candidates.firstOrNull;
        final side = BorderSide(
          color: NativeGlassTheme.accentOf(context),
          width: ScreenshotToolbarEditor.targetBorder,
        );
        return DecoratedBox(
          decoration: BoxDecoration(
            border: from == null
                ? null
                : from < index
                ? Border(bottom: side)
                : Border(top: side),
          ),
          child: _columnBody(context, index, column, used, empty, label),
        );
      },
    );
  }

  Widget _columnBody(
    BuildContext context,
    int index,
    ToolbarColumn column,
    Set<int> used,
    bool empty,
    String label,
  ) {
    final handle = SizedBox(
      width: GlassMetrics.hitSize,
      height: GlassMetrics.hitSize,
      child: Builder(
        builder: (context) => LineIcon(
          LucideIcons.gripVertical,
          size: GlassMetrics.icon,
          color: Focus.of(context).hasFocus
              ? Theme.of(context).colorScheme.primary
              : null,
        ),
      ),
    );
    final header = SizedBox(
      width: ScreenshotToolbarEditor.headerWidth,
      height: ScreenshotToolbarEditor.headerHeight,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: GlassMetrics.buttonHeight,
            child: NativeGlassMenuButton<int>(
              key: ValueKey('toolbar-modifiers-$index'),
              dense: true,
              flat: ShapeDecoration(
                color: ScreenshotToolbarEditor.cellColors(context).fill,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(
                    GlassMetrics.controlRadius,
                  ),
                  side: BorderSide(
                    color: ScreenshotToolbarEditor.cellColors(context).line,
                    width: ScreenshotToolbarEditor.hairline,
                  ),
                ),
              ),
              value: column.modifiers,
              items: {
                if (ToolbarModifiers.requiresAssignment) 0: '未设置',
                for (final modifiers in ToolbarModifiers.allowed)
                  if (!used.contains(modifiers))
                    modifiers: ToolbarModifiers.label(modifiers),
              },
              onChanged: (modifiers) => _setModifiers(index, modifiers),
            ),
          ),
          Row(
            children: [
              Semantics(
                label: '移动$label',
                onIncrease: () => _moveColumn(index, index + 1),
                onDecrease: () => _moveColumn(index, index - 1),
                child: Focus(
                  focusNode: _columnHandles.putIfAbsent(index, FocusNode.new),
                  onKeyEvent: (node, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    final delta = switch (event.logicalKey) {
                      LogicalKeyboardKey.arrowUp => -1,
                      LogicalKeyboardKey.arrowDown => 1,
                      _ => 0,
                    };
                    if (delta == 0) return KeyEventResult.ignored;
                    _moveColumn(index, index + delta);
                    return KeyEventResult.handled;
                  },
                  child: Builder(
                    builder: (context) => AppTooltip(
                      message: '拖动调整$label的位置，快捷键不变',
                      child: Listener(
                        onPointerDown: (_) => Focus.of(context).requestFocus(),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: Draggable<int>(
                            key: ValueKey('drag-column-$index'),
                            data: index,
                            feedback: Material(
                              color: Colors.transparent,
                              child: Opacity(
                                opacity:
                                    ScreenshotToolbarEditor.draggingOpacity,
                                child: Text(label),
                              ),
                            ),
                            childWhenDragging: Opacity(
                              opacity: ScreenshotToolbarEditor.draggingOpacity,
                              child: handle,
                            ),
                            child: handle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (!empty)
                GlassIconButton(
                  key: ValueKey('toolbar-hide-column-$index'),
                  tooltip: ToolbarEdits.columnHidden(_value, column)
                      ? '显示$label'
                      : '隐藏$label',
                  iconSize: GlassMetrics.icon,
                  icon: LineIcon(
                    ToolbarEdits.columnHidden(_value, column)
                        ? LucideIcons.eyeOff
                        : LucideIcons.eye,
                  ),
                  onPressed: () =>
                      _submit(ToolbarEdits.toggleColumnVisible(_value, column)),
                ),
              if (empty)
                GlassIconButton(
                  key: ValueKey('toolbar-remove-column-$index'),
                  tooltip: '删除组',
                  iconSize: GlassMetrics.icon,
                  icon: const LineIcon(LucideIcons.x),
                  onPressed: () =>
                      _submit(ToolbarEdits.removeColumn(_value, index)),
                ),
            ],
          ),
        ],
      ),
    );
    return Row(
      children: [
        header,
        const SizedBox(width: ScreenshotToolbarEditor.headerGap),
        Expanded(
          child: Row(
            spacing: ScreenshotToolbarEditor.cellGap,
            children: [
              for (var slot = 0; slot < ToolbarGrid.slots; slot++)
                Expanded(child: _cell(slot, column: index)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cell(int index, {int? column}) {
    final group = column == null ? null : _value.columns[column];
    final id = (group?.slots ?? _value.favorites)[index];
    final slot = (modifiers: group?.modifiers ?? 0, digit: index + 1);
    final systemConflict = id != null && widget.systemSlots.contains(slot);
    final purpose = widget.globalSlots[slot];
    ScreenshotToolbarPreferences? place(String action) => column == null
        ? ToolbarEdits.placeFavorite(_value, action, index)
        : ToolbarEdits.placeInSlot(_value, action, (
            column: column,
            slot: index,
          ));
    return DragTarget<String>(
      key: ValueKey(
        column == null
            ? 'toolbar-favorite-$index'
            : 'toolbar-slot-$column-$index',
      ),
      onWillAcceptWithDetails: (details) => place(details.data) != null,
      onAcceptWithDetails: (details) => _submitIfChanged(place(details.data)),
      builder: (context, candidates, rejected) {
        final colors = Theme.of(context).colorScheme;
        final shape = RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(
            ScreenshotToolbarEditor.cellRadius,
          ),
          side: candidates.isNotEmpty
              ? BorderSide(
                  color: NativeGlassTheme.accentOf(context),
                  width: ScreenshotToolbarEditor.targetBorder,
                )
              : systemConflict
              ? BorderSide(
                  color: ScreenshotToolbarEditor.conflictColor(context),
                  width: ScreenshotToolbarEditor.targetBorder,
                )
              : id == null
              ? BorderSide.none
              : id == _selected
              ? BorderSide(
                  color: NativeGlassTheme.accentOf(context),
                  width: ScreenshotToolbarEditor.targetBorder,
                )
              : BorderSide(
                  color: ScreenshotToolbarEditor.cellColors(context).line,
                  width: ScreenshotToolbarEditor.hairline,
                ),
        );
        final content = id == null
            ? CustomPaint(
                painter: _DashedBorder(colors.outlineVariant),
                child: SizedBox.expand(
                  child: purpose == null
                      ? null
                      : AppTooltip(
                          message: '已用于$purpose',
                          child: Center(
                            child: LineIcon(
                              LucideIcons.link,
                              size: 14,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                ),
              )
            : _toolCell(
                context,
                id,
                favorite: column == null,
                conflict: systemConflict,
                purpose: purpose,
              );
        return SizedBox(
          height: ScreenshotToolbarEditor.cellHeight,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: shape,
              color: id == null
                  ? null
                  : ScreenshotToolbarEditor.cellColors(context).fill,
            ),
            child: content,
          ),
        );
      },
    );
  }

  Widget _toolCell(
    BuildContext context,
    String id, {
    required bool favorite,
    required bool conflict,
    required String? purpose,
  }) {
    final label = ScreenshotActions.labels[id]!;
    final visible = !_value.hidden.contains(id);
    final hostsChildren = ScreenshotActions.composable[id]!.hostsChildren;
    void toggleChildren() =>
        setState(() => _selected = _selected == id ? null : id);
    void move(int delta) {
      if (favorite) {
        _submitIfChanged(ToolbarEdits.moveFavorite(_value, id, delta));
        _focusLater(id);
      } else {
        _moveByKey(id, 0, delta);
      }
    }

    return _handle(
      context,
      id,
      label,
      favorite: favorite,
      tooltip: [
        label,
        if (conflict) '系统优先',
        if (purpose != null) '已用于$purpose',
      ].join(' · '),
      onKey: (logical) => switch (logical) {
        LogicalKeyboardKey.arrowUp when !favorite => () => _moveByKey(
          id,
          -1,
          0,
        ),
        LogicalKeyboardKey.arrowDown when !favorite => () => _moveByKey(
          id,
          1,
          0,
        ),
        LogicalKeyboardKey.arrowLeft => () => move(-1),
        LogicalKeyboardKey.arrowRight => () => move(1),
        LogicalKeyboardKey.enter ||
        LogicalKeyboardKey.space when hostsChildren => toggleChildren,
        _ => null,
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = id),
        onExit: (_) {
          if (_hovered == id) setState(() => _hovered = null);
        },
        child: GestureDetector(
          key: ValueKey(
            favorite ? 'toolbar-favorite-cell-$id' : 'toolbar-cell-$id',
          ),
          behavior: HitTestBehavior.opaque,
          onTap: hostsChildren ? toggleChildren : null,
          child: Stack(
            children: [
              Center(
                child: Opacity(
                  opacity: visible ? 1 : 0.4,
                  child: ScreenshotActionIcon(id, size: GlassMetrics.icon),
                ),
              ),
              if (!visible || _hovered == id)
                Positioned(
                  top: 2,
                  right: 2,
                  child: _eye(
                    id,
                    label,
                    visible,
                    size: ScreenshotToolbarEditor.eyeIcon,
                    hit: ScreenshotToolbarEditor.eyeHit,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _shapeModes() => ReorderableListView.builder(
    shrinkWrap: true,
    primary: false,
    physics: const NeverScrollableScrollPhysics(),
    buildDefaultDragHandles: false,
    itemCount: _value.shapeOrder.length,
    onReorderItem: (from, to) {
      final order = [..._value.shapeOrder];
      order.insert(to, order.removeAt(from));
      _submit(_value.copyWith(shapeOrder: order));
    },
    itemBuilder: (context, index) {
      final mode = _value.shapeOrder[index];
      final label = ScreenshotActions
          .labels['${ScreenshotActions.shapePrefix}${mode.name}']!;
      final hidden = _value.hiddenShapes.contains(mode);
      return Row(
        key: ValueKey(mode),
        children: [
          ReorderableDragStartListener(
            index: index,
            child: const SizedBox.square(
              dimension: GlassMetrics.hitSize,
              child: Center(child: LineIcon(LucideIcons.gripHorizontal)),
            ),
          ),
          Expanded(child: Text(label)),
          GlassIconButton(
            tooltip: '${hidden ? "显示" : "隐藏"}$label',
            icon: LineIcon(hidden ? LucideIcons.eyeOff : LucideIcons.eye),
            onPressed: !hidden && _value.visibleShapes.length == 1
                ? null
                : () {
                    final next = {..._value.hiddenShapes};
                    if (hidden) {
                      next.remove(mode);
                    } else {
                      next.add(mode);
                    }
                    _submit(_value.copyWith(hiddenShapes: next));
                  },
          ),
        ],
      );
    },
  );

  Widget _childrenList(BuildContext context, String parent) {
    final children = _value.children[parent] ?? const <String>[];
    final title = '${ScreenshotActions.labels[parent]}的子级';
    final movable = <String>[
      for (final id in _value.favorites.nonNulls)
        if (id != parent && ToolbarEdits.canBeChild(_value, id)) id,
      for (final column in _value.columns)
        for (final id in column.slots)
          if (id != null && id != parent && ToolbarEdits.canBeChild(_value, id))
            id,
    ];
    return Column(
      key: ValueKey('toolbar-children-$parent'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (movable.isNotEmpty)
              GlassButton.text(
                buttonKey: ValueKey('toolbar-add-child-$parent'),
                onPressed: () => _pickChildToDemote(parent, movable),
                child: const Text('移入工具'),
              ),
          ],
        ),
        const SizedBox(height: GlassMetrics.space4),
        for (final (index, id) in children.indexed)
          _childRow(context, parent, index, id),
        DragTarget<String>(
          key: ValueKey('toolbar-children-end-$parent'),
          onWillAcceptWithDetails: (details) =>
              ToolbarEdits.placeAsChild(
                _value,
                details.data,
                parent,
                children.length,
              ) !=
              null,
          onAcceptWithDetails: (details) {
            final next = ToolbarEdits.placeAsChild(
              _value,
              details.data,
              parent,
              children.length,
            );
            if (next != null) _submit(next);
          },
          builder: (context, candidates, rejected) => Container(
            height: ScreenshotToolbarEditor.childRowHeight,
            alignment: Alignment.centerLeft,
            decoration: candidates.isEmpty
                ? null
                : BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: NativeGlassTheme.accentOf(context),
                        width: ScreenshotToolbarEditor.targetBorder,
                      ),
                    ),
                  ),
            child: Text(
              children.isEmpty ? '把工具拖到这里成为子级' : '拖到这里放在末尾',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      ],
    );
  }

  Widget _childRow(BuildContext context, String parent, int index, String id) {
    final label = ScreenshotActions.labels[id]!;
    final visible = !_value.hidden.contains(id);
    return DragTarget<String>(
      key: ValueKey('toolbar-child-$id'),
      onWillAcceptWithDetails: (details) =>
          ToolbarEdits.placeAsChild(_value, details.data, parent, index) !=
          null,
      onAcceptWithDetails: (details) {
        final next = ToolbarEdits.placeAsChild(
          _value,
          details.data,
          parent,
          index,
        );
        if (next != null) _submit(next);
      },
      builder: (context, candidates, rejected) => Container(
        constraints: const BoxConstraints(
          minHeight: ScreenshotToolbarEditor.childRowHeight,
        ),
        decoration: BoxDecoration(
          border: Border(
            top: candidates.isEmpty
                ? BorderSide(
                    color: ScreenshotToolbarEditor.cellColors(context).line,
                    width: ScreenshotToolbarEditor.hairline,
                  )
                : BorderSide(
                    color: NativeGlassTheme.accentOf(context),
                    width: ScreenshotToolbarEditor.targetBorder,
                  ),
          ),
        ),
        child: Row(
          children: [
            _handle(
              context,
              id,
              label,
              onKey: (logical) => switch (logical) {
                LogicalKeyboardKey.arrowUp => () => _shiftChild(id, -1),
                LogicalKeyboardKey.arrowDown => () => _shiftChild(id, 1),
                _ => null,
              },
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: id == ScreenshotActions.rect
                    ? () => setState(
                        () => _selected = _selected == id ? parent : id,
                      )
                    : null,
                child: Row(
                  children: [
                    ScreenshotActionIcon(id, size: GlassMetrics.icon),
                    const SizedBox(width: GlassMetrics.actionGap),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: visible
                              ? null
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            GlassIconButton(
              buttonKey: ValueKey('promote-child-$id'),
              tooltip: '移出到一级工具栏',
              icon: const LineIcon(LucideIcons.arrowUp),
              onPressed: () => _promoteChild(id),
            ),
            _eye(id, label, visible),
          ],
        ),
      ),
    );
  }

  Widget _handle(
    BuildContext context,
    String id,
    String label, {
    required VoidCallback? Function(LogicalKeyboardKey key) onKey,
    Widget? child,
    bool favorite = false,
    String? tooltip,
  }) {
    final handle = Builder(
      builder: (context) {
        final focused = Focus.of(context).hasFocus;
        return Container(
          width: child == null ? GlassMetrics.hitSize : null,
          height: child == null ? GlassMetrics.hitSize : null,
          foregroundDecoration: ShapeDecoration(
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(
                ScreenshotToolbarEditor.cellRadius,
              ),
              side: focused
                  ? BorderSide(
                      color: Theme.of(context).colorScheme.primary,
                      width: 2,
                    )
                  : BorderSide.none,
            ),
          ),
          child:
              child ??
              const LineIcon(
                LucideIcons.gripHorizontal,
                size: GlassMetrics.icon,
              ),
        );
      },
    );
    return Semantics(
      label: favorite ? '常用 ${_value.shortcutLabel(id)}：$label' : '移动 $label',
      onIncrease: onKey(LogicalKeyboardKey.arrowDown),
      onDecrease: onKey(LogicalKeyboardKey.arrowUp),
      child: Focus(
        focusNode: _handles.putIfAbsent(id, FocusNode.new),
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final move = onKey(event.logicalKey);
          if (move == null) return KeyEventResult.ignored;
          move();
          return KeyEventResult.handled;
        },
        child: Builder(
          builder: (context) => AppTooltip(
            message: tooltip ?? '拖到格位获得该格快捷键；聚焦后用方向键移动 $label',
            child: Listener(
              onPointerDown: (_) => Focus.of(context).requestFocus(),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Draggable<String>(
                  key: ValueKey(favorite ? 'drag-favorite-$id' : 'drag-$id'),
                  data: id,
                  feedback: Material(
                    color: Colors.transparent,
                    child: Opacity(
                      opacity: ScreenshotToolbarEditor.draggingOpacity,
                      child: ScreenshotActionIcon(id, size: 24),
                    ),
                  ),
                  childWhenDragging: Opacity(
                    opacity: ScreenshotToolbarEditor.draggingOpacity,
                    child: handle,
                  ),
                  child: handle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _eye(
    String id,
    String label,
    bool visible, {
    double size = 18,
    double hit = GlassMetrics.hitSize,
  }) => Semantics(
    toggled: visible,
    child: AppTooltip(
      message: '${visible ? '隐藏' : '显示'} $label',
      child: IconButton(
        key: ValueKey('visibility-$id'),
        constraints: BoxConstraints.tightFor(width: hit, height: hit),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: hit == ScreenshotToolbarEditor.eyeHit
              ? MaterialTapTargetSize.shrinkWrap
              : null,
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          foregroundColor: visible
              ? NativeGlassTheme.accentOf(context)
              : AppColors.outlineDark,
        ),
        icon: LineIcon(
          visible ? LucideIcons.eye : LucideIcons.eyeOff,
          size: size,
        ),
        onPressed: () => _submit(ToolbarEdits.toggleVisible(_value, id)),
      ),
    ),
  );
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5),
          const Radius.circular(ScreenshotToolbarEditor.cellRadius),
        ),
      );
    for (final metric in path.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += 7) {
        canvas.drawPath(metric.extractPath(start, start + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorder oldDelegate) =>
      oldDelegate.color != color;
}
