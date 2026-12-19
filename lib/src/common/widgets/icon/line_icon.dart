import 'package:flutter/widgets.dart';

import '../../constants/style/app_colors.dart';
import '../../constants/style/glass_metrics.dart';
import '../../constants/style/line_icon_weights.dart';
import '../../constants/screenshot/screenshot_actions.dart';

class LineIcon extends StatelessWidget {
  const LineIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final IconData? icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  static const targetStroke = 1.6;

  static const strokes = {200: 1.0, 300: 1.55, 400: 2.0, 500: 2.5, 600: 3.0};

  static int weightFor(double size) => strokes.entries
      .reduce(
        (best, next) =>
            (next.value * size / 24 - targetStroke).abs() <
                (best.value * size / 24 - targetStroke).abs()
            ? next
            : best,
      )
      .key;

  static IconData resolve(IconData icon, double size) =>
      LineIconWeights.byWeight[weightFor(size)]?[icon.codePoint] ?? icon;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    final resolvedSize = size ?? IconTheme.of(context).size ?? 24;
    return Icon(
      icon == null ? null : resolve(icon, resolvedSize),
      size: size,
      color: color,
      semanticLabel: semanticLabel,
    );
  }
}

class ShapeFillIcon extends StatelessWidget {
  const ShapeFillIcon({super.key, required this.circle, this.size, this.color});

  final bool circle;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final resolvedSize = size ?? theme.size ?? 24;
    return SizedBox.square(
      dimension: resolvedSize,
      child: CustomPaint(
        painter: _ShapeFillPainter(
          circle: circle,
          color: color ?? theme.color ?? AppColors.iconFallback,
        ),
      ),
    );
  }
}

class _ShapeFillPainter extends CustomPainter {
  const _ShapeFillPainter({required this.circle, required this.color});

  final bool circle;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 24;
    final paint = Paint()..color = color;
    if (circle) {
      canvas.drawCircle(size.center(Offset.zero), 10 * unit, paint);
      return;
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(3 * unit, 3 * unit, 18 * unit, 18 * unit),
        Radius.circular(2 * unit),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ShapeFillPainter oldDelegate) =>
      oldDelegate.circle != circle || oldDelegate.color != color;
}

class ScreenshotActionIcon extends StatelessWidget {
  const ScreenshotActionIcon(this.id, {super.key, this.size, this.color});

  final String id;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (id != '${ScreenshotActions.shapePrefix}step') {
      return LineIcon(ScreenshotActions.icons[id], size: size, color: color);
    }
    final theme = IconTheme.of(context);
    return SizedBox.square(
      dimension: size ?? theme.size ?? 24,
      child: CustomPaint(
        painter: _StepIconPainter(
          color ?? theme.color ?? AppColors.iconFallback,
        ),
      ),
    );
  }
}

class _StepIconPainter extends CustomPainter {
  const _StepIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 24;
    final stroke = LineIcon.strokes[LineIcon.weightFor(size.width)]!;
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      10 * unit,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke * unit,
    );
    final digit = TextPainter(
      text: TextSpan(
        text: '1',
        style: TextStyle(
          color: color,
          fontSize: GlassMetrics.countdownDigit * unit,
          height: 1,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    digit.paint(canvas, center - digit.size.center(Offset.zero));
    digit.dispose();
  }

  @override
  bool shouldRepaint(_StepIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
