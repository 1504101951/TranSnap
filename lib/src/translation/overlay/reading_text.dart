import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:material_ui/material_ui.dart';

import '../../common/constants/style/app_colors.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/utils/han.dart';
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
    final han = Han.character.hasMatch(
      text.substring(marks.first.start, marks.first.end),
    );
    final gap = han ? GlassMetrics.space4 : 0.0;
    spacing = [
      for (final mark in marks)
        math.max(
              0.0,
              width(mark.label, label) +
                  gap -
                  width(text.substring(mark.start, mark.end), body),
            ) /
            text.substring(mark.start, mark.end).runes.length,
    ];
    if (han && marks.length <= 4) {
      spacing = List.filled(marks.length, spacing.reduce(math.max));
    }
    final children = <TextSpan>[];
    var offset = 0;
    for (final (index, mark) in marks.indexed) {
      if (offset < mark.start) {
        children.add(TextSpan(text: text.substring(offset, mark.start)));
      }
      children.add(
        TextSpan(
          text: text.substring(mark.start, mark.end),
          style: TextStyle(letterSpacing: spacing[index]),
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
  List<double> spacing = const [];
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
    Rect? last;
    for (final (index, mark) in layout.marks.indexed) {
      final boxes = text.getBoxesForSelection(
        TextSelection(baseOffset: mark.start, extentOffset: mark.end),
        boxHeightStyle: BoxHeightStyle.max,
      );
      if (boxes.isEmpty) continue;
      final rect = boxes.first.toRect();
      ruby
        ..text = TextSpan(text: mark.label, style: layout.label)
        ..layout();
      final center = rect.center.dx - layout.spacing[index] / 2;
      final start = last != null && rect.top == last.top
          ? last.right + GlassMetrics.space4
          : 0.0;
      final dx = math
          .max(start, center - ruby.width / 2)
          .clamp(0.0, math.max(0.0, size.width - ruby.width));
      final origin = Offset(dx.toDouble(), rect.top);
      ruby.paint(canvas, origin);
      last = origin & ruby.size;
    }
    text.dispose();
    ruby.dispose();
  }

  @override
  bool shouldRepaint(_ReadingPainter oldDelegate) =>
      oldDelegate.layout != layout;
}
