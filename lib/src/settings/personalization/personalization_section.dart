import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/translation/pronunciation.dart';
import '../../common/constants/protocol/preference_keys.dart';
import '../../common/constants/style/appearance_modes.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/style/interaction_metrics.dart';
import '../../common/fonts/font_state.dart';
import '../../common/preferences/app_settings.dart';
import '../../common/utils/color_hex.dart';
import '../../common/widgets/feedback/app_tooltip.dart';
import '../../common/widgets/feedback/focus_visibility.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../../common/widgets/icon/line_icon.dart';
import '../../common/widgets/motion/app_motion.dart';
import '../../common/widgets/color/color_picker.dart';
import '../settings_session.dart';
import 'font_set_picker.dart';

List<Widget> buildPersonalizationGroups(
  BuildContext context,
  AppSettings settings,
  SettingsSession session,
) => [
  NativeGlassGroup(
    title: '外观与强调色',
    children: [
      NativeGlassSettingRow(
        title: '外观',
        leading: const NativeGlassRowIcon(icon: LucideIcons.contrast),
        child: NativeGlassSegments<String>(
          value: settings.glassAppearance,
          options: AppearanceModes.labels,
          onChanged: (value) =>
              session.edit(() => settings.glassAppearance = value),
        ),
      ),
      NativeGlassSettingRow(
        title: '强调色',
        leading: const NativeGlassRowIcon(icon: LucideIcons.palette),
        child: _SwatchPicker(
          keyPrefix: 'accent-color',
          options: [
            for (final id in AccentColors.values)
              (
                id: id,
                label: AccentColors.labels[id]!,
                colors: AccentColors.swatches[id],
                sweep: id == AccentColors.system
                    ? AccentColors.systemSweep
                    : null,
                icon: null,
              ),
          ],
          value: settings.accentColor,
          customColors: (value) => AccentColors.pairOf(value)!,
          onChanged: (value) =>
              session.edit(() => settings.accentColor = value),
          onPreview: (value) => session.previewAppearance(
            value == null ? null : {PreferenceKeys.accentColor: value},
          ),
        ),
      ),
      NativeGlassSettingRow(
        title: '前景色',
        caption: _foregroundWarning(context, settings) ?? '强调色实底上的图标线条与文字',
        captionWarning: _foregroundWarning(context, settings) != null,
        leading: const NativeGlassRowIcon(icon: LucideIcons.type),
        child: _SwatchPicker(
          keyPrefix: 'accent-foreground',
          options: [
            (
              id: AccentForegrounds.auto,
              label: AccentForegrounds.labels[AccentForegrounds.auto]!,
              colors: null,
              sweep: null,
              icon: LucideIcons.contrast,
            ),
            for (final id in [AccentForegrounds.white, AccentForegrounds.black])
              (
                id: id,
                label: AccentForegrounds.labels[id]!,
                colors: (
                  light: AccentForegrounds.colors[id]!,
                  dark: AccentForegrounds.colors[id]!,
                ),
                sweep: null,
                icon: null,
              ),
          ],
          value: settings.accentForeground,
          customColors: (value) {
            final color = AccentForegrounds.colorOf(value)!;
            return (light: color, dark: color);
          },
          onChanged: (value) =>
              session.edit(() => settings.accentForeground = value),
          onPreview: (value) => session.previewAppearance(
            value == null ? null : {PreferenceKeys.accentForeground: value},
          ),
        ),
      ),
    ],
  ),
  NativeGlassGroup(
    children: [
      NativeGlassSettingRow(
        title: '窗口透明度',
        leading: const NativeGlassRowIcon(icon: LucideIcons.droplet),
        caption: '数值越大越透明，最高 80%；系统开启“减少透明度”时不生效',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: GlassMetrics.sliderMinWidth,
              height: GlassMetrics.sliderHeight,
              child: Slider(
                value: 100 - 100 * settings.glassOpacity,
                min: GlassOpacity.minimumTransparencyPercent,
                max: GlassOpacity.maximumTransparencyPercent,
                divisions:
                    (GlassOpacity.maximumTransparencyPercent -
                            GlassOpacity.minimumTransparencyPercent)
                        .toInt(),
                semanticFormatterCallback: (value) => '${value.round()}%',
                onChanged: (value) {
                  session.edit(
                    () => settings.glassOpacity = (100 - value.round()) / 100,
                    submit: false,
                  );
                  session.previewAppearance({
                    PreferenceKeys.glassOpacity: settings.glassOpacity,
                  });
                },
                onChangeStart: (_) => session.startAdjusting(),
                onChangeEnd: (_) => session.finishAdjusting(),
              ),
            ),
            const SizedBox(width: GlassMetrics.space8),
            SizedBox(
              width: GlassMetrics.sliderValueWidth,
              child: Text(
                '${(100 - 100 * settings.glassOpacity).round()}%',
                textAlign: TextAlign.right,
                style: Theme.of(context).textTheme.bodySmall!.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
      NativeGlassDropdown<Pronunciation>(
        label: '拼音与音标',
        leading: const NativeGlassRowIcon(icon: LucideIcons.languages),
        value: settings.pronunciation,
        items: {for (final mode in Pronunciation.values) mode: mode.label},
        onChanged: (mode) => session.edit(() => settings.pronunciation = mode),
      ),
      ValueListenableBuilder<FontState>(
        valueListenable: FontState.current,
        builder: (context, fonts, _) => FontSetPicker(
          value: settings.fontSet,
          state: fonts,
          onSelect: (set) => session.edit(() => settings.fontSet = set),
          onDownload: (set) => session.fontRequest(
            DartEngineMethodNames.downloadFontSet,
            set.name,
          ),
          onCancel: () =>
              session.openSystemPane(DartEngineMethodNames.cancelFontDownload),
          onUninstall: (set) => session.fontRequest(
            DartEngineMethodNames.uninstallFontSet,
            set.name,
          ),
        ),
      ),
    ],
  ),
];

String? _foregroundWarning(BuildContext context, AppSettings settings) {
  final foreground = AccentForegrounds.colorOf(settings.accentForeground)!;
  final ratio = NativeGlassTheme.contrastRatio(
    foreground,
    NativeGlassTheme.accentFillOf(context),
  );
  const minimum = AccentForegrounds.minimumContrast;
  if (ratio >= minimum) return null;
  return '与当前强调色对比度 ${ratio.toStringAsFixed(1)}:1，低于 $minimum:1，可能看不清';
}

typedef _SwatchOption = ({
  String id,
  String label,
  ({Color light, Color dark})? colors,
  List<Color>? sweep,
  IconData? icon,
});

class _SwatchPicker extends StatefulWidget {
  const _SwatchPicker({
    required this.keyPrefix,
    required this.options,
    required this.value,
    required this.customColors,
    required this.onChanged,
    required this.onPreview,
  });

  final String keyPrefix;
  final List<_SwatchOption> options;
  final String value;
  final ({Color light, Color dark}) Function(String value) customColors;
  final ValueChanged<String> onChanged;
  final ValueChanged<String?> onPreview;

  @override
  State<_SwatchPicker> createState() => _SwatchPickerState();
}

class _SwatchPickerState extends State<_SwatchPicker> {
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final custom = AccentColors.isCustom(widget.value);
    final customColors = custom ? widget.customColors(widget.value) : null;
    final initial = customColors?.light ?? NativeGlassTheme.accentOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            for (final option in widget.options)
              _AccentColorSwatch(
                id: option.id,
                keyPrefix: widget.keyPrefix,
                label: option.label,
                selected: widget.value == option.id,
                swatchColor: switch (option.colors) {
                  null => null,
                  final pair => dark ? pair.dark : pair.light,
                },
                sweep: option.sweep,
                icon: option.icon,
                onSelected: () {
                  setState(() => _editing = false);
                  widget.onChanged(option.id);
                },
              ),
            _AccentColorSwatch(
              id: 'custom',
              keyPrefix: widget.keyPrefix,
              label: '自定义',
              selected: custom,
              swatchColor: customColors == null
                  ? null
                  : (dark ? customColors.dark : customColors.light),
              icon: custom ? null : LucideIcons.pipette,
              onSelected: () => setState(() => _editing = !_editing),
            ),
          ],
        ),
        if (_editing)
          Padding(
            padding: const EdgeInsets.only(top: GlassMetrics.space8),
            child: NativeGlassSurface(
              material: true,
              radius: GlassMetrics.menuRadius,
              child: ColorPicker(
                initial: (color: initial, gradient: null),
                allowGradient: false,
                onPreview: (color) => widget.onPreview(colorHex(color)),
                onApply: (fill) {
                  setState(() => _editing = false);
                  widget.onChanged(colorHex(fill.color));
                },
                onCancel: () {
                  setState(() => _editing = false);
                  widget.onPreview(null);
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _AccentColorSwatch extends StatefulWidget {
  const _AccentColorSwatch({
    required this.id,
    this.keyPrefix = 'accent-color',
    required this.label,
    required this.selected,
    required this.swatchColor,
    required this.onSelected,
    this.sweep,
    this.icon,
  });

  final String id;
  final String keyPrefix;
  final String label;
  final bool selected;
  final Color? swatchColor;
  final List<Color>? sweep;
  final IconData? icon;
  final VoidCallback onSelected;

  @override
  State<_AccentColorSwatch> createState() => _AccentColorSwatchState();
}

class _AccentColorSwatchState extends State<_AccentColorSwatch> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduced = AppMotion.reduced(context);
    final accent = NativeGlassTheme.accentOf(context);
    final ringColor = widget.swatchColor ?? accent;
    final scale = reduced
        ? 1.0
        : _pressed
        ? InteractionMetrics.pressedScale
        : _hovered
        ? InteractionMetrics.swatchHoverScale
        : 1.0;

    final sweep = widget.sweep;
    final fillDecoration = BoxDecoration(
      shape: BoxShape.circle,
      color:
          widget.swatchColor ??
          (sweep == null
              ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08)
              : null),
      gradient: widget.swatchColor == null && sweep != null
          ? SweepGradient(colors: sweep)
          : null,
      border: Border.all(
        color: (dark ? Colors.white : Colors.black).withValues(alpha: 0.16),
        width: GlassMetrics.groupBorderWidth,
      ),
    );

    return Semantics(
      label: widget.label,
      selected: widget.selected,
      button: true,
      onTap: widget.onSelected,
      child: AppTooltip(
        message: widget.label,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onFocusChange: (v) =>
              setState(() => _focused = v && FocusVisibility.fromKeyboard),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onSelected();
                return null;
              },
            ),
          },
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() {
              _hovered = false;
              _pressed = false;
            }),
            child: Listener(
              onPointerDown: (_) => setState(() => _pressed = true),
              onPointerUp: (_) => setState(() => _pressed = false),
              onPointerCancel: (_) => setState(() => _pressed = false),
              child: GestureDetector(
                key: ValueKey('${widget.keyPrefix}-${widget.id}'),
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onTap: widget.onSelected,
                child: SizedBox.square(
                  dimension: GlassMetrics.hitSize,
                  child: Center(
                    child: AnimatedScale(
                      scale: scale,
                      duration: reduced
                          ? Duration.zero
                          : GlassMetrics.transition,
                      curve: Curves.easeOutCubic,
                      child: Container(
                        width: 26,
                        height: 26,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: _focused
                              ? Border.all(
                                  color: accent,
                                  width: GlassMetrics.focusRingWidth,
                                )
                              : widget.selected
                              ? Border.all(
                                  color: ringColor.withValues(alpha: 0.72),
                                  width: 1.5,
                                )
                              : null,
                        ),
                        child: DecoratedBox(
                          decoration: fillDecoration,
                          child: !widget.selected && widget.icon != null
                              ? LineIcon(
                                  widget.icon,
                                  size: 12,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                )
                              : widget.selected
                              ? Center(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.black.withValues(
                                          alpha: 0.22,
                                        ),
                                        width: 0.5,
                                      ),
                                    ),
                                    child: const SizedBox.square(dimension: 7),
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
