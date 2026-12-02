import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../common/constants/style/font_sets.dart';
import '../../common/constants/style/app_colors.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/style/interaction_metrics.dart';
import '../../common/widgets/motion/app_motion.dart';
import '../../common/widgets/feedback/app_tooltip.dart';
import '../../common/widgets/feedback/focus_visibility.dart';
import '../../common/widgets/icon/line_icon.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../../common/fonts/font_state.dart';

class FontSetPicker extends StatefulWidget {
  const FontSetPicker({
    super.key,
    required this.value,
    required this.state,
    required this.onSelect,
    required this.onDownload,
    required this.onCancel,
    required this.onUninstall,
  });

  final FontSet value;
  final FontState state;
  final ValueChanged<FontSet> onSelect;
  final ValueChanged<FontSet> onDownload;
  final VoidCallback onCancel;
  final ValueChanged<FontSet> onUninstall;

  static const triggerWidth = 240.0;
  static const triggerHeight = 28.0;
  static const menuWidth = 320.0;
  static const itemHeight = 44.0;
  static const checkColumn = 28.0;
  static const smallIcon = 14.0;
  static const progressHeight = 4.0;

  static String megabytes(int bytes) =>
      '${(bytes / 1000000).toStringAsFixed(1)} MB';

  @override
  State<FontSetPicker> createState() => _FontSetPickerState();
}

class _FontSetPickerState extends State<FontSetPicker> {
  final _buttonFocus = FocusNode();
  final _selectedFocus = FocusNode();

  @override
  void dispose() {
    _buttonFocus.dispose();
    _selectedFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final download = widget.state.download;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NativeGlassSettingRow(
          title: '字体',
          leading: const NativeGlassRowIcon(icon: LucideIcons.type),
          child: MenuAnchor(
            childFocusNode: _buttonFocus,
            style: NativeGlassMenuPanel.anchorStyle,
            onOpen: () => WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _selectedFocus.context != null) {
                _selectedFocus.requestFocus();
              }
            }),
            menuChildren: [
              NativeGlassMenuPanel(
                maxHeight: GlassMetrics.fontMenuMaxHeight,
                children: [
                  for (final set in FontSet.values)
                    SizedBox(
                      width: FontSetPicker.menuWidth - 8,
                      child: _item(context, set),
                    ),
                ],
              ),
            ],
            builder: (context, controller, _) => SizedBox(
              width: FontSetPicker.triggerWidth,
              child: NativeGlassSurface(
                material: true,
                child: TextButton(
                  key: const ValueKey('font-set-trigger'),
                  focusNode: _buttonFocus,
                  onPressed: () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, FontSetPicker.triggerHeight),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.value.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const LineIcon(
                        LucideIcons.chevronDown,
                        size: FontSetPicker.smallIcon,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (download != null) _progress(context, download),
      ],
    );
  }

