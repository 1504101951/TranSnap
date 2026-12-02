part of 'app_motion.dart';

class TranslationStatusIcon extends StatefulWidget {
  const TranslationStatusIcon({super.key, required this.phase, this.size = 14});

  final TranslationPhase phase;
  final double size;

  @override
  State<TranslationStatusIcon> createState() => _TranslationStatusIconState();
}

class _TranslationStatusIconState extends State<TranslationStatusIcon>
    with TickerProviderStateMixin {
  late final AnimationController _spinController;
  late final AnimationController _stateController;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: MotionMetrics.statusSpinDuration,
    );
    _stateController = AnimationController(
      vsync: this,
      duration: MotionMetrics.statusDrawDuration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncControllers(initial: true);
  }

  @override
  void didUpdateWidget(TranslationStatusIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase != widget.phase) {
      _syncControllers(initial: false);
    }
  }

  void _syncControllers({required bool initial}) {
    final reduced = AppMotion.reduced(context);
    if (widget.phase == TranslationPhase.translating && !reduced) {
      if (!_spinController.isAnimating) _spinController.repeat();
    } else {
      _spinController.stop();
    }
    if (reduced || widget.phase == TranslationPhase.translating) {
      _stateController.value = 1;
    } else if (!initial ||
        widget.phase == TranslationPhase.completed ||
        widget.phase == TranslationPhase.failed ||
        widget.phase == TranslationPhase.sizeLimited) {
      _stateController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _spinController.dispose();
    _stateController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduced = AppMotion.reduced(context);
    final isError =
        widget.phase == TranslationPhase.failed ||
        widget.phase == TranslationPhase.sizeLimited;
    final popTarget = widget.phase == TranslationPhase.completed || isError
        ? 1.0
        : 0.96;

    final dark = Theme.of(context).brightness == Brightness.dark;
    final Widget icon = widget.phase == TranslationPhase.sizeLimited
        ? LineIcon(
            LucideIcons.triangleAlert,
            size: widget.size,
            color: AppColors.warning(dark),
          )
        : SizedBox.square(
            dimension: widget.size,
            child: AnimatedBuilder(
              animation: Listenable.merge([_spinController, _stateController]),
              builder: (context, _) => CustomPaint(
                painter: _TranslationStatusPainter(
                  phase: widget.phase,
                  spin: reduced ? 0.2 : _spinController.value,
                  progress: reduced ? 1.0 : _stateController.value,
                  primary: colors.primary,
                  success: AppColors.success(dark),
                  error: colors.error,
                  muted: colors.onSurfaceVariant,
                ),
              ),
            ),
          );
    if (reduced || widget.phase == TranslationPhase.translating) return icon;
    return SingleMotionBuilder(
      key: ValueKey(widget.phase),
      from: 0.72,
      value: popTarget,
      motion: AppMotion.bouncy(context),
      child: icon,
      builder: (context, scale, child) {
        final t = _stateController.value;
        final shakeX = isError && t < 1.0
            ? math.sin(t * math.pi * 5) * (1 - t) * 2.5
            : 0.0;
        return Transform.translate(
          offset: Offset(shakeX, 0),
          child: Transform.scale(scale: scale, child: child),
        );
      },
    );
  }
}

class _TranslationStatusPainter extends CustomPainter {
  const _TranslationStatusPainter({
    required this.phase,
    required this.spin,
    required this.progress,
    required this.primary,
    required this.success,
    required this.error,
    required this.muted,
  });

  final TranslationPhase phase;
  final double spin;
  final double progress;
  final Color primary;
  final Color success;
  final Color error;
  final Color muted;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final radius = size.shortestSide * 0.44;
    if (phase == TranslationPhase.translating) {
      final start = spin * math.pi * 2;
      final outerPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..color = primary;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        math.pi * 1.15,
        false,
        outerPaint,
      );
      final innerPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round
        ..color = primary.withValues(alpha: 0.42);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius * 0.58),
        -start * 1.4,
        math.pi * 0.9,
        false,
        innerPaint,
      );
      return;
    }
    if (phase == TranslationPhase.completed) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = success.withValues(alpha: 0.16),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..color = success,
      );
      final check = Path()
        ..moveTo(center.dx - radius * 0.48, center.dy + radius * 0.04)
        ..lineTo(center.dx - radius * 0.12, center.dy + radius * 0.42)
        ..lineTo(center.dx + radius * 0.52, center.dy - radius * 0.34);
      final drawPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = success;
      for (final metric in check.computeMetrics()) {
        canvas.drawPath(
          metric.extractPath(0, metric.length * progress),
          drawPaint,
        );
      }
      return;
    }
    if (phase == TranslationPhase.failed) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = error.withValues(alpha: 0.15),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..color = error,
      );
      final d = radius * 0.38 * progress;
      final crossPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..color = error;
      canvas.drawLine(
        center + Offset(-d, -d),
        center + Offset(d, d),
        crossPaint,
      );
      canvas.drawLine(
        center + Offset(d, -d),
        center + Offset(-d, d),
        crossPaint,
      );
      return;
    }
    canvas.drawCircle(
      center,
      radius * 0.55,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = muted.withValues(alpha: 0.65),
    );
  }

  @override
  bool shouldRepaint(_TranslationStatusPainter old) =>
      old.phase != phase ||
      old.spin != spin ||
      old.progress != progress ||
      old.primary != primary ||
      old.success != success ||
      old.error != error ||
      old.muted != muted;
}

