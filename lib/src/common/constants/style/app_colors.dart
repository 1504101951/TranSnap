import 'package:material_ui/material_ui.dart';

abstract final class SystemHues {
  static const red = Color(0xFFFF3B30);
  static const blue = Color(0xFF007AFF);
  static const blueDark = Color(0xFF0A84FF);
  static const purple = Color(0xFFAF52DE);
  static const orange = Color(0xFFFF9500);
}

abstract final class AppColors {
  static const recordingPreviewDark = [Color(0xFF2A3140), Color(0xFF1E2430)];
  static const recordingPreviewLight = [Color(0xFFDDE3EC), Color(0xFFC9D2DF)];
  static const clickHighlight = Color(0x73FFD60A);
  static const outlineDark = Color(0xFF929292);
  static const outlineLight = Color(0xFF696969);
  static const checkerDark = Color(0xFF3A3A3C);
  static const checkerLight = Color(0xFFE5E5E5);
  static const tooltipLight = Color(0xFFE5E5EA);
  static const charcoal = Color(0xFF2C2C2E);
  static const scrim = Color(0x99000000);
  static const pointerShadow = Color(0x8A000000);
  static const iconFallback = Color(0xFF000000);
  static const rotateHandle = Color(0xFFFFFFFF);
  static const floatingShadow = Color(0x33000000);
  static const raisedButtonShadow = Color(0x38000000);
  static const trayShadow = Color(0x4D000000);
  static const raisedButtonDark = Color(0xFF3D3D41);
  static const screenshotStatusBackground = Color(0xF0111111);

  static const ink = Color(0xFF1C1C1E);

  static Color panel(bool dark) =>
      dark ? const Color(0xFF2A2A2D) : const Color(0xFFFBFBFC);

  static Color tray(bool dark) =>
      dark ? const Color(0xFF1D1D1F) : const Color(0xFFECECED);

  static Color surface(bool dark) =>
      dark ? const Color(0xFF1C1D20) : const Color(0xFFF6F7F8);

  static Color glassTint(bool dark) =>
      dark ? const Color(0xFF1C1D21) : const Color(0xFFFAFAFC);

  static Color face(bool dark) =>
      dark ? const Color(0xFF34353A) : const Color(0xFFFFFFFF);

  static Color segment(bool dark) =>
      dark ? const Color(0xFF4A4B51) : const Color(0xFFFFFFFF);

  static Color solid(bool dark) =>
      dark ? const Color(0xFF2A2B2F) : const Color(0xFFFCFCFD);

  static Color onSurfaceVariant(bool dark) =>
      dark ? const Color(0xFFCDD0D6) : const Color(0xFF40444B);

  static Color onSurfaceTertiary(bool dark) =>
      dark ? const Color(0xFFA0A5AE) : const Color(0xFF676C75);

  static Color outlineVariant(bool dark) =>
      dark ? const Color(0xFF808085) : const Color(0xFF848489);

  static Color hairline(bool dark) =>
      (dark ? Colors.white : Colors.black).withValues(alpha: 0.10);

  static Color edge(bool dark) => dark
      ? Colors.white.withValues(alpha: 0.15)
      : Colors.black.withValues(alpha: 0.13);

  static Color trayEdge(bool dark) => dark
      ? Colors.white.withValues(alpha: 0.12)
      : Colors.black.withValues(alpha: 0.14);

  static const shortcutConflict = SystemHues.red;

  static Color error(bool dark) =>
      dark ? const Color(0xFFFF7770) : const Color(0xFFC8102E);

  static Color onError(bool dark) => dark ? Colors.black : Colors.white;

  static Color success(bool dark) =>
      dark ? const Color(0xFF5FD07F) : const Color(0xFF1E7B3E);

  static Color warning(bool dark) =>
      dark ? const Color(0xFFF0B44B) : const Color(0xFF8A5A00);
}

abstract final class ResultWindowColors {
  static const mediaBorderWidth = 0.5;

  static Color canvas(bool dark) =>
      dark ? AppColors.ink : const Color(0xFFE9E9EB);

  static Color mediaBorder(bool dark) =>
      dark ? const Color(0x1AFFFFFF) : const Color(0x2E000000);

  static Color mediaShadow(bool dark) =>
      dark ? const Color(0x73000000) : const Color(0x2E000000);
}
