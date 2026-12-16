import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:motor/motor.dart';

import '../icon/line_icon.dart';
import '../../constants/style/glass_metrics.dart';
import '../../constants/style/motion_metrics.dart';
import '../../constants/translation/translation_phase.dart';
import '../../constants/style/app_colors.dart';

part 'optical_prism.dart';
part 'status_icons.dart';
part 'progress_icons.dart';
part 'char_reveal.dart';
part 'liquid_split.dart';
part 'invite_cue.dart';

abstract final class AppMotion {
  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static final bouncySpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: math
        .pow(
          2 * math.pi / (MotionMetrics.bouncyDuration.inMicroseconds / 1e6),
          2,
        )
        .toDouble(),
    ratio: MotionMetrics.bouncyDampingRatio,
  );

  static final settleSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: bouncySpring.stiffness,
    ratio: 1,
  );

  static Motion bouncy(BuildContext context) => reduced(context)
      ? const Motion.linear(Duration.zero)
      : const CupertinoMotion.bouncy(
          duration: MotionMetrics.bouncyDuration,
          extraBounce: MotionMetrics.bouncyExtraBounce,
          snapToEnd: true,
        );

  static Motion presence(BuildContext context) => reduced(context)
      ? const Motion.linear(Duration.zero)
      : const CupertinoMotion.snappy(
          duration: MotionMetrics.presenceDuration,
          extraBounce: MotionMetrics.presenceExtraBounce,
          snapToEnd: true,
        );

  static Widget iconSwitcher(BuildContext context, Widget child) =>
      AnimatedSwitcher(
        duration: reduced(context)
            ? Duration.zero
            : MotionMetrics.iconSwitchDuration,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(
              begin: MotionMetrics.iconSwitchFromScale,
              end: 1.0,
            ).animate(animation),
            child: AnimatedBuilder(
              animation: animation,
              child: child,
              builder: (context, child) {
                final sigma =
                    (1 - animation.value) * MotionMetrics.iconSwitchBlur;
                return sigma < 0.01
                    ? child!
                    : ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: sigma,
                          sigmaY: sigma,
                        ),
                        child: child,
                      );
              },
            ),
          ),
        ),
        child: child,
      );
}

class BouncyPresence extends StatefulWidget {
  const BouncyPresence({
    super.key,
    required this.child,
    this.fromScale = 0.92,
    this.quick = false,
  });

  final Widget child;
  final double fromScale;
  final bool quick;

  @override
  State<BouncyPresence> createState() => _BouncyPresenceState();
}

class _BouncyPresenceState extends State<BouncyPresence> {
  bool _settled = false;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return widget.child;
    return SingleMotionBuilder(
      from: widget.fromScale,
      value: 1.0,
      motion: widget.quick
          ? AppMotion.presence(context)
          : AppMotion.bouncy(context),
      onAnimationStatusChanged: (status) {
        if (status == AnimationStatus.completed && !_settled && mounted) {
          setState(() => _settled = true);
        } else if (status == AnimationStatus.forward && _settled && mounted) {
          setState(() => _settled = false);
        }
      },
      child: widget.child,
      builder: (context, value, target) {
        final effectiveScale = _settled ? 1.0 : value;
        final span = (1.0 - widget.fromScale).abs();
        final opacity = _settled || span < 0.001
            ? 1.0
            : ((value - widget.fromScale) / (1.0 - widget.fromScale)).clamp(
                0.0,
                1.0,
              );
        return Opacity(
          opacity: opacity,
          child: Transform.scale(scale: effectiveScale, child: target),
        );
      },
    );
  }
}

class _ControlledAnimate extends StatefulWidget {
  const _ControlledAnimate({
    required this.child,
    required this.effects,
    this.delay = Duration.zero,
    this.repeatCount = 1,
  });

  final Widget child;
  final List<Effect<dynamic>> effects;
  final Duration delay;
  final int repeatCount;

  @override
  State<_ControlledAnimate> createState() => _ControlledAnimateState();
}

