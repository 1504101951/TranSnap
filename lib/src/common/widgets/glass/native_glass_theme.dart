part of 'native_glass.dart';

class _UniformSliderTrack extends RoundedRectSliderTrackShape {
  const _UniformSliderTrack();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
    double additionalActiveTrackHeight = 0,
  }) => super.paint(
    context,
    offset,
    parentBox: parentBox,
    sliderTheme: sliderTheme,
    enableAnimation: enableAnimation,
    thumbCenter: thumbCenter,
    secondaryOffset: secondaryOffset,
    isEnabled: isEnabled,
    isDiscrete: isDiscrete,
    textDirection: textDirection,
    additionalActiveTrackHeight: 0,
  );
}

class _AccentSliderThumbShape extends SliderComponentShape {
  const _AccentSliderThumbShape({required this.borderColor});

  final Color borderColor;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      const Size.fromRadius(GlassMetrics.sliderThumbRadius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    const radius = GlassMetrics.sliderThumbRadius;
    final enabledAlpha = enableAnimation.value.clamp(0.35, 1.0);
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.14 * enabledAlpha)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    canvas.drawCircle(center.translate(0, 1), radius, shadowPaint);
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = sliderTheme.thumbColor ?? Colors.white,
    );
    const stroke = GlassMetrics.sliderThumbBorderWidth;
    canvas.drawCircle(
      center,
      radius - stroke / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = borderColor.withValues(alpha: enabledAlpha),
    );
  }
}

