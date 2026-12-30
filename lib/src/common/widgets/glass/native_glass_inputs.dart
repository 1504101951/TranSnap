part of 'native_glass.dart';

class NativeGlassField extends StatelessWidget {
  const NativeGlassField({
    super.key,
    this.label,
    required this.child,
    this.helper,
    this.semanticLabel,
    this.errorText,
  });

  final String? label;
  final String? helper;
  final String? semanticLabel;
  final String? errorText;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasError = errorText != null && errorText!.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: GlassMetrics.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (label != null) ...[
            GlassText.fieldLabel(label!),
            const SizedBox(height: GlassMetrics.labelGap),
          ],
          Semantics(
            label: semanticLabel ?? label,
            child: NativeGlassInputBox(hasError: hasError, child: child),
          ),
          if (hasError) ...[
            const SizedBox(height: GlassMetrics.labelGap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: LineIcon(
                    LucideIcons.circleAlert,
                    size: 13,
                    color: colors.error,
                  ),
                ),
                const SizedBox(width: GlassMetrics.space4),
                Expanded(
                  child: Text(
                    errorText!,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.error),
                  ),
                ),
              ],
            ),
          ],
          if (helper != null) ...[
            const SizedBox(height: GlassMetrics.labelGap),
            Text(helper!, style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}

class NativeGlassInputBox extends StatefulWidget {
  const NativeGlassInputBox({
    super.key,
    this.hasError = false,
    required this.child,
  });

  final bool hasError;
  final Widget child;

  @override
  State<NativeGlassInputBox> createState() => _NativeGlassInputBoxState();
}

class _NativeGlassInputBoxState extends State<NativeGlassInputBox> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final borderColor = widget.hasError
        ? colors.error
        : (_focused
              ? NativeGlassTheme.accentOf(context)
              : colors.outlineVariant);
    final borderWidth = _focused
        ? GlassMetrics.focusRingWidth
        : (widget.hasError ? 1.5 : 1.0);
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: AppColors.face(theme.brightness == Brightness.dark),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
            side: BorderSide(color: borderColor, width: borderWidth),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InputDecorationTheme(
            data: InputDecorationThemeData(
              isDense: true,
              hintStyle: theme.inputDecorationTheme.hintStyle,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              focusedErrorBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 7,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class NativeGlassSwitchTile extends StatelessWidget {
  const NativeGlassSwitchTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.leading,
    this.action,
    this.busy = false,
  });
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? leading;
  final Widget? action;
  final bool busy;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: leading,
    title: Text(title),
    subtitle: subtitle == null
        ? null
        : Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    splashColor: Colors.transparent,
    minVerticalPadding: 0,
    minTileHeight: subtitle == null
        ? GlassMetrics.rowHeight
        : GlassMetrics.captionRowHeight,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: GlassMetrics.space8,
      children: [
        ?action,
        NativeGlassSwitch(
          value: value,
          onChanged: onChanged,
          label: title,
          busy: busy,
        ),
      ],
    ),
  );
}

class NativeGlassDropdown<T> extends StatelessWidget {
  const NativeGlassDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.caption,
    this.leading,
  });
  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T>? onChanged;
  final String? caption;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => NativeGlassSettingRow(
    title: label,
    caption: caption,
    leading: leading,
    child: NativeGlassMenuButton<T>(
      value: value,
      items: items,
      onChanged: onChanged,
    ),
  );
}

class NativeGlassImageOptions<T> extends StatelessWidget {
  const NativeGlassImageOptions({
    super.key,
    required this.value,
    required this.options,
    required this.preview,
    required this.onChanged,
    this.size = const Size(72, 46),
  });

