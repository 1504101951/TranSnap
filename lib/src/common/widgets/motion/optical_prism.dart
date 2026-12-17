part of 'app_motion.dart';

class OpticalPrismOverlay extends StatefulWidget {
  const OpticalPrismOverlay({
    super.key,
    required this.child,
    this.radius = GlassMetrics.panelRadius,
    this.sweepTrigger = 0,
  });

  final Widget child;
  final double radius;
  final int sweepTrigger;

  @override
  State<OpticalPrismOverlay> createState() => _OpticalPrismOverlayState();
}

class _OpticalPrismOverlayState extends State<OpticalPrismOverlay>
    with SingleTickerProviderStateMixin {
  static Future<ui.FragmentProgram?>? _programLoader;
  ui.FragmentProgram? _program;
  late final AnimationController _sweepController;
  double _targetAngle = -math.pi * 0.28;

  @override
  void initState() {
    super.initState();
    _sweepController = AnimationController(
      vsync: this,
      duration: MotionMetrics.prismSweepDuration,
    );
    unawaited(_ensureProgram());
  }

  @override
  void didUpdateWidget(OpticalPrismOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sweepTrigger > oldWidget.sweepTrigger &&
        !AppMotion.reduced(context)) {
      _sweepController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _sweepController.dispose();
    super.dispose();
  }

  Future<void> _ensureProgram() async {
    _programLoader ??= ui.FragmentProgram.fromAsset(
      MotionMetrics.prismShaderAsset,
    ).then<ui.FragmentProgram?>((value) => value).catchError((_) => null);
    final loaded = await _programLoader;
    if (mounted && loaded != null) {
      setState(() => _program = loaded);
    }
  }

  void _updateHoverAngle(PointerEvent event, Size size) {
    if (AppMotion.reduced(context) || size.isEmpty) return;
    final dx = event.localPosition.dx - size.width * 0.5;
    final dy = event.localPosition.dy - size.height * 0.5;
    if (dx.abs() < 1 && dy.abs() < 1) return;
    final nextAngle = math.atan2(dy, dx);
    if ((nextAngle - _targetAngle).abs() > 0.02) {
      setState(() => _targetAngle = nextAngle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) => MouseRegion(
        hitTestBehavior: HitTestBehavior.opaque,
        onHover: reduced
            ? null
            : (event) => _updateHoverAngle(event, constraints.biggest),
        onExit: reduced
            ? null
            : (_) {
                if (_targetAngle != -math.pi * 0.28) {
                  setState(() => _targetAngle = -math.pi * 0.28);
                }
              },
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            Positioned.fill(
              child: IgnorePointer(
                child: reduced
                    ? CustomPaint(
                        painter: _OpticalPrismFallbackPainter(
                          radius: widget.radius,
                          isDark: isDark,
                        ),
                      )
                    : SingleMotionBuilder(
                        value: _targetAngle,
                        motion: AppMotion.bouncy(context),
                        builder: (context, angle, _) => AnimatedBuilder(
                          animation: _sweepController,
                          builder: (context, _) {
                            final program = _program;
                            if (program == null) {
                              return CustomPaint(
                                painter: _OpticalPrismFallbackPainter(
                                  radius: widget.radius,
                                  isDark: isDark,
                                ),
                              );
                            }
                            return CustomPaint(
                              painter: _OpticalPrismShaderPainter(
                                program: program,
                                angle: angle,
                                sweep: _sweepController.value,
                                radius: widget.radius,
                                isDark: isDark,
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OpticalPrismShaderPainter extends CustomPainter {
  const _OpticalPrismShaderPainter({
    required this.program,
    required this.angle,
    required this.sweep,
    required this.radius,
    required this.isDark,
  });

  final ui.FragmentProgram program;
  final double angle;
  final double sweep;
  final double radius;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = program.fragmentShader();
    final cool = MotionMetrics.prismCoolTint;
    final warm = MotionMetrics.prismWarmTint;
    shader.getUniformVec2('uSize').set(size.width, size.height);
    shader.getUniformFloat('uAngle').set(angle);
    shader.getUniformFloat('uSweep').set(sweep);
    shader.getUniformFloat('uRadius').set(radius);
    shader.getUniformFloat('uStroke').set(MotionMetrics.prismStrokeWidth);
    shader.getUniformFloat('uIsDark').set(isDark ? 1.0 : 0.0);
    shader.getUniformVec3('uCoolTint').set(cool.r, cool.g, cool.b);
    shader.getUniformVec3('uWarmTint').set(warm.r, warm.g, warm.b);
    shader
        .getUniformFloat('uPeakAlpha')
        .set(
          isDark
              ? MotionMetrics.prismDarkPeakOpacity
              : MotionMetrics.prismLightPeakOpacity,
        );
    shader
        .getUniformFloat('uDispersionAlpha')
        .set(MotionMetrics.prismDispersionOpacity);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_OpticalPrismShaderPainter old) =>
      old.angle != angle ||
      old.sweep != sweep ||
      old.radius != radius ||
      old.isDark != isDark ||
      old.program != program;
}

class _OpticalPrismFallbackPainter extends CustomPainter {
  const _OpticalPrismFallbackPainter({
    required this.radius,
    required this.isDark,
  });

  final double radius;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final inset = MotionMetrics.prismStrokeWidth * 0.5;
    final rect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(inset),
      Radius.circular(radius),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = MotionMetrics.prismStrokeWidth
      ..color = Colors.white.withValues(alpha: isDark ? 0.16 : 0.36);
    canvas.drawRRect(rect, paint);
  }

  @override
  bool shouldRepaint(_OpticalPrismFallbackPainter old) =>
      old.radius != radius || old.isDark != isDark;
}
