import 'package:flutter/material.dart';

abstract final class InteractionMetrics {
  static const pressedScale = 0.96;
  static const rowPressedScale = 0.98;
  static const swatchHoverScale = 1.08;

  static double _opacity(
    bool dark, {
    required bool hovered,
    required bool pressed,
  }) {
    if (pressed) return dark ? 0.13 : 0.10;
    if (hovered) return dark ? 0.07 : 0.05;
    return 0;
  }

  static Color layer(
    ColorScheme colors, {
    bool hovered = false,
    bool pressed = false,
  }) => colors.onSurface.withValues(
    alpha: _opacity(
      colors.brightness == Brightness.dark,
      hovered: hovered,
      pressed: pressed,
    ),
  );

  static WidgetStateProperty<Color> overlay(ColorScheme colors) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? Colors.transparent
            : layer(
                colors,
                hovered: states.contains(WidgetState.hovered),
                pressed: states.contains(WidgetState.pressed),
              ),
      );
}
