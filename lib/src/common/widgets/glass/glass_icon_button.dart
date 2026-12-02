import 'package:flutter/material.dart';

import '../../constants/style/glass_metrics.dart';
import '../../constants/style/motion_metrics.dart';
import '../motion/app_motion.dart';
import '../feedback/app_tooltip.dart';
import 'native_glass.dart';

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.visual = GlassMetrics.iconButton,
    this.radius = GlassMetrics.iconButtonRadius,
    this.iconSize = GlassMetrics.iconButtonIcon,
    this.material = false,
    this.busy = false,
    this.tooltipAbove = true,
  });

  final Key? buttonKey;
  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final double visual;
  final double radius;
  final double iconSize;
  final bool material;
  final bool busy;
  final bool tooltipAbove;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final button = NativeGlassButtonFeedback(
      radius: radius,
      enabled: onPressed != null,
      child: AppTooltip(
        message: tooltip,
        preferAbove: tooltipAbove,
        child: IconButton(
          key: buttonKey,
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tight(Size.square(visual)),
          iconSize: iconSize,
          style: ButtonStyle(
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? colors.onSurface.withValues(alpha: 0.38)
                  : states.contains(WidgetState.hovered)
                  ? colors.onSurface
                  : colors.onSurfaceVariant,
            ),
          ),
          icon: icon,
        ),
      ),
    );
    return SizedBox.square(
      dimension: GlassMetrics.hitSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTap: onPressed,
            ),
          ),
          SizedBox.square(
            dimension: visual,
            child: material
                ? NativeGlassSurface(
                    material: true,
                    radius: radius,
                    busy: busy,
                    child: button,
                  )
                : BusyRing(
                    active: busy,
                    color: NativeGlassTheme.accentOf(context),
                    radius: radius + MotionMetrics.busyRingOutset,
                    child: button,
                  ),
          ),
        ],
      ),
    );
  }
}

class GlassIconActions extends StatelessWidget {
  const GlassIconActions({super.key, required this.children});

  final List<Widget> children;

  static const _outset = (GlassMetrics.hitSize - GlassMetrics.iconButton) / 2;

  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: const Offset(_outset, 0),
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
  );
}