class SpeechWaveIcon extends StatefulWidget {
  const SpeechWaveIcon({super.key, required this.speaking, this.size = 14});

  final bool speaking;
  final double size;

  @override
  State<SpeechWaveIcon> createState() => _SpeechWaveIconState();
}

class _SpeechWaveIconState extends State<SpeechWaveIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(
      vsync: this,
      duration: MotionMetrics.speechWavePeriod,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncWave();
  }

  @override
  void didUpdateWidget(SpeechWaveIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.speaking != widget.speaking) _syncWave();
  }

  void _syncWave() {
    final reduced = AppMotion.reduced(context);
    if (widget.speaking && !reduced) {
      if (!_waveController.isAnimating) _waveController.repeat();
    } else {
      _waveController.stop();
    }
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.speaking) {
      return AppMotion.iconSwitcher(
        context,
        LineIcon(
          LucideIcons.volume2,
          key: const ValueKey('speech-idle'),
          size: widget.size,
        ),
      );
    }
    final primary = Theme.of(context).colorScheme.primary;
    final reduced = AppMotion.reduced(context);
    return AppMotion.iconSwitcher(
      context,
      SizedBox.square(
        key: const ValueKey('speech-wave'),
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _waveController,
          builder: (context, _) => CustomPaint(
            painter: _SpeechWavePainter(
              phase: reduced ? 0.25 : _waveController.value,
              color: primary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeechWavePainter extends CustomPainter {
  const _SpeechWavePainter({required this.phase, required this.color});

  final double phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final barWidth = math.max(1.5, size.width * 0.12);
    final step = size.width / 5.5;
    final startX = (size.width - step * 4) * 0.5;
    for (var i = 0; i < 5; i++) {
      final amp =
          0.35 + 0.65 * (0.5 + 0.5 * math.sin(phase * math.pi * 2 + i * 0.95));
      final barHeight = size.height * (0.28 + 0.58 * amp);
      final x = startX + i * step;
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, size.height * 0.5),
          width: barWidth,
          height: barHeight,
        ),
        Radius.circular(barWidth * 0.5),
      );
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_SpeechWavePainter old) =>
      old.phase != phase || old.color != color;
}

class VocabularyBookmarkIcon extends StatefulWidget {
  const VocabularyBookmarkIcon({
    super.key,
    required this.saved,
    this.size = 14,
  });

  final bool saved;
  final double size;

  @override
  State<VocabularyBookmarkIcon> createState() => _VocabularyBookmarkIconState();
}

class _VocabularyBookmarkIconState extends State<VocabularyBookmarkIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _burstController;

  @override
  void initState() {
    super.initState();
    _burstController = AnimationController(
      vsync: this,
      duration: MotionMetrics.vocabBurstDuration,
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(VocabularyBookmarkIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.saved && widget.saved && !AppMotion.reduced(context)) {
      _burstController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _burstController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    final icon = LineIcon(
      widget.saved ? LucideIcons.bookmarkCheck : LucideIcons.bookmarkPlus,
      size: widget.size,
      color: widget.saved ? Theme.of(context).colorScheme.primary : null,
    );
    if (reduced) return icon;
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _burstController,
              builder: (context, _) {
                if (!widget.saved || _burstController.value >= 1.0) {
                  return const SizedBox.shrink();
                }
                return CustomPaint(
                  painter: _SparkBurstPainter(
                    progress: _burstController.value,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                );
              },
            ),
          ),
          AppMotion.iconSwitcher(
            context,
            KeyedSubtree(key: ValueKey(widget.saved), child: icon),
          ),
        ],
      ),
    );
  }
}

