part of 'native_glass.dart';

class NativeGlassRowIcon extends StatelessWidget {
  const NativeGlassRowIcon({super.key, required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LineIcon(
      icon,
      size: GlassMetrics.rowIconSize,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class NativeGlassKeycaps extends StatelessWidget {
  const NativeGlassKeycaps({super.key, required this.tokens});

  final List<String> tokens;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final fill = dark
        ? Colors.white.withValues(alpha: 0.11)
        : Colors.white.withValues(alpha: 0.94);
    final border = dark
        ? Colors.white.withValues(alpha: 0.18)
        : Colors.black.withValues(alpha: 0.13);
    final edgeShadow = dark
        ? Colors.black.withValues(alpha: 0.50)
        : Colors.black.withValues(alpha: 0.09);

    return Semantics(
      label: tokens.join(' '),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < tokens.length; i++) ...[
            if (i > 0) const SizedBox(width: GlassMetrics.keycapGap),
            ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: GlassMetrics.keycapMinWidth,
                minHeight: GlassMetrics.keycapHeight,
                maxHeight: GlassMetrics.keycapHeight,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(
                    GlassMetrics.keycapRadius,
                  ),
                  border: Border.all(
                    color: border,
                    width: GlassMetrics.groupBorderWidth,
                  ),
                  boxShadow: [
                    BoxShadow(color: edgeShadow, offset: const Offset(0, 1.5)),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      tokens[i],
                      style: TextStyle(
                        fontSize: GlassMetrics.microFont,
                        height: 1,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class NativeGlassSettingRow extends StatelessWidget {
  const NativeGlassSettingRow({
    super.key,
    required this.title,
    required this.child,
    this.caption,
    this.leading,
    this.captionWarning = false,
  });
  final String title;
  final String? caption;
  final Widget child;
  final Widget? leading;
  final bool captionWarning;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final label = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title),
          if (caption != null)
            Text(
              caption!,
              style: Theme.of(context).textTheme.bodySmall!.copyWith(
                color: captionWarning
                    ? AppColors.warning(
                        Theme.of(context).brightness == Brightness.dark,
                      )
                    : null,
              ),
            ),
        ],
      );
      final titleWithIcon = leading == null
          ? label
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                leading!,
                const SizedBox(width: GlassMetrics.rowIconGap),
                Expanded(child: label),
              ],
            );
      return ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: caption == null
              ? GlassMetrics.rowHeight
              : GlassMetrics.captionRowHeight,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            vertical: caption == null ? 0 : GlassMetrics.space8,
          ),
          child: constraints.maxWidth < 416
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (leading == null)
                      label
                    else
                      Row(
                        children: [
                          leading!,
                          const SizedBox(width: GlassMetrics.rowIconGap),
                          Expanded(child: label),
                        ],
                      ),
                    const SizedBox(height: 8),
                    child,
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: titleWithIcon),
                    const SizedBox(width: 16),
                    child,
                  ],
                ),
        ),
      );
    },
  );
}

enum NativeGlassStatusTone {
  done,
  pending,
  failed,
  absent,
  checking,
  transcript,
  audio,
}

class NativeGlassStatus extends StatelessWidget {
  const NativeGlassStatus({super.key, required this.tone, required this.label});

  const NativeGlassStatus.permission({super.key, required bool granted})
    : tone = granted
          ? NativeGlassStatusTone.done
          : NativeGlassStatusTone.pending,
      label = granted ? '已开启' : '未开启';

