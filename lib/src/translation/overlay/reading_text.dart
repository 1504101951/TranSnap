import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:material_ui/material_ui.dart';

import '../../common/constants/style/app_colors.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../language/readings.dart';

class ReadingText {
  ReadingText(
    BuildContext context,
    String text,
    TextStyle style,
    Readings? dictionary,
    String? language,
  ) : direction = Directionality.of(context),
      scale = MediaQuery.textScalerOf(context),
      label = style.copyWith(
        color: AppColors.onSurfaceTertiary(
          Theme.of(context).brightness == Brightness.dark,
        ),
        fontSize: GlassMetrics.readingFont,
        fontWeight: FontWeight.normal,
        height: 1,
      ),
      marks = dictionary?.of(text, language).toList() ?? const [] {
    if (marks.isEmpty) {
      span = TextSpan(text: text, style: style);
      return;
    }
    final font = style.fontSize!;
    final body = style.copyWith(
      height: switch (font) {
        26 => 46 / 26,
        20 => 42 / 20,
        15 => 36 / 15,
        _ => 38 / font,
      },
    );
    final widths = <(String, TextStyle), double>{};
    final measure = TextPainter(textDirection: direction, textScaler: scale);
    double width(String value, TextStyle face) =>
        widths.putIfAbsent((value, face), () {
          measure
            ..text = TextSpan(text: value, style: face)
            ..layout();
          return measure.width;
        });
    final children = <TextSpan>[];
    var offset = 0;
    for (final mark in marks) {
      if (offset < mark.start) {
        children.add(TextSpan(text: text.substring(offset, mark.start)));
      }
      final word = text.substring(mark.start, mark.end);
      final extra = math.max(0.0, width(mark.label, label) - width(word, body));
      children.add(
        TextSpan(
          text: word,
          style: TextStyle(letterSpacing: extra / word.runes.length),
        ),
      );
      offset = mark.end;
    }
    measure.dispose();
    if (offset < text.length) {
      children.add(TextSpan(text: text.substring(offset)));
    }
    span = TextSpan(style: body, children: children);
  }

  final TextDirection direction;
  final TextScaler scale;
  final TextStyle label;
  final List<Reading> marks;
  late final TextSpan span;

  Widget build({TextSpan? reveal, Key? key}) {
    if (marks.isEmpty) {
      return reveal == null
          ? Text(span.text!, key: key, style: span.style)
          : Text.rich(reveal, key: key);
    }
    final body = reveal?.children == null ? span : _revealed(reveal!);
    return CustomPaint(
      foregroundPainter: _ReadingPainter(this),
      child: Text.rich(body, key: key, style: span.style),
    );
  }

  TextSpan _revealed(TextSpan reveal) {
    final fragments = <InlineSpan>[];
    final ranges = span.children!.cast<TextSpan>();
    var index = 0;
    var used = 0;
    for (final part in reveal.children!.cast<TextSpan>()) {
      final fragment = part.text!;
      var position = 0;
      while (position < fragment.length) {
        final range = ranges[index];
        final length = math.min(
          range.text!.length - used,
          fragment.length - position,
        );
        fragments.add(
          TextSpan(
            text: fragment.substring(position, position + length),
            style: range.style?.merge(part.style) ?? part.style,
          ),
        );
        position += length;
        used += length;
        if (used == range.text!.length) {
          index++;
          used = 0;
        }
      }
    }
    return TextSpan(style: span.style, children: fragments);
  }
}

class _ReadingPainter extends CustomPainter {
  const _ReadingPainter(this.layout);
  final ReadingText layout;

  @override
  void paint(Canvas canvas, Size size) {
    final text = TextPainter(
      text: layout.span,
      textDirection: layout.direction,
      textScaler: layout.scale,
    )..layout(maxWidth: size.width);
    final ruby = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: layout.scale,
    );
    for (final mark in layout.marks) {
      final boxes = text.getBoxesForSelection(
        TextSelection(baseOffset: mark.start, extentOffset: mark.end),
        boxHeightStyle: BoxHeightStyle.max,
      );
      if (boxes.isEmpty) continue;
      final rect = boxes.first.toRect();
      ruby
        ..text = TextSpan(text: mark.label, style: layout.label)
        ..layout();
      final dx = (rect.center.dx - ruby.width / 2).clamp(
        0.0,
        math.max(0.0, size.width - ruby.width),
      );
      ruby.paint(canvas, Offset(dx.toDouble(), rect.top));
    }
    text.dispose();
    ruby.dispose();
  }

  @override
  bool shouldRepaint(_ReadingPainter oldDelegate) =>
      oldDelegate.layout != layout;
}
