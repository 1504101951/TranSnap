part of 'app_motion.dart';

class RecordingPulseIcon extends StatefulWidget {
  const RecordingPulseIcon({
    super.key,
    this.countdown,
    this.active = false,
    this.paused = false,
    this.pulseKey,
    this.size = 14,
  });

  final int? countdown;
  final bool active;
  final bool paused;
  final Object? pulseKey;
  final double size;

  @override
  State<RecordingPulseIcon> createState() => _RecordingPulseIconState();
}

class _RecordingPulseIconState extends State<RecordingPulseIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: MotionMetrics.recordingPulseDuration,
      value: 1.0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.active && !widget.paused && !AppMotion.reduced(context)) {
      _pulseController.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(RecordingPulseIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (AppMotion.reduced(context)) {
      _pulseController.value = 1.0;
      return;
    }
    if (widget.active &&
        !widget.paused &&
        (oldWidget.pulseKey != widget.pulseKey ||
            !oldWidget.active ||
            oldWidget.paused)) {
      _pulseController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduced = AppMotion.reduced(context);
    if (widget.countdown case final int seconds) {
      final badge = SizedBox.square(
        dimension: widget.size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.primary.withValues(alpha: 0.14),
            border: Border.all(
              color: colors.primary.withValues(alpha: 0.55),
              width: 1.2,
            ),
          ),
          child: Center(
            child: Text(
              '$seconds',
              style: TextStyle(
                fontSize: GlassMetrics.badgeFont,
                fontWeight: FontWeight.w700,
                height: 1,
                color: colors.primary,
              ),
            ),
          ),
        ),
      );
      if (reduced) return badge;
      return SingleMotionBuilder(
        key: ValueKey('countdown-$seconds'),
        from: 0.58,
        value: 1.0,
        motion: AppMotion.bouncy(context),
        child: badge,
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
      );
    }

    final dotColor = widget.paused
        ? colors.onSurfaceVariant
        : widget.active
        ? SystemHues.red
        : colors.primary;
    return SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, _) => CustomPaint(
          painter: _RecordingDotPainter(
            progress: reduced ? 1.0 : _pulseController.value,
            pulsing: widget.active && !widget.paused && !reduced,
            color: dotColor,
          ),
        ),
      ),
    );
  }
}

class _RecordingDotPainter extends CustomPainter {
  const _RecordingDotPainter({
    required this.progress,
    required this.pulsing,
    required this.color,
  });

  final double progress;
  final bool pulsing;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    if (pulsing && progress < 1.0) {
      final waveR = size.shortestSide * (0.28 + progress * 0.28);
      final opacity = (1.0 - progress).clamp(0.0, 1.0) * 0.6;
      canvas.drawCircle(
        center,
        waveR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = color.withValues(alpha: opacity),
      );
    }
    canvas.drawCircle(center, size.shortestSide * 0.26, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_RecordingDotPainter old) =>
      old.progress != progress || old.pulsing != pulsing || old.color != color;
}

class BusyRing extends StatefulWidget {
  const BusyRing({
    super.key,
    required this.child,
    required this.active,
    required this.color,
    this.radius = MotionMetrics.busyRingRadius,
  });

  final Widget child;
  final bool active;
  final Color color;
  final double radius;

  @override
  State<BusyRing> createState() => _BusyRingState();
}

class _BusyRingState extends State<BusyRing> with TickerProviderStateMixin {
  late final _flow = AnimationController(
    vsync: this,
    duration: MotionMetrics.busyRingPeriod,
  );
  late final _finish = AnimationController(
    vsync: this,
    duration: MotionMetrics.busyRingFinish,
  );

  @override
  void initState() {
    super.initState();
    _finish.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = AppMotion.reduced(context);
    if (widget.active && !reduced) {
      if (!_flow.isAnimating) _flow.repeat();
    } else {
      _flow.stop();
      if (reduced) _finish.stop();
    }
  }

  @override
  void didUpdateWidget(covariant BusyRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduced = AppMotion.reduced(context);
    if (widget.active && !oldWidget.active) {
      _finish.reset();
      if (!reduced) _flow.repeat();
    } else if (!widget.active && oldWidget.active) {
      _flow.stop();
      if (!reduced) _finish.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    _finish.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    final visible = widget.active || (!reduced && _finish.isAnimating);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        if (visible)
          Positioned(
            left: -MotionMetrics.busyRingOutset,
            top: -MotionMetrics.busyRingOutset,
            right: -MotionMetrics.busyRingOutset,
            bottom: -MotionMetrics.busyRingOutset,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: Listenable.merge([_flow, _finish]),
                builder: (context, _) => CustomPaint(
                  painter: _BusyRingPainter(
                    color: widget.color,
                    radius: widget.radius,
                    phase: _flow.value,
                    arc: widget.active && !reduced
                        ? MotionMetrics.busyRingArc
                        : 1,
                    finish: widget.active ? 0 : _finish.value,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _BusyRingPainter extends CustomPainter {
  _BusyRingPainter({
    required this.color,
    required this.radius,
    required this.phase,
    required this.arc,
    required this.finish,
  });

  final Color color;
  final double radius;
  final double phase;
  final double arc;
  final double finish;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = 1 + (MotionMetrics.busyRingFinishScale - 1) * finish;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-size.width / 2, -size.height / 2);
    const inset = MotionMetrics.busyRingStroke / 2;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(inset),
          Radius.circular(radius),
        ),
      );
    final paint = Paint()
      ..color = color.withValues(alpha: color.a * (1 - finish))
      ..style = PaintingStyle.stroke
      ..strokeWidth = MotionMetrics.busyRingStroke
      ..strokeCap = StrokeCap.round;
    if (arc >= 1) {
      canvas.drawPath(path, paint);
    } else {
      for (final metric in path.computeMetrics()) {
        final start = metric.length * phase;
        final end = start + metric.length * arc;
        canvas.drawPath(
          metric.extractPath(start, math.min(end, metric.length)),
          paint,
        );
        if (end > metric.length) {
          canvas.drawPath(metric.extractPath(0, end - metric.length), paint);
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BusyRingPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.phase != phase ||
      oldDelegate.arc != arc ||
      oldDelegate.finish != finish;
}
