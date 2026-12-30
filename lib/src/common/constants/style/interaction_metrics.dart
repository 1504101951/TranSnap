import 'package:material_ui/material_ui.dart';

abstract final class InteractionMetrics {
  static const pressedScale = 0.96;
  static const rowPressedScale = 0.98;
  static const rowHoverGap = 4.0;
  static const rowHoverRadius = 6.0;

  static double rowHoverOpacity(bool dark) => dark ? 0.20 : 0.09;

  static const swatchHoverScale = 1.08;
  static const accentHoverContrast = 1.2;
  static const accentHoverShadow = BoxShadow(
    color: Color(0x2E000000),
    offset: Offset(0, 2),
    blurRadius: 6,
  );

  static Color layer(
    ColorScheme colors, {
    bool hovered = false,
    bool pressed = false,
    ({double hovered, double pressed})? opacity,
    Color? idleColor,
  }) {
    final dark = colors.brightness == Brightness.dark;
    if (pressed) {
      return colors.onSurface.withValues(
        alpha: opacity?.pressed ?? (dark ? 0.13 : 0.10),
      );
    }
    if (hovered) {
      return colors.onSurface.withValues(
        alpha: opacity?.hovered ?? (dark ? 0.07 : 0.05),
      );
    }
    return idleColor ?? colors.onSurface.withValues(alpha: 0);
  }

  static WidgetStateProperty<Color> overlay(
    ColorScheme colors, {
    ({double hovered, double pressed})? opacity,
    Color? idleColor,
  }) => WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled)
        ? Colors.transparent
        : layer(
            colors,
            hovered: states.contains(WidgetState.hovered),
            pressed: states.contains(WidgetState.pressed),
            opacity: opacity,
            idleColor: idleColor,
          ),
  );

  static WidgetStateProperty<Color> languageSwapOverlay(ColorScheme colors) =>
      overlay(
        colors,
        opacity: colors.brightness == Brightness.dark
            ? (hovered: 0.09, pressed: 0.15)
            : (hovered: 0.06, pressed: 0.11),
        idleColor: Colors.transparent,
      );
}