  final NativeGlassStatusTone tone;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final (icon, color) = switch (tone) {
      NativeGlassStatusTone.done => (
        LucideIcons.check,
        AppColors.success(dark),
      ),
      NativeGlassStatusTone.pending => (
        LucideIcons.triangleAlert,
        AppColors.warning(dark),
      ),
      NativeGlassStatusTone.failed => (
        LucideIcons.circleAlert,
        theme.colorScheme.error,
      ),
      NativeGlassStatusTone.absent => (
        LucideIcons.circleMinus,
        AppColors.onSurfaceTertiary(dark),
      ),
      NativeGlassStatusTone.transcript => (
        LucideIcons.fileText,
        theme.colorScheme.onSurfaceVariant,
      ),
      NativeGlassStatusTone.audio => (
        LucideIcons.mic,
        theme.colorScheme.onSurfaceVariant,
      ),
      NativeGlassStatusTone.checking => (
        null,
        theme.colorScheme.onSurfaceVariant,
      ),
    };
    return Semantics(
      container: true,
      label: label,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon == null)
              const SizedBox.square(
                dimension: GlassMetrics.statusIcon,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              LineIcon(icon, size: GlassMetrics.statusIcon, color: color),
            const SizedBox(width: GlassMetrics.statusGap),
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.bodySmall!.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NativeGlassIconLabel extends StatelessWidget {
  const NativeGlassIconLabel({
    super.key,
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final Widget label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      LineIcon(icon, size: GlassMetrics.icon),
      const SizedBox(width: GlassMetrics.iconGap),
      Flexible(child: label),
    ],
  );
}

class NativeGlassGroup extends StatelessWidget {
  const NativeGlassGroup({
    super.key,
    required this.children,
    this.title,
    this.bottomSpacing = GlassMetrics.groupGap,
    this.dividerIndent = GlassMetrics.rowIconSize + GlassMetrics.rowIconGap,
  });
  final List<Widget> children;
  final String? title;
  final double dividerIndent;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final line = AppColors.hairline(dark);
    final card = DecoratedBox(
      decoration: ShapeDecoration(
        color: AppColors.face(dark),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(GlassMetrics.groupRadius),
          side: BorderSide(color: line, width: GlassMetrics.groupBorderWidth),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: GlassMetrics.panelPadding,
            vertical: GlassMetrics.groupPaddingY,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: GlassMetrics.groupDividerThickness,
                    thickness: GlassMetrics.groupDividerThickness,
                    indent: dividerIndent,
                    color: line,
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: title == null
          ? card
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(
                    left: GlassMetrics.groupHeaderIndent,
                    bottom: GlassMetrics.groupHeaderGap,
                  ),
                  child: GlassText.eyebrow(title!),
                ),
                card,
              ],
            ),
    );
  }
}

typedef NativeGlassSidebarSection<T> = ({
  String title,
  IconData icon,
  T? value,
  Map<T, String> children,
});

typedef NativeGlassSidebarFooter = ({
  String label,
  IconData icon,
  VoidCallback onPressed,
});

class NativeGlassSidebar<T> extends StatelessWidget {
  const NativeGlassSidebar({
    super.key,
    required this.value,
    required this.sections,
    required this.onChanged,
    this.footers = const [],
    this.selectedRowKey,
    this.topPadding = GlassMetrics.sidebarPadding,
  });
  final T value;
  final List<NativeGlassSidebarSection<T>> sections;
  final List<NativeGlassSidebarFooter> footers;
  final Key? selectedRowKey;
  final ValueChanged<T> onChanged;
  final double topPadding;