  final T value;
  final Map<T, String> options;
  final Widget Function(T) preview;
  final ValueChanged<T> onChanged;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(GlassMetrics.smallRadius);
    return Wrap(
      spacing: GlassMetrics.space12,
      runSpacing: GlassMetrics.space12,
      alignment: WrapAlignment.center,
      children: [
        for (final MapEntry(key: item, value: name) in options.entries)
          NativeGlassButtonFeedback(
            enabled: true,
            radius: GlassMetrics.smallRadius,
            child: TextButton(
              onPressed: () => onChanged(item),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                shape: RoundedRectangleBorder(borderRadius: radius),
              ),
              child: Semantics(
                label: name,
                selected: item == value,
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: GlassMetrics.space4,
                  children: [
                    Container(
                      width: size.width,
                      height: size.height,
                      foregroundDecoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(
                          color: item == value
                              ? NativeGlassTheme.accentOf(context)
                              : AppColors.edge(dark),
                          width: item == value
                              ? 2
                              : GlassMetrics.groupBorderWidth,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: radius,
                        child: preview(item),
                      ),
                    ),
                    Text(
                      name,
                      style: theme.textTheme.labelSmall!.copyWith(
                        color: item == value
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.onSurfaceVariant,
                        fontWeight: item == value
                            ? theme.textTheme.labelSmall!.fontWeight
                            : theme.textTheme.bodyMedium!.fontWeight,
                        height: 14 / GlassMetrics.microFont,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class NativeGlassSegments<T> extends StatefulWidget {
  const NativeGlassSegments({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icons = const {},
  });
  final T value;
  final Map<T, String> options;
  final Map<T, IconData> icons;
  final ValueChanged<T> onChanged;

  @override
  State<NativeGlassSegments<T>> createState() => _NativeGlassSegmentsState<T>();
}

class _NativeGlassSegmentsState<T> extends State<NativeGlassSegments<T>> {
  final _stackKey = GlobalKey();
  late List<GlobalKey> _itemKeys = _makeKeys(widget.options.length);
  List<({double left, double width})>? _rects;
  bool _measureScheduled = false;

  static List<GlobalKey> _makeKeys(int count) =>
      List.generate(count, (_) => GlobalKey());

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant NativeGlassSegments<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.options.length != oldWidget.options.length) {
      _itemKeys = _makeKeys(widget.options.length);
      _rects = null;
      _scheduleMeasure();
      return;
    }
    if (widget.value != oldWidget.value ||
        !_sameOptions(oldWidget.options, widget.options) ||
        !_sameIcons(oldWidget.icons, widget.icons)) {
      _scheduleMeasure();
    }
  }

  static bool _sameOptions<K>(Map<K, String> a, Map<K, String> b) {
    if (a.length != b.length) return false;
    final itA = a.entries.iterator;
    final itB = b.entries.iterator;
    while (itA.moveNext() && itB.moveNext()) {
      if (itA.current.key != itB.current.key ||
          itA.current.value != itB.current.value) {
        return false;
      }
    }
    return true;
  }

  static bool _sameIcons<K>(Map<K, IconData> a, Map<K, IconData> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      _measure();
    });
  }

  void _measure() {
    if (!mounted) return;
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null || !stackBox.hasSize) return;
    final measured = <({double left, double width})>[];
    for (final key in _itemKeys) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final topLeft = stackBox.globalToLocal(box.localToGlobal(Offset.zero));
      measured.add((left: topLeft.dx, width: box.size.width));
    }
    final existing = _rects;
    if (existing != null && existing.length == measured.length) {
      var identical = true;
      for (var i = 0; i < measured.length; i++) {
        if ((existing[i].left - measured[i].left).abs() > 0.01 ||
            (existing[i].width - measured[i].width).abs() > 0.01) {
          identical = false;
          break;
        }
      }
      if (identical) return;
    }
    setState(() => _rects = measured);
  }

  T _hitOption(double dx, double defaultWidth) {
    final rects = _rects;
    if (rects != null && rects.length == widget.options.length) {
      for (var i = 0; i < rects.length; i++) {
        final rect = rects[i];
        if (dx >= rect.left && dx <= rect.left + rect.width) {
          return widget.options.keys.elementAt(i);
        }
      }
    }
    final index = (dx / defaultWidth).floor().clamp(
      0,
      widget.options.length - 1,
    );
    return widget.options.keys.elementAt(index);
  }

  @override
  Widget build(BuildContext context) {
    const inset = GlassMetrics.segmentTrackPadding;
    const height = GlassMetrics.segmentHeight;
    const radius = GlassMetrics.smallRadius;
    final width =
        GlassMetrics.appearanceSegmentWidth - inset * 2 / widget.options.length;
    final brightness = Theme.of(context).brightness;
    final colors = Theme.of(context).colorScheme;
    final reduced = AppMotion.reduced(context);
    final keys = widget.options.keys.toList();
    final selectedIndex = keys.indexOf(widget.value);
    final rects = _rects;
    final target = selectedIndex < 0
        ? null
        : (rects != null && selectedIndex < rects.length
              ? rects[selectedIndex]
              : (left: width * selectedIndex, width: width));

    Widget indicator(double left, double segmentWidth) => Positioned(
      left: left,
      top: 0,
      width: segmentWidth,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          key: const ValueKey('native-glass-segments-indicator'),
          decoration: NativeGlassTheme.faceDecoration(
            brightness,
            radius: radius,
            color: AppColors.segment(brightness == Brightness.dark),
          ),
        ),
      ),
    );

    return GestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.opaque,
      onTapUp: (event) =>
          widget.onChanged(_hitOption(event.localPosition.dx - inset, width)),
      child: SizedBox(
        height: GlassMetrics.hitSize,
        child: Center(
          widthFactor: 1,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: colors.onSurface.withValues(
                alpha: GlassMetrics.segmentTrackOpacity(
                  brightness == Brightness.dark,
                ),
              ),
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(inset),
              child: SizedBox(
                height: height,
                child: Stack(
                  key: _stackKey,
                  children: [
                    if (target != null && reduced)
                      indicator(target.left, target.width)
                    else if (target != null)
                      SingleMotionBuilder(
                        value: target.left,
                        motion: AppMotion.bouncy(context),
                        builder: (context, animatedLeft, _) =>
                            SingleMotionBuilder(
                              value: target.width,
                              motion: AppMotion.bouncy(context),
                              builder: (context, animatedWidth, _) =>
                                  indicator(animatedLeft, animatedWidth),
                            ),
                      ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (index, option)
                            in widget.options.entries.indexed)
                          ConstrainedBox(
                            key: _itemKeys[index],
                            constraints: BoxConstraints(
                              minWidth: width,
                              minHeight: height,
                              maxHeight: height,
                            ),
                            child: Semantics(
                              selected: widget.value == option.key,
                              inMutuallyExclusiveGroup: true,
                              child: NativeGlassButtonFeedback(
                                radius: radius,
                                enabled: true,
                                hoverFeedback: true,
                                child: TextButton(
                                  onPressed: () => widget.onChanged(option.key),
                                  style: TextButton.styleFrom(
                                    overlayColor: Colors.transparent,
                                    minimumSize: Size(width, height),
                                    maximumSize: Size(double.infinity, height),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    foregroundColor: widget.value == option.key
                                        ? colors.onSurface
                                        : colors.onSurfaceVariant,
                                    textStyle: Theme.of(context)
                                        .textTheme
                                        .bodyMedium!
                                        .copyWith(
                                          fontWeight: widget.value == option.key
                                              ? FontWeight.w600
                                              : null,
                                        ),
                                    backgroundColor: Colors.transparent,
                                    shape: RoundedSuperellipseBorder(
                                      borderRadius: BorderRadius.circular(
                                        radius,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      if (widget.icons[option.key] != null) ...[
                                        LineIcon(
                                          widget.icons[option.key],
                                          size: GlassMetrics.icon,
                                        ),
                                        const SizedBox(
                                          width: GlassMetrics.iconGap,
                                        ),
                                      ],
                                      Text(option.value),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class NativeGlassSwitch extends StatefulWidget {
  const NativeGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.busy = false,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
  final bool busy;

  @override
  State<NativeGlassSwitch> createState() => _NativeGlassSwitchState();
}

class _NativeGlassSwitchState extends State<NativeGlassSwitch> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  void _toggle() => widget.onChanged?.call(!widget.value);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = widget.onChanged != null;
    final accent = NativeGlassTheme.accentOf(context);
    final accentFill = NativeGlassTheme.accentFillOf(context);
    final reduced = AppMotion.reduced(context);
    final duration = reduced ? Duration.zero : GlassMetrics.transition;
    final Border? border;
    if (_focused && enabled) {
      border = Border.all(color: accent, width: GlassMetrics.focusRingWidth);
    } else if (_hovered && enabled) {
      border = Border.all(
        color: colors.onSurface.withValues(alpha: 0.28),
        width: 1,
      );
    } else {
      border = null;
    }
    return Semantics(
      label: widget.label,
      toggled: widget.value,
      enabled: enabled,
      onTap: enabled ? _toggle : null,
      child: FocusableActionDetector(
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        enabled: enabled,
        onFocusChange: (focused) =>
            setState(() => _focused = focused && FocusVisibility.fromKeyboard),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _toggle();
              return null;
            },
          ),
        },
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: Listener(
            onPointerDown: (_) {
              if (enabled) setState(() => _pressed = true);
            },
            onPointerUp: (_) => setState(() => _pressed = false),
            onPointerCancel: (_) => setState(() => _pressed = false),
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTap: enabled ? _toggle : null,
              child: SizedBox(
                width: GlassMetrics.switchWidth,
                height: GlassMetrics.hitSize,
                child: Center(
                  child: Opacity(
                    opacity: enabled ? 1 : 0.38,
                    child: BusyRing(
                      active: widget.busy,
                      color: accent,
                      radius:
                          GlassMetrics.switchHeight / 2 +
                          MotionMetrics.busyRingOutset,
                      child: AnimatedContainer(
                        duration: duration,
                        width: GlassMetrics.switchWidth,
                        height: GlassMetrics.switchHeight,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: widget.value
                              ? accentFill
                              : colors.outlineVariant,
                          borderRadius: BorderRadius.circular(
                            GlassMetrics.switchHeight / 2,
                          ),
                        ),
                        foregroundDecoration: border == null
                            ? null
                            : BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  GlassMetrics.switchHeight / 2,
                                ),
                                border: border,
                              ),
                        child: SingleMotionBuilder(
                          value: widget.value ? 1.0 : 0.0,
                          motion: AppMotion.bouncy(context),
                          builder: (context, progress, _) =>
                              SingleMotionBuilder(
                                value: _pressed && enabled && !reduced
                                    ? GlassMetrics.switchThumbPressedWidth
                                    : GlassMetrics.switchThumb,
                                motion: AppMotion.bouncy(context),
                                builder: (context, thumbWidth, _) {
                                  const innerSpan =
                                      GlassMetrics.switchWidth - 4;
                                  final maxLeft = innerSpan - thumbWidth;
                                  final left = (maxLeft * progress).clamp(
                                    -1.5,
                                    maxLeft + 1.5,
                                  );
                                  return Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Positioned(
                                        left: left,
                                        top: 0,
                                        child: SizedBox(
                                          width: thumbWidth,
                                          height: GlassMetrics.switchThumb,
                                          child: DecoratedBox(
                                            key: const ValueKey(
                                              'native-glass-switch-thumb',
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    GlassMetrics.switchThumb /
                                                        2,
                                                  ),
                                              border: Border.all(
                                                color: Colors.black.withValues(
                                                  alpha: 0.12,
                                                ),
                                                width: 0.5,
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.18),
                                                  blurRadius: 3,
                                                  offset: const Offset(0, 1),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
