part of 'app_motion.dart';

class InviteCue extends StatefulWidget {
  const InviteCue({
    super.key,
    required this.active,
    required this.child,
    this.radius = GlassMetrics.controlRadius,
    this.color,
  });

  final bool active;
  final Widget child;
  final double radius;
  final Color? color;

  @override
  State<InviteCue> createState() => _InviteCueState();
}

class _InviteCueState extends State<InviteCue>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: MotionMetrics.inviteDuration,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant InviteCue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _syncAnimation();
  }

  void _syncAnimation() {
    if (widget.active && !AppMotion.reduced(context)) {
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildLayered(
    BuildContext context, {
    required double t,
    required bool staticGlow,
    required Color accent,
    required Widget child,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final glowScaleX = staticGlow ? 0.98 : 0.86 + 0.18 * t;
    final glowFillAlpha = staticGlow ? 0.24 : 0.16 + 0.24 * t;
    final glowShadowAlpha = staticGlow ? 0.32 : 0.28 + 0.36 * t;
    final glowBlur = staticGlow ? 11.0 : 10.0 + 4.0 * t;
    final lift = staticGlow ? 0.0 : MotionMetrics.inviteLift * t;
    final scale = staticGlow
        ? 1.0
        : 1.0 + (MotionMetrics.invitePeakScale - 1.0) * t;
    final liftShadowAlpha = dark
        ? (staticGlow ? 0.30 : 0.26 + 0.12 * t)
        : (staticGlow ? 0.10 : 0.08 + 0.06 * t);
    final liftShadowBlur = staticGlow ? 5.0 : 4.0 + 3.0 * t;
    final liftShadowOffsetY = staticGlow ? 2.0 : 1.5 + 1.5 * t;

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Positioned(
          left: 4,
          right: 4,
          bottom: -3,
          height: 10,
          child: IgnorePointer(
            child: Transform.scale(
              scaleX: glowScaleX,
              scaleY: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: accent.withValues(alpha: glowFillAlpha),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: glowShadowAlpha),
                      blurRadius: glowBlur,
                      spreadRadius: 0.5,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Transform.translate(
          offset: Offset(0, -lift),
          child: Transform.scale(
            scale: scale,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(widget.radius),
                ),
                shadows: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: liftShadowAlpha),
                    blurRadius: liftShadowBlur,
                    offset: Offset(0, liftShadowOffsetY),
                  ),
                ],
              ),
              child: child,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    final accent = widget.color ?? Theme.of(context).colorScheme.primary;
    if (AppMotion.reduced(context)) {
      return _buildLayered(
        context,
        t: 0,
        staticGlow: true,
        accent: accent,
        child: widget.child,
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => _buildLayered(
        context,
        t: Curves.easeInOutCubic.transform(_controller.value),
        staticGlow: false,
        accent: accent,
        child: child!,
      ),
    );
  }
}