  ({double top, double height})? _selectedGeometry() {
    var top = 0.0;
    for (final section in sections) {
      if (section.value != null && section.value == value) {
        return (top: top, height: GlassMetrics.sidebarSectionHeight);
      }
      top += GlassMetrics.sidebarSectionHeight;
      for (final child in section.children.keys) {
        if (child == value) {
          return (top: top, height: GlassMetrics.sidebarItemHeight);
        }
        top += GlassMetrics.sidebarItemHeight;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selectedGeometry();
    final reduced = AppMotion.reduced(context);
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final section in sections) ...[
          _row(
            context,
            height: GlassMetrics.sidebarSectionHeight,
            indent: 0,
            icon: section.icon,
            label: section.title,
            bold: true,
            target: section.value,
          ),
          for (final child in section.children.entries)
            _row(
              context,
              height: GlassMetrics.sidebarItemHeight,
              indent: GlassMetrics.sidebarItemIndent - GlassMetrics.space8,
              label: child.value,
              target: child.key,
            ),
        ],
      ],
    );
    Widget indicator(double top, double height) {
      final accentFill = NativeGlassTheme.accentFillOf(context);
      return Positioned(
        left: GlassMetrics.sidebarPadding,
        right: GlassMetrics.sidebarPadding,
        top: top,
        height: height,
        child: IgnorePointer(
          child: DecoratedBox(
            key: const ValueKey('native-glass-sidebar-indicator'),
            decoration: ShapeDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.lerp(accentFill, Colors.white, 0.08)!,
                  accentFill,
                ],
              ),
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
                side: BorderSide(
                  color: Colors.white.withValues(alpha: 0.22),
                  width: GlassMetrics.groupBorderWidth,
                ),
              ),
              shadows: [
                BoxShadow(
                  color: accentFill.withValues(alpha: 0.28),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: GlassMetrics.sidebarWidth,
        height: double.infinity,
        foregroundDecoration: BoxDecoration(
          border: Border(
            right: BorderSide(
              color: AppColors.hairline(
                Theme.of(context).brightness == Brightness.dark,
              ),
              width: GlassMetrics.groupBorderWidth,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.only(
                  top: topPadding,
                  bottom: GlassMetrics.sidebarPadding,
                ),
                children: [
                  Stack(
                    children: [
                      if (selection != null && reduced)
                        indicator(selection.top, selection.height)
                      else if (selection != null)
                        SingleMotionBuilder(
                          value: selection.top,
                          motion: AppMotion.bouncy(context),
                          builder: (context, animatedTop, _) =>
                              SingleMotionBuilder(
                                value: selection.height,
                                motion: AppMotion.bouncy(context),
                                builder: (context, animatedHeight, _) =>
                                    indicator(animatedTop, animatedHeight),
                              ),
                        ),
                      rows,
                    ],
                  ),
                ],
              ),
            ),
            if (footers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(
                  top: GlassMetrics.space8,
                  bottom: GlassMetrics.sidebarPadding,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final footer in footers)
                      _row(
                        context,
                        height: GlassMetrics.sidebarItemHeight,
                        indent: 0,
                        icon: footer.icon,
                        label: footer.label,
                        onPressed: footer.onPressed,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required double height,
    required double indent,
    required String label,
    IconData? icon,
    bool bold = false,
    T? target,
    VoidCallback? onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    final selected = target != null && target == value;
    final foreground = selected
        ? NativeGlassTheme.onAccentOf(context)
        : bold
        ? colors.onSurface
        : colors.onSurfaceVariant;
    final action =
        onPressed ?? (target == null ? null : () => onChanged(target));
    final content = Row(
      children: [
        if (icon != null) ...[
          LineIcon(icon, size: GlassMetrics.icon, color: foreground),
          const SizedBox(width: GlassMetrics.space8),
        ],
        Expanded(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null,
          ),
        ),
      ],
    );
    final Widget row;
    if (action == null) {
      row = SizedBox(
        height: height,
        child: Padding(
          padding: EdgeInsets.only(left: indent + GlassMetrics.space8),
          child: content,
        ),
      );
    } else {
      row = Semantics(
        selected: target == null ? null : selected,
        child: NativeGlassButtonFeedback(
          radius: GlassMetrics.controlRadius,
          enabled: true,
          hoverFeedback: true,
          pressScale: InteractionMetrics.rowPressedScale,
          child: TextButton(
            onPressed: action,
            style: TextButton.styleFrom(
              overlayColor: Colors.transparent,
              minimumSize: Size.fromHeight(height),
              fixedSize: Size.fromHeight(height),
              padding: EdgeInsets.only(left: indent + GlassMetrics.space8),
              alignment: Alignment.centerLeft,
              foregroundColor: foreground,
              backgroundColor: Colors.transparent,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
              ),
            ),
            child: content,
          ),
        ),
      );
    }
    return Padding(
      key: selected ? selectedRowKey : null,
      padding: const EdgeInsets.symmetric(
        horizontal: GlassMetrics.sidebarPadding,
      ),
      child: row,
    );
  }
}

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.radius = GlassMetrics.controlRadius,
    this.padding,
    this.borderColor,
    this.borderWidth = GlassMetrics.groupBorderWidth,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final Color? borderColor;
  final double borderWidth;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: AppColors.face(dark),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(
            color: borderColor ?? AppColors.hairline(dark),
            width: borderWidth,
          ),
        ),
      ),
      child: content,
    );
  }
}