class _ControlledAnimateState extends State<_ControlledAnimate>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _computeTotalDuration(widget.effects),
    );
    if (widget.delay <= Duration.zero) {
      _start();
    } else {
      _delayTimer = Timer(widget.delay, _start);
    }
  }

  static Duration _computeTotalDuration(List<Effect<dynamic>> effects) {
    var maxEnd = const Duration(milliseconds: 1);
    for (final effect in effects) {
      final end =
          (effect.delay ?? Duration.zero) +
          (effect.duration ?? Animate.defaultDuration);
      if (end > maxEnd) maxEnd = end;
    }
    return maxEnd;
  }

  void _start() {
    if (!mounted) return;
    if (widget.repeatCount > 1) {
      _controller.repeat(count: widget.repeatCount);
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = _controller.duration ?? const Duration(milliseconds: 1);
    final owner = Animate(child: widget.child);
    var current = widget.child;
    for (final effect in widget.effects) {
      final entry = EffectEntry(
        effect: effect,
        delay: effect.delay ?? Duration.zero,
        duration: effect.duration ?? total,
        curve: effect.curve ?? Curves.linear,
        owner: owner,
      );
      current = effect.build(context, current, _controller, entry);
    }
    return current;
  }
}

class GentleReveal extends StatelessWidget {
  const GentleReveal({
    super.key,
    required this.child,
    this.staggerIndex = 0,
    this.blur = true,
    this.shakeOnError = false,
  });

  final Widget child;
  final int staggerIndex;
  final bool blur;
  final bool shakeOnError;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return child;
    final delay = MotionMetrics.staggerStep * staggerIndex;
    if (shakeOnError) {
      return _ControlledAnimate(
        delay: delay,
        effects: const [
          FadeEffect(
            duration: MotionMetrics.gentleDuration,
            curve: Curves.easeOutCubic,
            begin: 0,
            end: 1,
          ),
          ShakeEffect(
            duration: MotionMetrics.shakeDuration,
            offset: Offset(MotionMetrics.shakeOffset, 0),
            rotation: 0,
          ),
        ],
        child: child,
      );
    }
    final effects = <Effect<dynamic>>[
      const FadeEffect(
        duration: MotionMetrics.gentleDuration,
        curve: Curves.easeOutCubic,
        begin: 0,
        end: 1,
      ),
      const SlideEffect(
        duration: MotionMetrics.gentleDuration,
        curve: Curves.easeOutCubic,
        begin: Offset(0, MotionMetrics.gentleSlideOffset),
        end: Offset.zero,
      ),
      if (blur)
        const BlurEffect(
          duration: MotionMetrics.gentleDuration,
          curve: Curves.easeOutCubic,
          begin: Offset(MotionMetrics.blurSigma, MotionMetrics.blurSigma),
          end: Offset.zero,
        ),
    ];
    return _ControlledAnimate(delay: delay, effects: effects, child: child);
  }
}

class GentleShimmerSkeleton extends StatelessWidget {
  const GentleShimmerSkeleton({super.key, this.lines = 3});

  final int lines;

  static const _widths = [0.92, 0.84, 0.46];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final base = colors.onSurface.withValues(alpha: 0.10);
    final highlight = colors.primary.withValues(alpha: 0.24);
    final bars = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: GlassMetrics.skeletonGap,
      children: [
        for (var i = 0; i < lines; i++)
          FractionallySizedBox(
            widthFactor: _widths[i % _widths.length],
            child: Container(
              height: GlassMetrics.skeletonHeight,
              decoration: BoxDecoration(
                color: base,
                borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
              ),
            ),
          ),
      ],
    );
    if (AppMotion.reduced(context)) return bars;
    return _ControlledAnimate(
      repeatCount: 60,
      effects: [
        ShimmerEffect(
          duration: MotionMetrics.shimmerDuration,
          color: highlight,
        ),
      ],
      child: bars,
    );
  }
}