class _SparkBurstPainter extends CustomPainter {
  const _SparkBurstPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final opacity = (1.0 - progress).clamp(0.0, 1.0);
    final paint = Paint()..color = color.withValues(alpha: opacity * 0.85);
    final baseR = size.shortestSide * 0.42;
    for (var i = 0; i < 8; i++) {
      final angle = (i * math.pi) / 4;
      final dist =
          baseR +
          progress * (size.shortestSide * MotionMetrics.vocabBurstSpread);
      final pos =
          center + Offset(math.cos(angle) * dist, math.sin(angle) * dist);
      canvas.drawCircle(pos, 1.2 * (1.0 - progress * 0.4), paint);
    }
  }

  @override
  bool shouldRepaint(_SparkBurstPainter old) =>
      old.progress != progress || old.color != color;
}

class CopyConfirmIcon extends StatefulWidget {
  const CopyConfirmIcon({
    super.key,
    this.copied = false,
    this.trigger = 0,
    this.size = 14,
  });

  final bool copied;
  final int trigger;
  final double size;

  @override
  State<CopyConfirmIcon> createState() => _CopyConfirmIconState();
}

class _CopyConfirmIconState extends State<CopyConfirmIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _confirmController;
  bool _transientActive = false;
  Timer? _reducedTimer;

  @override
  void initState() {
    super.initState();
    _confirmController =
        AnimationController(
          vsync: this,
          duration: MotionMetrics.copyConfirmDuration,
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed &&
              _transientActive &&
              mounted) {
            setState(() => _transientActive = false);
          }
        });
  }

  @override
  void didUpdateWidget(CopyConfirmIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger > oldWidget.trigger) {
      _reducedTimer?.cancel();
      if (AppMotion.reduced(context)) {
        _confirmController.value = 1.0;
        setState(() => _transientActive = true);
        _reducedTimer = Timer(MotionMetrics.copyConfirmDuration, () {
          if (!mounted) return;
          setState(() => _transientActive = false);
        });
      } else {
        setState(() => _transientActive = true);
        _confirmController.forward(from: 0);
      }
      return;
    }
    if (!oldWidget.copied && widget.copied) {
      _reducedTimer?.cancel();
      _transientActive = false;
      if (AppMotion.reduced(context)) {
        _confirmController.value = 1.0;
      } else {
        _confirmController.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _reducedTimer?.cancel();
    _confirmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.copied || _transientActive;
    if (!active) {
      return AppMotion.iconSwitcher(
        context,
        LineIcon(
          LucideIcons.copy,
          key: const ValueKey('copy-idle'),
          size: widget.size,
        ),
      );
    }
    final reduced = AppMotion.reduced(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final success = AppColors.success(dark);
    final check = Semantics(
      liveRegion: true,
      label: '已复制',
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _confirmController,
          builder: (context, _) {
            final phase = reduced
                ? 1.0
                : (_confirmController.value / MotionMetrics.copyDrawFraction)
                      .clamp(0.0, 1.0);
            final scale = phase < 0.55
                ? ui.lerpDouble(
                    MotionMetrics.iconSwitchFromScale,
                    MotionMetrics.copyPeakScale,
                    Curves.easeOut.transform(phase / 0.55),
                  )!
                : ui.lerpDouble(
                    MotionMetrics.copyPeakScale,
                    1.0,
                    Curves.easeInOut.transform((phase - 0.55) / 0.45),
                  )!;
            return Transform.scale(
              scale: scale,
              child: CustomPaint(
                painter: _CopyConfirmPainter(progress: phase, color: success),
              ),
            );
          },
        ),
      ),
    );
    return AppMotion.iconSwitcher(
      context,
      KeyedSubtree(key: const ValueKey('copy-done'), child: check),
    );
  }
}

class _CopyConfirmPainter extends CustomPainter {
  const _CopyConfirmPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final ringR = size.shortestSide * (0.42 + progress * 0.24);
    final ringAlpha = (1.0 - progress).clamp(0.0, 1.0) * 0.55;
    if (ringAlpha > 0.01) {
      canvas.drawCircle(
        center,
        ringR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = color.withValues(alpha: ringAlpha),
      );
    }
    final check = Path()
      ..moveTo(size.width * 0.20, size.height * 0.53)
      ..lineTo(size.width * 0.42, size.height * 0.74)
      ..lineTo(size.width * 0.80, size.height * 0.28);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    for (final metric in check.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
    }
  }

  @override
  bool shouldRepaint(_CopyConfirmPainter old) =>
      old.progress != progress || old.color != color;
}