abstract final class NativeGlassTheme {
  static double contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
  }

  static Color? accentHoverFill(Color fill, Color foreground) {
    const target = InteractionMetrics.accentHoverContrast;
    var bestContrast = math.min(
      AccentForegrounds.minimumContrast,
      contrastRatio(fill, foreground),
    );
    Color? best;
    for (final end in [Colors.black, Colors.white]) {
      if (contrastRatio(fill, end) < target) continue;
      var low = 1;
      var high = 255;
      var candidate = end;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        final color = Color(Color.lerp(fill, end, mid / 255)!.toARGB32());
        if (contrastRatio(fill, color) < target) {
          low = mid + 1;
        } else {
          high = mid;
          candidate = color;
        }
      }
      final contrast = contrastRatio(candidate, foreground);
      if (contrast < bestContrast) continue;
      best = candidate;
      bestContrast = contrast;
    }
    return best;
  }

  static ({Color fill, Color foreground}) accentColorsFor(
    Color accent, {
    String foreground = AccentForegrounds.auto,
  }) => (fill: accent, foreground: AccentForegrounds.colorOf(foreground)!);

  static Color accentOf(BuildContext context) =>
      Theme.of(context).extension<GlassAccent>()?.color ??
      Theme.of(context).colorScheme.primary;

  static Color accentFillOf(BuildContext context) => accentOf(context);

  static Color onAccentOf(BuildContext context) =>
      Theme.of(context).extension<GlassAccent>()?.onAccent ??
      AccentForegrounds.colorOf(GlassAppearance.of(context).accentForeground)!;

  static String? transparencyNotice(BuildContext context) {
    final appearance = GlassAppearance.of(context);
    if (appearance.isHighContrast(context)) {
      return '系统已开启“增强对比度”，此项不生效';
    }
    if (!_needsOpaqueGlass(context, appearance)) return null;
    return switch (appearance.material) {
      GlassMaterials.native => '系统已开启“降低透明度”，此项不生效',
      GlassMaterials.acrylic => '系统透明效果不可用，此项不生效',
      _ => '当前系统不支持窗口透明效果，此项不生效',
    };
  }

  static Color _windowTintOf(BuildContext context, GlassAppearance appearance) {
    if (appearance.material == GlassMaterials.native) return Colors.transparent;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_needsOpaqueGlass(context, appearance)) return AppColors.surface(dark);
    final tint = dark ? GlassOpacity.darkTint : GlassOpacity.lightTint;
    final alpha =
        1 - GlassOpacity.windowFade * appearance._relativeTransparency;
    return AppColors.glassTint(dark).withValues(alpha: tint * alpha);
  }

  static Color _acrylicControlTintOf(
    BuildContext context,
    GlassAppearance appearance,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return (dark ? Colors.black : Colors.white).withValues(
      alpha:
          GlassMetrics.glassTint *
          (appearance.isHighContrast(context) ? 1 : appearance.opacity),
    );
  }

  static bool _needsOpaqueGlass(
    BuildContext context,
    GlassAppearance appearance,
  ) =>
      appearance.material == GlassMaterials.opaque ||
      appearance.prefersOpaqueGlass ||
      appearance.isHighContrast(context);

  static ShapeDecoration faceDecoration(
    Brightness brightness, {
    required double radius,
    Color? color,
  }) {
    final dark = brightness == Brightness.dark;
    return ShapeDecoration(
      color: color ?? AppColors.face(dark),
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(
          color: AppColors.edge(dark),
          width: GlassMetrics.groupBorderWidth,
        ),
      ),
    );
  }

  static ButtonStyle _withButtonStates(
    ButtonStyle base, {
    required ColorScheme colors,
    required BorderSide focusedSide,
    BorderSide restingSide = BorderSide.none,
  }) => base.copyWith(
    overlayColor: InteractionMetrics.overlay(colors),
    side: WidgetStateProperty.resolveWith(
      (states) =>
          states.contains(WidgetState.focused) ? focusedSide : restingSide,
    ),
  );

  static ThemeData data(
    Brightness brightness, [
    GlassAppearance appearance = const GlassAppearance(),
  ]) {
    final dark = brightness == Brightness.dark;
    final accent = dark ? appearance.accentDark : appearance.accentLight;
    final accentPair = accentColorsFor(
      accent,
      foreground: appearance.accentForeground,
    );
    final colors =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          surface: AppColors.surface(dark),
          onSurface: dark ? Colors.white : Colors.black,
          onSurfaceVariant: AppColors.onSurfaceVariant(dark),
          outline: dark ? AppColors.outlineDark : AppColors.outlineLight,
          outlineVariant: AppColors.outlineVariant(dark),
          primary: dark
              ? Color.lerp(accent, Colors.white, 0.35)
              : Color.lerp(accent, Colors.black, 0.25),
          onPrimary: dark ? Colors.black : Colors.white,
          error: AppColors.error(dark),
          onError: AppColors.onError(dark),
        );
    final controlShape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
    );
    final fonts = GlassFonts.of(
      appearance.fontSet,
      sharedFamilies: appearance.fontFamilies,
    );
    final text = fonts.ui.copyWith(
      fontSize: GlassMetrics.bodyFont,
      letterSpacing: 0,
      height: GlassMetrics.bodyLine / GlassMetrics.bodyFont,
      color: colors.onSurface,
    );
    final caption = text.copyWith(
      fontSize: GlassMetrics.captionFont,
      height: GlassMetrics.captionLine / GlassMetrics.captionFont,
      color: AppColors.onSurfaceTertiary(dark),
    );
    final title = text.copyWith(
      fontFamily: fonts.title.fontFamily,
      fontFamilyFallback: fonts.title.fontFamilyFallback,
    );
    final typography = Typography.material2021(platform: TargetPlatform.macOS);
    final baseText = (dark ? typography.white : typography.black).apply(
      fontFamily: fonts.ui.fontFamily,
      fontFamilyFallback: fonts.ui.fontFamilyFallback,
    );
    final face = AppColors.face(dark);
    final solid = AppColors.solid(dark);
    final focusSide = BorderSide(
      color: accent,
      width: GlassMetrics.focusRingWidth,
    );
    return ThemeData(
      useMaterial3: true,
      platform: TargetPlatform.macOS,
      typography: typography,
      textTheme: baseText.copyWith(
        bodyLarge: text,
        bodyMedium: text,
        labelLarge: text.copyWith(
          fontSize: GlassMetrics.captionFont,
          height: GlassMetrics.captionLine / GlassMetrics.captionFont,
          fontWeight: FontWeight.w500,
        ),
        titleLarge: title.copyWith(
          fontSize: GlassMetrics.dialogTitleFont,
          height: GlassMetrics.dialogTitleLine / GlassMetrics.dialogTitleFont,
          fontWeight: FontWeight.w600,
        ),
        titleMedium: title.copyWith(
          fontSize: GlassMetrics.headingFont,
          height: 22 / GlassMetrics.headingFont,
          fontWeight: FontWeight.w600,
        ),
        bodySmall: caption,
        labelSmall: text.copyWith(
          fontSize: GlassMetrics.microFont,
          height: 16 / GlassMetrics.microFont,
          fontWeight: FontWeight.w600,
        ),
        titleSmall: title.copyWith(
          fontSize: GlassMetrics.headingFont,
          height: 22 / GlassMetrics.headingFont,
          fontWeight: FontWeight.w600,
        ),
        headlineSmall: title.copyWith(
          fontSize: GlassMetrics.pageTitleFont,
          height: 26 / GlassMetrics.pageTitleFont,
          fontWeight: FontWeight.w600,
        ),
      ),
      iconTheme: IconThemeData(
        size: GlassMetrics.icon,
        color: colors.onSurface,
      ),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      splashFactory: NoSplash.splashFactory,
      listTileTheme: ListTileThemeData(
        minLeadingWidth: GlassMetrics.rowIconSize,
        horizontalTitleGap: GlassMetrics.rowIconGap,
        subtitleTextStyle: caption,
      ),
      colorScheme: colors,
      extensions: [
        GlassAccent(accent, foreground: appearance.accentForeground),
        fonts,
      ],
      brightness: brightness,
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: face,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(GlassMetrics.panelRadius),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: solid,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(GlassMetrics.panelRadius),
          side: BorderSide(
            color: AppColors.edge(dark),
            width: GlassMetrics.groupBorderWidth,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: _withButtonStates(
          FilledButton.styleFrom(
            shape: controlShape,
            minimumSize: const Size(
              GlassMetrics.buttonMinWidth,
              GlassMetrics.buttonHeight,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            textStyle: text.copyWith(fontWeight: FontWeight.w600),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            animationDuration: GlassMetrics.transition,
            foregroundColor: accentPair.foreground,
            backgroundColor: accentPair.fill,
            disabledBackgroundColor: colors.onSurface.withValues(alpha: 0.12),
            disabledForegroundColor: colors.onSurface.withValues(alpha: 0.38),
            shadowColor: Colors.transparent,
            elevation: 0,
          ),
          colors: colors,
          focusedSide: BorderSide(
            color: colors.onSurface,
            width: GlassMetrics.focusRingWidth,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _withButtonStates(
          OutlinedButton.styleFrom(
            shape: controlShape,
            minimumSize: const Size(
              GlassMetrics.buttonMinWidth,
              GlassMetrics.buttonHeight,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            textStyle: text,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            animationDuration: GlassMetrics.transition,
            foregroundColor: colors.onSurface,
            backgroundColor: Colors.transparent,
          ),
          colors: colors,
          focusedSide: focusSide,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: _withButtonStates(
          TextButton.styleFrom(
            foregroundColor: colors.onSurface,
            minimumSize: const Size(
              GlassMetrics.buttonMinWidth,
              GlassMetrics.buttonHeight,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            textStyle: text,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            animationDuration: GlassMetrics.transition,
            shape: controlShape,
          ),
          colors: colors,
          focusedSide: focusSide,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: _withButtonStates(
          IconButton.styleFrom(
            minimumSize: const Size.square(GlassMetrics.hitSize),
            maximumSize: const Size.square(GlassMetrics.hitSize),
            iconSize: GlassMetrics.icon,
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            animationDuration: GlassMetrics.transition,
            shape: controlShape,
            foregroundColor: colors.onSurface,
            backgroundColor: Colors.transparent,
          ),
          colors: colors,
          focusedSide: focusSide,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(controlShape),
          foregroundColor: WidgetStatePropertyAll(colors.onSurface),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.primary.withValues(alpha: 0.18)
                : Colors.transparent,
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: solid,
        surfaceTintColor: Colors.transparent,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(backgroundColor: WidgetStatePropertyAll(solid)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStatePropertyAll(colors.onSurface),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? accentPair.fill
              : colors.outlineVariant,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: colors.onSurface.withValues(
          alpha: GlassMetrics.sliderInactiveOpacity,
        ),
        thumbColor: Colors.white,
        overlayColor: accent.withValues(alpha: 0.24),
        trackHeight: GlassMetrics.sliderTrack,
        trackShape: const _UniformSliderTrack(),
        thumbShape: _AccentSliderThumbShape(borderColor: accent),
        overlayShape: const RoundSliderOverlayShape(
          overlayRadius: GlassMetrics.sliderOverlayRadius,
        ),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        showValueIndicator: ShowValueIndicator.never,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? accentPair.fill
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(accentPair.foreground),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) =>
              (states.contains(WidgetState.focused) ||
                  states.contains(WidgetState.hovered))
              ? accent.withValues(alpha: 0.18)
              : Colors.transparent,
        ),
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.focused)) return focusSide;
          if (states.contains(WidgetState.selected)) {
            return BorderSide(color: accentPair.fill, width: 1.5);
          }
          return BorderSide(color: colors.outlineVariant, width: 1.5);
        }),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: accent.withValues(alpha: 0.28),
        selectionHandleColor: accent,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.transparent,
        hintStyle: text.copyWith(color: AppColors.onSurfaceTertiary(dark)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
          borderSide: BorderSide(color: colors.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
          borderSide: BorderSide(color: accent, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
          borderSide: BorderSide(color: colors.error, width: 1.5),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: AppColors.hairline(dark),
        thickness: GlassMetrics.groupDividerThickness,
        space: GlassMetrics.groupDividerThickness,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: dark ? AppColors.tooltipLight : AppColors.charcoal,
          borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
        ),
        textStyle: TextStyle(
          fontSize: GlassMetrics.captionFont,
          color: dark ? AppColors.ink : Colors.white,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: GlassMetrics.space8,
          vertical: GlassMetrics.space4,
        ),
        waitDuration: const Duration(milliseconds: 200),
      ),
    );
  }
}

class GlassAppearance {
  const GlassAppearance({
    this.mode = AppearanceModes.system,
    this.opacity = GlassOpacity.defaultOpacity,
    this.accentLight = SystemHues.blue,
    this.accentDark = SystemHues.blueDark,
    this.accentForeground = AccentForegrounds.auto,
    this.fontSet = FontSet.fallback,
    this.fontsDirectory = '',
    this.fontFamilies = const {},
    this.material = GlassMaterials.native,
    this.prefersOpaqueGlass = false,
    this.highContrast = false,
  });
  final String mode;
  final double opacity;
  final Color accentLight;
  final Color accentDark;

  final String accentForeground;
  final FontSet fontSet;
  final String fontsDirectory;
  final Map<String, String> fontFamilies;
  final String material;
  final bool prefersOpaqueGlass;
  final bool highContrast;

  bool isHighContrast(BuildContext context) =>
      highContrast || MediaQuery.highContrastOf(context);

  double get _relativeTransparency =>
      (1 - opacity) / (GlassOpacity.maximumTransparencyPercent / 100);
  static final current = ValueNotifier(const GlassAppearance());

  static GlassAppearance of(BuildContext context) {
    context.dependOnInheritedWidgetOfExactType<_GlassAppearanceScope>();
    return current.value;
  }

  static const channel = MethodChannel(ChannelNames.appearance);

  factory GlassAppearance.fromMap(Map<Object?, Object?> map) {
    final mode =
        map[PreferenceKeys.glassAppearance] as String? ??
        AppearanceModes.system;
    if (!AppearanceModes.values.contains(mode)) {
      throw const FormatException('外观模式无效。');
    }
    final accentLight = map[AppearanceKeys.accentLight];
    final accentDark = map[AppearanceKeys.accentDark];
    if (accentLight is! int || accentDark is! int) {
      throw const FormatException('外观快照缺少系统强调色。');
    }
    final foreground =
        map[PreferenceKeys.accentForeground] as String? ??
        AccentForegrounds.auto;
    if (!AccentForegrounds.isValid(foreground)) {
      throw const FormatException('外观快照的前景色无效。');
    }
    final material =
        map[AppearanceKeys.glassMaterial] as String? ?? GlassMaterials.native;
    if (!GlassMaterials.values.contains(material)) {
      throw const FormatException('外观快照的玻璃材质无效。');
    }
    return GlassAppearance(
      mode: mode,
      opacity: (map[PreferenceKeys.glassOpacity] as num).toDouble(),
      accentLight: Color(accentLight),
      accentDark: Color(accentDark),
      accentForeground: foreground,
      fontSet: FontSet.parse(map[PreferenceKeys.fontSet]),
      fontsDirectory: map[AppearanceKeys.fontsDirectory] as String? ?? '',
      fontFamilies: Map<String, String>.unmodifiable(
        map[AppearanceKeys.fontFamilies] as Map? ?? const {},
      ),
      material: material,
      prefersOpaqueGlass: map[AppearanceKeys.prefersOpaqueGlass] as bool,
      highContrast: map[AppearanceKeys.highContrast] == true,
    );
  }

  double overlayRadius(double radius) => material == GlassMaterials.native
      ? radius
      : GlassMetrics.systemWindowRadius;

  GlassAppearance withFontSet(FontSet value) => GlassAppearance(
    mode: mode,
    opacity: opacity,
    accentLight: accentLight,
    accentDark: accentDark,
    accentForeground: accentForeground,
    fontSet: value,
    fontsDirectory: fontsDirectory,
    fontFamilies: fontFamilies,
    material: material,
    prefersOpaqueGlass: prefersOpaqueGlass,
    highContrast: highContrast,
  );

  @override
  bool operator ==(Object other) =>
      other is GlassAppearance &&
      other.mode == mode &&
      other.opacity == opacity &&
      other.accentLight == accentLight &&
      other.accentDark == accentDark &&
      other.accentForeground == accentForeground &&
      other.fontSet == fontSet &&
      other.fontsDirectory == fontsDirectory &&
      mapEquals(other.fontFamilies, fontFamilies) &&
      other.material == material &&
      other.prefersOpaqueGlass == prefersOpaqueGlass &&
      other.highContrast == highContrast;

  @override
  int get hashCode => Object.hash(
    mode,
    opacity,
    accentLight,
    accentDark,
    accentForeground,
    fontSet,
    fontsDirectory,
    Object.hashAllUnordered(
      fontFamilies.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    material,
    prefersOpaqueGlass,
    highContrast,
  );

  ThemeMode get themeMode => switch (mode) {
    AppearanceModes.light => ThemeMode.light,
    AppearanceModes.dark => ThemeMode.dark,
    _ => ThemeMode.system,
  };
}

class NativeGlassApp extends StatefulWidget {
  const NativeGlassApp({
    super.key,
    required this.home,
    this.title = '',
    this.transparent = false,
  });
  final bool transparent;
  final Widget home;
  final String title;

  @override
  State<NativeGlassApp> createState() => _NativeGlassAppState();
}

class _NativeGlassAppState extends State<NativeGlassApp> {
  @override
  void initState() {
    super.initState();
    GlassAppearance.channel.setMethodCallHandler((call) async {
      if (call.method == MethodNames.appearanceChanged) {
        await _apply(Map<Object?, Object?>.from(call.arguments as Map));
      }
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    final value = await GlassAppearance.channel
        .invokeMapMethod<Object?, Object?>(MethodNames.getAppearance);
    if (mounted && value != null) await _apply(value);
  }

  Future<void> _apply(Map<Object?, Object?> snapshot) async {
    final appearance = GlassAppearance.fromMap(snapshot);
    FontState.current.value = FontState.fromMap(
      snapshot[AppearanceKeys.fontState] as Map? ?? const {},
    );
    final loaded = await FontRegistry.ensure(
      appearance.fontSet,
      appearance.fontsDirectory,
      appearance.fontFamilies,
    );
    if (!mounted) return;
    GlassAppearance.current.value = loaded
        ? appearance
        : appearance.withFontSet(FontSet.fallback);
  }

  @override
  void dispose() {
    GlassAppearance.channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<GlassAppearance>(
    valueListenable: GlassAppearance.current,
    builder: (context, appearance, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: widget.title,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      themeMode: appearance.themeMode,
      theme: NativeGlassTheme.data(Brightness.light, appearance),
      darkTheme: NativeGlassTheme.data(Brightness.dark, appearance),
      builder: (context, child) => _GlassAppearanceScope(
        child: widget.transparent || widget.home is NativeGlassWindowPage
            ? child!
            : switch (appearance.material) {
                GlassMaterials.opaque => ColoredBox(
                  color: Theme.of(context).colorScheme.surface,
                  child: child,
                ),
                GlassMaterials.acrylic => ColoredBox(
                  color:
                      (Theme.of(context).brightness == Brightness.dark
                              ? Colors.black
                              : Colors.white)
                          .withValues(
                            alpha: GlassMetrics.glassTint * appearance.opacity,
                          ),
                  child: child,
                ),
                _ => child!,
              },
      ),
      home: widget.home,
    ),
  );
}

class _GlassAppearanceScope
    extends InheritedNotifier<ValueNotifier<GlassAppearance>> {
  _GlassAppearanceScope({required super.child})
    : super(notifier: GlassAppearance.current);
}

class _GlassMaterialScope extends InheritedWidget {
  const _GlassMaterialScope({required super.child});

  @override
  bool updateShouldNotify(_GlassMaterialScope oldWidget) => false;
}

class GlassAccent extends ThemeExtension<GlassAccent> {
  const GlassAccent(this.color, {this.foreground = AccentForegrounds.auto});
  final Color color;
  final String foreground;

  Color get onAccent => AccentForegrounds.colorOf(foreground)!;

  @override
  GlassAccent copyWith({Color? color, String? foreground}) => GlassAccent(
    color ?? this.color,
    foreground: foreground ?? this.foreground,
  );

  @override
  GlassAccent lerp(covariant GlassAccent? other, double t) => other == null
      ? this
      : GlassAccent(
          Color.lerp(color, other.color, t)!,
          foreground: t < 0.5 ? foreground : other.foreground,
        );
}
