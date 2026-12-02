part of 'app_motion.dart';

class CharReveal extends StatefulWidget {
  const CharReveal({
    super.key,
    required this.text,
    required this.style,
    required this.builder,
  });

  final String text;
  final TextStyle style;
  final Widget Function(BuildContext context, TextSpan span) builder;

  @override
  State<CharReveal> createState() => _CharRevealState();
}

class _CharRevealState extends State<CharReveal>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this)
    ..addListener(() => setState(() {}));

  int _base = 0;

  double _stagger = 0;

  @override
  void initState() {
    super.initState();
    _start(0);
  }

  @override
  void didUpdateWidget(covariant CharReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text == oldWidget.text) return;
    final appended = widget.text.startsWith(oldWidget.text);
    _start(appended ? oldWidget.text.characters.length : 0);
  }

  void _start(int base) {
    final chars = widget.text.characters;
    final total = chars.length;
    _base = base.clamp(0, total);
    final count = total - _base;
    if (count <= 0) return;
    final spread = MotionMetrics.charRevealMaxSpread.inMilliseconds;
    _stagger = math.min(
      MotionMetrics.charRevealStagger.inMilliseconds.toDouble(),
      spread / count,
    );
    _controller.duration = Duration(
      milliseconds:
          (MotionMetrics.charRevealDuration.inMilliseconds +
                  _stagger * (count - 1))
              .ceil(),
    );
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final chars = text.characters.toList();
    final animating = _controller.isAnimating && _base < chars.length;
    if (AppMotion.reduced(context) || !animating) {
      return widget.builder(context, TextSpan(text: text, style: widget.style));
    }
    final color = widget.style.color!;
    final elapsed =
        _controller.value * _controller.duration!.inMilliseconds.toDouble();
    final duration = MotionMetrics.charRevealDuration.inMilliseconds;
    final prefix = chars.take(_base).join();
    return widget.builder(
      context,
      TextSpan(
        style: widget.style,
        children: [
          TextSpan(text: prefix),
          for (final (index, char) in chars.skip(_base).indexed)
            (() {
              final t = ((elapsed - index * _stagger) / duration).clamp(
                0.0,
                1.0,
              );
              final sigma = MotionMetrics.charRevealBlur * (1 - t);
              return TextSpan(
                text: char,
                style: TextStyle(
                  foreground: Paint()
                    ..color = color.withValues(alpha: color.a * t)
                    ..maskFilter = sigma > 0.01
                        ? MaskFilter.blur(BlurStyle.normal, sigma)
                        : null,
                ),
              );
            })(),
        ],
      ),
    );
  }
}