enum _GlassButtonKind { primary, secondary, text }

class GlassButton extends StatelessWidget {
  const GlassButton.primary({
    super.key,
    this.buttonKey,
    this.focusNode,
    required this.onPressed,
    required this.child,
    this.style,
    this.busy = false,
    this.radius,
  }) : _kind = _GlassButtonKind.primary;

  const GlassButton.secondary({
    super.key,
    this.buttonKey,
    this.focusNode,
    required this.onPressed,
    required this.child,
    this.style,
    this.busy = false,
    this.radius,
  }) : _kind = _GlassButtonKind.secondary;

  const GlassButton.text({
    super.key,
    this.buttonKey,
    this.focusNode,
    required this.onPressed,
    required this.child,
    this.style,
    this.busy = false,
    this.radius,
  }) : _kind = _GlassButtonKind.text;

  final Key? buttonKey;
  final FocusNode? focusNode;
  final VoidCallback? onPressed;
  final Widget child;
  final ButtonStyle? style;
  final bool busy;
  final double? radius;
  final _GlassButtonKind _kind;

  @override
  Widget build(BuildContext context) {
    final button = switch (_kind) {
      _GlassButtonKind.primary => FilledButton(
        key: buttonKey,
        focusNode: focusNode,
        style: style,
        onPressed: onPressed,
        child: child,
      ),
      _GlassButtonKind.secondary => OutlinedButton(
        key: buttonKey,
        focusNode: focusNode,
        style: style,
        onPressed: onPressed,
        child: child,
      ),
      _GlassButtonKind.text => TextButton(
        key: buttonKey,
        focusNode: focusNode,
        style: style,
        onPressed: onPressed,
        child: child,
      ),
    };
    return NativeGlassSurface(
      material: true,
      busy: busy,
      radius: radius,
      child: button,
    );
  }
}

class ShortcutRecordRow extends StatelessWidget {
  const ShortcutRecordRow({
    super.key,
    required this.title,
    required this.shortcut,
    required this.isRecording,
    required this.disabled,
    required this.onRecord,
    this.leading,
    this.invite = false,
    this.recordingLabel = '请按下组合键，Esc 取消…',
    this.trailing,
  });

  final String title;
  final Shortcut? shortcut;
  final bool isRecording;
  final bool disabled;
  final VoidCallback onRecord;
  final Widget? leading;
  final bool invite;
  final String recordingLabel;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final button = GlassButton.secondary(
      buttonKey: ValueKey(title),
      busy: isRecording,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(
          GlassMetrics.shortcutButtonMinWidth,
          GlassMetrics.buttonHeight,
        ),
      ),
      onPressed: disabled ? null : onRecord,
      child: NativeGlassIconLabel(
        icon: LucideIcons.keyboard,
        label: isRecording
            ? Text(recordingLabel)
            : shortcut == null
            ? Text(
                '未设置',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            : NativeGlassKeycaps(tokens: shortcutTokens(shortcut!)),
      ),
    );
    final cued = invite && !isRecording
        ? InviteCue(
            active: true,
            color: NativeGlassTheme.accentOf(context),
            child: button,
          )
        : button;
    return NativeGlassSettingRow(
      title: title,
      leading: leading,
      child: trailing == null
          ? cued
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                cued,
                const SizedBox(width: GlassMetrics.space8),
                trailing!,
              ],
            ),
    );
  }
}
