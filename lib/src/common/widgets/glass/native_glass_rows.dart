part of 'native_glass.dart';

class _CardRowSlot extends InheritedWidget {
  const _CardRowSlot({
    required this.index,
    required this.hovered,
    required this.insets,
    required super.child,
    super.key,
  });

  final int index;
  final ValueNotifier<int?> hovered;
  final EdgeInsets insets;

  @override
  bool updateShouldNotify(_CardRowSlot oldWidget) =>
      index != oldWidget.index ||
      hovered != oldWidget.hovered ||
      insets != oldWidget.insets;
}

class NativeGlassCardRows extends StatefulWidget {
  const NativeGlassCardRows({
    super.key,
    required this.children,
    this.dividerIndent = 0,
    this.verticalPadding = 0,
  });

  final List<Widget> children;
  final double dividerIndent;
  final double verticalPadding;

  @override
  State<NativeGlassCardRows> createState() => _NativeGlassCardRowsState();
}

class _NativeGlassCardRowsState extends State<NativeGlassCardRows> {
  final _hovered = ValueNotifier<int?>(null);

  @override
  void dispose() {
    _hovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const gap = InteractionMetrics.rowHoverGap;
    final line = AppColors.hairline(
      Theme.of(context).brightness == Brightness.dark,
    );
    final duration = AppMotion.reduced(context)
        ? Duration.zero
        : GlassMetrics.transition;
    final last = widget.children.length - 1;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: GlassMetrics.panelPadding,
        vertical: widget.verticalPadding,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in widget.children.indexed) ...[
            if (index > 0)
              ValueListenableBuilder(
                valueListenable: _hovered,
                child: Divider(
                  height: GlassMetrics.groupDividerThickness,
                  thickness: GlassMetrics.groupDividerThickness,
                  indent: widget.dividerIndent,
                  color: line,
                ),
                builder: (_, hovered, divider) => AnimatedOpacity(
                  opacity: hovered == index || hovered == index - 1 ? 0 : 1,
                  duration: duration,
                  child: divider,
                ),
              ),
            _CardRowSlot(
              key: child.key == null
                  ? null
                  : ValueKey((_CardRowSlot, child.key)),
              index: index,
              hovered: _hovered,
              insets: EdgeInsets.fromLTRB(
                gap - GlassMetrics.panelPadding,
                index == 0 ? gap - widget.verticalPadding : gap,
                gap - GlassMetrics.panelPadding,
                index == last ? gap - widget.verticalPadding : gap,
              ),
              child: child,
            ),
          ],
        ],
      ),
    );
  }
}

class NativeGlassTapRow extends StatefulWidget {
  const NativeGlassTapRow({
    super.key,
    required this.onTap,
    required this.builder,
  });

  final VoidCallback onTap;
  final Widget Function(BuildContext context, Color detail) builder;

  @override
  State<NativeGlassTapRow> createState() => _NativeGlassTapRowState();
}

class _NativeGlassTapRowState extends State<NativeGlassTapRow> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;
  late _CardRowSlot _slot;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _slot = context.dependOnInheritedWidgetOfExactType<_CardRowSlot>()!;
  }

  void _hover(bool value) {
    setState(() => _hovered = value);
    if (value) {
      _slot.hovered.value = _slot.index;
    } else if (_slot.hovered.value == _slot.index) {
      _slot.hovered.value = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = NativeGlassTheme.accentOf(context);
    final reduced = AppMotion.reduced(context);
    final duration = reduced ? Duration.zero : GlassMetrics.transition;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: widget.onTap,
        onHover: _hover,
        onHighlightChanged: (value) => setState(() => _pressed = value),
        onFocusChange: (value) =>
            setState(() => _focused = value && FocusVisibility.fromKeyboard),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        child: AnimatedScale(
          scale: _pressed && !reduced ? InteractionMetrics.rowPressedScale : 1,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: TweenAnimationBuilder(
            tween: Tween(end: _hovered ? 1.0 : 0.0),
            duration: duration,
            builder: (context, progress, _) => Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: _slot.insets.left,
                  top: _slot.insets.top,
                  right: _slot.insets.right,
                  bottom: _slot.insets.bottom,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: accent.withValues(
                        alpha:
                            progress * InteractionMetrics.rowHoverOpacity(dark),
                      ),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(
                          InteractionMetrics.rowHoverRadius,
                        ),
                        side: _focused
                            ? BorderSide(
                                color: accent,
                                width: GlassMetrics.focusRingWidth,
                              )
                            : BorderSide.none,
                      ),
                    ),
                  ),
                ),
                widget.builder(
                  context,
                  Color.lerp(
                    AppColors.onSurfaceTertiary(dark),
                    AppColors.onSurfaceVariant(dark),
                    progress,
                  )!,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