  Widget _item(BuildContext context, FontSet set) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final state = widget.state;
    final available = state.isAvailable(set);
    final status = set.isBundled
        ? '内置'
        : available
        ? '已下载'
        : '未下载 · ${FontSetPicker.megabytes(state.missingBytes(set))}';
    return NativeGlassButtonFeedback(
      radius: GlassMetrics.menuItemRadius,
      enabled: true,
      hoverFeedback: false,
      pressScale: InteractionMetrics.rowPressedScale,
      child: MenuItemButton(
        key: ValueKey('font-set-${set.name}'),
        focusNode: set == widget.value ? _selectedFocus : null,
        onPressed: () =>
            available ? widget.onSelect(set) : widget.onDownload(set),
        style: NativeGlassMenuItem.style(
          context,
          height: FontSetPicker.itemHeight,
          padding: const EdgeInsets.only(right: GlassMetrics.space8),
        ),
        child: Builder(
          builder: (context) {
            final highlighted = Focus.of(context).hasFocus;
            final onAccent = NativeGlassTheme.onAccentOf(context);
            final secondary = highlighted
                ? onAccent.withValues(alpha: 0.85)
                : AppColors.onSurfaceTertiary(dark);
            final marker = highlighted
                ? onAccent
                : NativeGlassTheme.accentOf(context);
            return Row(
              children: [
                SizedBox(
                  width: FontSetPicker.checkColumn,
                  child: set == widget.value
                      ? LineIcon(
                          LucideIcons.check,
                          size: FontSetPicker.smallIcon,
                          color: marker,
                        )
                      : null,
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        set.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: set.nameFamily,
                          fontFamilyFallback: [set.nameTitleFamily],
                          fontSize: 13,
                          height: 18 / 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        set.composition,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: set.nameFamily,
                          fontFamilyFallback: [set.nameTextFamily],
                          fontSize: GlassMetrics.microFont,
                          height: 14 / GlassMetrics.microFont,
                          color: secondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: GlassMetrics.space8),
                Text(
                  status,
                  style: theme.textTheme.bodySmall!.copyWith(
                    fontSize: GlassMetrics.microFont,
                    color: set.isBundled ? marker : secondary,
                  ),
                ),
                if (available && !set.isBundled) ...[
                  const SizedBox(width: GlassMetrics.space4),
                  _FontUninstallButton(
                    buttonKey: ValueKey('font-set-uninstall-${set.name}'),
                    onPressed: () => widget.onUninstall(set),
                    highlighted: highlighted,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _progress(BuildContext context, FontDownload download) {
    final secondary = Theme.of(context).colorScheme.onSurfaceVariant;
    final fraction = download.total == 0
        ? 1.0
        : download.received / download.total;
    return Padding(
      padding: const EdgeInsets.only(
        left: GlassMetrics.rowIconSize + GlassMetrics.rowIconGap,
        bottom: GlassMetrics.space8,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '正在下载 ${download.set.label} · ${(fraction * 100).floor()}%'
                  '（${FontSetPicker.megabytes(download.received)} / '
                  '${FontSetPicker.megabytes(download.total)}）',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: GlassMetrics.space4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(
                    FontSetPicker.progressHeight / 2,
                  ),
                  child: LinearProgressIndicator(
                    key: const ValueKey('font-download-progress'),
                    value: fraction,
                    minHeight: FontSetPicker.progressHeight,
                    color: NativeGlassTheme.accentOf(context),
                    backgroundColor: secondary.withValues(alpha: 0.2),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: GlassMetrics.space12),
          NativeGlassSurface(
            material: true,
            child: TextButton(
              key: const ValueKey('font-download-cancel'),
              onPressed: widget.onCancel,
              child: const Text('取消'),
            ),
          ),
        ],
      ),
    );
  }
}

class _FontUninstallButton extends StatefulWidget {
  const _FontUninstallButton({
    required this.buttonKey,
    required this.onPressed,
    required this.highlighted,
  });

  final Key buttonKey;
  final VoidCallback onPressed;
  final bool highlighted;

  static const _visual = 24.0;
  static const _iconSize = 13.0;

  @override
  State<_FontUninstallButton> createState() => _FontUninstallButtonState();
}

class _FontUninstallButtonState extends State<_FontUninstallButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final highlighted = _hovered || _pressed || _focused;
    final onAccent = NativeGlassTheme.onAccentOf(context);
    final active = widget.highlighted ? onAccent : colors.error;
    final idle = widget.highlighted ? onAccent : colors.onSurfaceVariant;
    final fill = _pressed
        ? active.withValues(alpha: 0.18)
        : highlighted
        ? active.withValues(alpha: 0.12)
        : Colors.transparent;
    return Semantics(
      label: '卸载',
      button: true,
      enabled: true,
      child: AppTooltip(
        message: '卸载',
        child: SizedBox.square(
          dimension: GlassMetrics.hitSize,
          child: Center(
            child: InkWell(
              key: widget.buttonKey,
              onTap: widget.onPressed,
              onHover: (value) => setState(() => _hovered = value),
              onHighlightChanged: (value) => setState(() => _pressed = value),
              onFocusChange: (value) => setState(
                () => _focused = value && FocusVisibility.fromKeyboard,
              ),
              borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
              hoverColor: Colors.transparent,
              highlightColor: Colors.transparent,
              splashColor: Colors.transparent,
              child: AnimatedContainer(
                duration: AppMotion.reduced(context)
                    ? Duration.zero
                    : GlassMetrics.transition,
                width: _FontUninstallButton._visual,
                height: _FontUninstallButton._visual,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
                  border: _focused
                      ? Border.all(
                          color: NativeGlassTheme.accentOf(context),
                          width: GlassMetrics.focusRingWidth,
                        )
                      : null,
                ),
                alignment: Alignment.center,
                child: LineIcon(
                  LucideIcons.trash2,
                  size: _FontUninstallButton._iconSize,
                  color: highlighted ? active : idle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
