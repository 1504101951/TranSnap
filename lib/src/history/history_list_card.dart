import 'package:material_ui/material_ui.dart';

import '../common/constants/style/glass_metrics.dart';
import '../common/constants/style/interaction_metrics.dart';
import '../common/widgets/motion/app_motion.dart';
import '../common/widgets/feedback/app_tooltip.dart';
import '../common/widgets/feedback/focus_visibility.dart';
import '../common/constants/style/app_colors.dart';

class HistoryGroupCard extends StatelessWidget {
  const HistoryGroupCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final line = AppColors.hairline(dark);
    return DecoratedBox(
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
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: GlassMetrics.groupDividerThickness,
                    thickness: GlassMetrics.groupDividerThickness,
                    color: line,
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class HistoryHoverIconButton extends StatefulWidget {
  const HistoryHoverIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.semanticsLabel,
    this.busy = false,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final String? semanticsLabel;
  final bool busy;

  @override
  State<HistoryHoverIconButton> createState() => _HistoryHoverIconButtonState();
}

class _HistoryHoverIconButtonState extends State<HistoryHoverIconButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null && !widget.busy;
    final fill = InteractionMetrics.layer(
      colors,
      hovered: enabled && (_hovered || _focused),
      pressed: enabled && _pressed,
    );

    return Semantics(
      label: widget.semanticsLabel,
      button: true,
      enabled: enabled,
      child: AppTooltip(
        message: widget.tooltip,
        child: SizedBox.square(
          dimension: GlassMetrics.hitSize,
          child: InkWell(
            onTap: enabled ? widget.onPressed : null,
            onHover: (value) => setState(() => _hovered = value),
            onHighlightChanged: (value) => setState(() => _pressed = value),
            onFocusChange: (value) => setState(
              () => _focused = value && FocusVisibility.fromKeyboard,
            ),
            borderRadius: BorderRadius.circular(GlassMetrics.iconButtonRadius),
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            splashColor: Colors.transparent,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(
                    GlassMetrics.iconButtonRadius,
                  ),
                  border: _focused
                      ? Border.all(
                          color: colors.primary,
                          width: GlassMetrics.focusRingWidth,
                        )
                      : null,
                ),
                child: SizedBox.square(
                  dimension: GlassMetrics.iconButton,
                  child: Center(
                    child: IconTheme(
                      data: IconThemeData(
                        size: GlassMetrics.iconButtonIcon,
                        color: enabled
                            ? colors.onSurfaceVariant
                            : colors.onSurfaceVariant.withValues(alpha: 0.38),
                      ),
                      child: widget.icon,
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

class HistoryHoverRow extends StatefulWidget {
  const HistoryHoverRow({super.key, required this.builder});

  final Widget Function(BuildContext context, bool showActions) builder;

  @override
  State<HistoryHoverRow> createState() => _HistoryHoverRowState();
}

class _HistoryHoverRowState extends State<HistoryHoverRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final visible = _hovered || _focused;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        skipTraversal: true,
        onFocusChange: (hasFocus) {
          if (_focused != hasFocus) setState(() => _focused = hasFocus);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: widget.builder(context, visible),
        ),
      ),
    );
  }
}

class HistoryHoverActions extends StatelessWidget {
  const HistoryHoverActions({
    super.key,
    required this.visible,
    required this.child,
    required this.metadata,
    this.alignment = Alignment.topRight,
  });

  final bool visible;
  final Widget child;
  final Widget metadata;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.reduced(context)
        ? Duration.zero
        : GlassMetrics.transition;
    return Stack(
      alignment: alignment,
      children: [
        Opacity(opacity: visible ? 0 : 1, child: metadata),
        AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: duration,
          child: IgnorePointer(ignoring: !visible, child: child),
        ),
      ],
    );
  }
}
