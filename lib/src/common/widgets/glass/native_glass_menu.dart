part of 'native_glass.dart';

class NativeGlassMenuButton<T> extends StatefulWidget {
  const NativeGlassMenuButton({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.dense = false,
    this.flat,
    this.quiet = false,
    this.quietTextStyle,
  });
  final T value;
  final Map<T, String> items;
  final ValueChanged<T>? onChanged;
  final bool dense;
  final Decoration? flat;
  final bool quiet;
  final TextStyle? quietTextStyle;

  @override
  State<NativeGlassMenuButton<T>> createState() =>
      _NativeGlassMenuButtonState<T>();
}

class _NativeGlassMenuButtonState<T> extends State<NativeGlassMenuButton<T>> {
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
    final value = widget.value;
    final items = widget.items;
    final onChanged = widget.onChanged;
    return MenuAnchor(
      childFocusNode: _buttonFocus,
      onOpen: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _selectedFocus.context != null) {
            _selectedFocus.requestFocus();
          }
        });
      },
      style: NativeGlassMenuPanel.anchorStyle,
      menuChildren: [
        NativeGlassMenuPanel(
          children: [
            for (final option in items.entries)
              NativeGlassMenuItem(
                label: option.value,
                checked: option.key == value,
                focusNode: option.key == value ? _selectedFocus : null,
                onPressed: onChanged == null
                    ? null
                    : () => onChanged(option.key),
              ),
          ],
        ),
      ],
      builder: (context, controller, _) => widget.quiet
          ? _quietTrigger(context, controller)
          : ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: widget.dense ? 0 : GlassMetrics.dropdownMinWidth,
                maxWidth: GlassMetrics.dropdownMaxWidth,
              ),
              child: _surface(
                TextButton(
                  focusNode: _buttonFocus,
                  onPressed: onChanged == null
                      ? null
                      : () => controller.isOpen
                            ? controller.close()
                            : controller.open(),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.dense ? 6 : 10,
                      vertical: 5,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          items[value] ??
                              (items.isNotEmpty ? items.values.first : ''),
                          textAlign: TextAlign.left,
                          maxLines: widget.dense ? 1 : null,
                          overflow: widget.dense ? TextOverflow.ellipsis : null,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const LineIcon(LucideIcons.unfoldVertical, size: 12),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _quietTrigger(BuildContext context, MenuController controller) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium!
        .copyWith(color: theme.colorScheme.onSurfaceVariant)
        .merge(widget.quietTextStyle);
    final onChanged = widget.onChanged;
    return ConstrainedBox(
      constraints: const BoxConstraints(
        maxWidth: GlassMetrics.dropdownMaxWidth,
      ),
      child: NativeGlassButtonFeedback(
        radius: GlassMetrics.smallRadius,
        enabled: onChanged != null,
        child: TextButton(
          focusNode: _buttonFocus,
          onPressed: onChanged == null
              ? null
              : () =>
                    controller.isOpen ? controller.close() : controller.open(),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, GlassMetrics.hitSize),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            foregroundColor: style.color,
            textStyle: style,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.items[widget.value] ??
                      (widget.items.isNotEmpty
                          ? widget.items.values.first
                          : ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: GlassMetrics.space4),
              Opacity(
                opacity: 0.55,
                child: const LineIcon(LucideIcons.chevronDown, size: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _surface(Widget trigger) {
    final flat = widget.flat;
    if (flat == null) return NativeGlassSurface(material: true, child: trigger);
    return NativeGlassButtonFeedback(
      radius: GlassMetrics.controlRadius,
      enabled: widget.onChanged != null,
      child: DecoratedBox(decoration: flat, child: trigger),
    );
  }
}

class NativeGlassMenuPanel extends StatelessWidget {
  const NativeGlassMenuPanel({
    super.key,
    required this.children,
    this.maxHeight = GlassMetrics.menuMaxHeight,
  });
  final List<Widget> children;
  final double maxHeight;

  static const anchorStyle = MenuStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.zero),
    backgroundColor: WidgetStatePropertyAll(Colors.transparent),
    elevation: WidgetStatePropertyAll(0),
  );

  @override
  Widget build(BuildContext context) => NativeGlassSurface(
    material: true,
    radius: GlassMetrics.menuRadius,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: GlassMetrics.menuMinWidth,
        maxWidth: GlassMetrics.menuMaxWidth,
        maxHeight: maxHeight,
      ),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class NativeGlassMenuDivider extends StatelessWidget {
  const NativeGlassMenuDivider({super.key});

  @override
  Widget build(BuildContext context) => const Divider(
    height: GlassMetrics.space8,
    indent: GlassMetrics.space8,
    endIndent: GlassMetrics.space8,
  );
}

class NativeGlassMenuItem extends StatelessWidget {
  const NativeGlassMenuItem({
    super.key,
    required this.label,
    required this.onPressed,
    this.checked,
    this.focusNode,
    this.destructive = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool? checked;
  final FocusNode? focusNode;
  final bool destructive;

  static ButtonStyle style(
    BuildContext context, {
    required EdgeInsetsGeometry padding,
    double height = GlassMetrics.hitSize,
    Color? foreground,
  }) {
    final colors = Theme.of(context).colorScheme;
    final fill = NativeGlassTheme.accentFillOf(context);
    final onAccent = NativeGlassTheme.onAccentOf(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(GlassMetrics.menuItemRadius),
    );
    final resolvedForeground = WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.disabled)) {
        return colors.onSurface.withValues(alpha: 0.38);
      }
      if (states.contains(WidgetState.focused)) return onAccent;
      return foreground ?? colors.onSurface;
    });
    return ButtonStyle(
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.bodyMedium),
      foregroundColor: resolvedForeground,
      iconColor: resolvedForeground,
      minimumSize: WidgetStatePropertyAll(Size(0, height)),
      padding: WidgetStatePropertyAll(padding),
      shape: WidgetStatePropertyAll(shape),
      backgroundBuilder: (context, states, child) => Stack(
        fit: StackFit.passthrough,
        children: [
          if (states.contains(WidgetState.focused))
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical:
                      (GlassMetrics.hitSize - GlassMetrics.menuItemHeight) / 2,
                ),
                child: DecoratedBox(
                  key: const ValueKey('native-glass-menu-highlight'),
                  decoration: ShapeDecoration(color: fill, shape: shape),
                ),
              ),
            ),
          ?child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => NativeGlassButtonFeedback(
    radius: GlassMetrics.menuItemRadius,
    enabled: onPressed != null,
    hoverFeedback: false,
    pressScale: InteractionMetrics.rowPressedScale,
    child: MenuItemButton(
      focusNode: focusNode,
      onPressed: onPressed,
      style: style(
        context,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        foreground: destructive ? Theme.of(context).colorScheme.error : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (checked != null) ...[
            SizedBox.square(
              dimension: GlassMetrics.menuCheck,
              child: checked!
                  ? const LineIcon(
                      LucideIcons.check,
                      size: GlassMetrics.menuCheck,
                    )
                  : null,
            ),
            const SizedBox(width: GlassMetrics.space8),
          ],
          Flexible(child: Text(label)),
        ],
      ),
    ),
  );
}
