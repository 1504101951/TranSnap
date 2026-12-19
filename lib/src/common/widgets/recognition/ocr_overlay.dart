import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../glass/native_glass.dart';
import '../motion/app_motion.dart';

class OcrOverlay {
  const OcrOverlay({required this.text, required this.rect});

  factory OcrOverlay.fromMap(Map<Object?, Object?> map, Offset origin) =>
      OcrOverlay(
        text: map['text'] as String,
        rect: Rect.fromLTWH(
          origin.dx + (map['x'] as num).toDouble(),
          origin.dy + (map['y'] as num).toDouble(),
          (map['width'] as num).toDouble(),
          (map['height'] as num).toDouble(),
        ),
      );

  final String text;
  final Rect rect;
}

class OcrTranslationPlate extends StatelessWidget {
  const OcrTranslationPlate(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ColoredBox(color: Colors.white, child: _FitText(text)),
  );
}

const _overlayTextStyle = TextStyle(
  color: Colors.black,
  fontWeight: FontWeight.w600,
);

double fitOverlayFontSize({
  required String text,
  required Size box,
  required TextStyle style,
}) {
  var low = 1.0;
  var high = math.max(1.0, box.height);
  var best = low;
  final painter = TextPainter(
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  );
  while (high - low > 0.5) {
    final size = (low + high) / 2;
    painter
      ..text = TextSpan(
        text: text,
        style: style.copyWith(fontSize: size),
      )
      ..layout(maxWidth: box.width);
    if (painter.height <= box.height + 0.5) {
      best = size;
      low = size;
    } else {
      high = size;
    }
  }
  painter.dispose();
  return best;
}

class _FitText extends StatelessWidget {
  const _FitText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final box = constraints.biggest;
      if (box.width <= 1 || box.height <= 1) return const SizedBox.shrink();
      final style = DefaultTextStyle.of(context).style
          .merge(GlassFonts.resolve(context).body)
          .merge(_overlayTextStyle);
      return Center(
        child: CharReveal(
          text: text,
          style: style.copyWith(
            fontSize: fitOverlayFontSize(text: text, box: box, style: style),
          ),
          builder: (context, span) => Text.rich(
            span,
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
          ),
        ),
      );
    },
  );
}
