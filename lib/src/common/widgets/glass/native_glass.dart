import '../icon/line_icon.dart';
import '../../constants/protocol/method_names.dart';
import '../../constants/protocol/channel_names.dart';
import '../../constants/protocol/preference_keys.dart';
import '../../constants/protocol/platform_view_types.dart';
import '../../constants/protocol/shortcut_keys.dart';
import '../../constants/style/glass_metrics.dart';
import '../../constants/style/interaction_metrics.dart';
import '../../constants/style/motion_metrics.dart';
import '../../constants/style/appearance_modes.dart';
import '../../constants/style/font_sets.dart';
import '../../fonts/font_registry.dart';
import '../../fonts/font_state.dart';
import '../../utils/shortcut_tokens.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:motor/motor.dart';

import '../motion/app_motion.dart';
import '../../constants/style/app_colors.dart';
import '../feedback/focus_visibility.dart';
import 'glass_typography.dart';

export 'glass_typography.dart';

part 'native_glass_inputs.dart';
part 'native_glass_menu.dart';
part 'native_glass_layout.dart';
part 'native_glass_dialogs.dart';
part 'native_glass_theme.dart';

class NativeGlassWindowPage extends StatelessWidget {
  const NativeGlassWindowPage({
    super.key,
    required this.child,
    this.glass = false,
  });
  final Widget child;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    if (!glass) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: child,
      );
    }
    return ColoredBox(
      color: NativeGlassTheme._windowTintOf(
        context,
        GlassAppearance.of(context),
      ),
      child: child,
    );
  }
}

class NativeGlassSurface extends StatelessWidget {
  const NativeGlassSurface({
    super.key,
    required this.child,
    this.radius,
    this.material = false,
    this.windowTint = false,
    this.busy = false,
  });

  final Widget child;
  final double? radius;

  final bool material;
  final bool windowTint;

  final bool busy;

  static ButtonStyleButton? _inspectButton(Widget child) {
    Widget current = child;
    while (true) {
      if (current is ButtonStyleButton) return current;
      if (current is Semantics && current.child != null) {
        current = current.child!;
      } else if (current is MergeSemantics && current.child != null) {
        current = current.child!;
      } else if (current is SizedBox && current.child != null) {
        current = current.child!;
      } else if (current is ConstrainedBox && current.child != null) {
        current = current.child!;
      } else if (current is Tooltip && current.child != null) {
        current = current.child!;
      } else if (current is KeyedSubtree) {
        current = current.child;
      } else if (current is Padding && current.child != null) {
        current = current.child!;
      } else {
        return null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final button = _inspectButton(child);
    final radius =
        this.radius ??
        (material ? GlassMetrics.controlRadius : GlassMetrics.panelRadius);
    if (material && button != null) {
      return _buildButton(context, radius: radius, button: button);
    }
    final brightness = Theme.of(context).brightness;
    final highContrast = MediaQuery.highContrastOf(context);
    final activeLayer = ModalRoute.isCurrentOf(context) != false;
    if (material &&
        context.dependOnInheritedWidgetOfExactType<_GlassMaterialScope>() !=
            null) {
      return child;
    }
    if (!material) {
      return ClipRSuperellipse(
        borderRadius: BorderRadius.circular(radius),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surface
              .withValues(alpha: GlassMetrics.surfaceOpacity),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );
    }
    final appearance = GlassAppearance.of(context);
    final glass = ClipRSuperellipse(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        children: [
          if (!activeLayer || appearance.material == GlassMaterials.opaque)
            Positioned.fill(
              child: ColoredBox(color: Theme.of(context).colorScheme.surface),
            )
          else if (appearance.material == GlassMaterials.acrylic)
            Positioned.fill(
              child: ColoredBox(
                color: windowTint
                    ? NativeGlassTheme._windowTintOf(context, appearance)
                    : NativeGlassTheme._acrylicControlTintOf(
                        context,
                        appearance,
                      ),
              ),
            )
          else
            Positioned.fill(
              child: ExcludeFocus(
                child: ExcludeSemantics(
                  child: AppKitView(
                    key: ValueKey((
                      brightness,
                      highContrast,
                      radius,
                      windowTint,
                    )),
                    viewType: PlatformViewTypes.nativeGlass,
                    creationParams: {
                      'cornerRadius': radius,
                      'brightness': brightness.name,
                      'highContrast': highContrast,
                      AppearanceKeys.windowTint: windowTint,
                    },
                    creationParamsCodec: const StandardMessageCodec(),
                    hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                  ),
                ),
              ),
            ),
          Material(
            type: MaterialType.transparency,
            child: _GlassMaterialScope(child: child),
          ),
        ],
      ),
    );
    return _busyRing(context, radius, glass);
  }

  Widget _busyRing(BuildContext context, double radius, Widget content) =>
      Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        heightFactor: 1,
        child: BusyRing(
          active: busy,
          color: NativeGlassTheme.accentOf(context),
          radius: radius + MotionMetrics.busyRingOutset,
          child: content,
        ),
      );

  Widget _buildButton(
    BuildContext context, {
    required double radius,
    required ButtonStyleButton button,
  }) => GestureDetector(
    excludeFromSemantics: true,
    behavior: HitTestBehavior.opaque,
    onTap: button.onPressed,
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: GlassMetrics.hitSize,
        minHeight: GlassMetrics.hitSize,
      ),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        heightFactor: 1,
        child: _busyRing(
          context,
          radius,
          NativeGlassButtonFeedback(
            radius: radius,
            enabled: button.onPressed != null,
            accentButton: button is FilledButton &&
                button.style?.backgroundColor == null,
            child: button is FilledButton
                ? child
                : DecoratedBox(
                    decoration: NativeGlassTheme.faceDecoration(
                      Theme.of(context).brightness,
                      radius: radius,
                    ),
                    child: child,
                  ),
          ),
        ),
      ),
    ),
  );
}

class NativeGlassButtonFeedback extends StatefulWidget {
  const NativeGlassButtonFeedback({
    super.key,
    required this.child,
    required this.radius,
    required this.enabled,
    this.inset = EdgeInsets.zero,
    this.hoverFeedback = true,
    this.accentButton = false,
    this.pressScale = InteractionMetrics.pressedScale,
  });

  final Widget child;
  final double radius;
  final bool enabled;
  final EdgeInsets inset;
  final bool hoverFeedback;
  final bool accentButton;
  final double pressScale;

  @override
  State<NativeGlassButtonFeedback> createState() =>
      _NativeGlassButtonFeedbackState();
}

class _NativeGlassButtonFeedbackState extends State<NativeGlassButtonFeedback> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final outerTheme = Theme.of(context);
    final colors = outerTheme.colorScheme;
    final accent = NativeGlassTheme.accentOf(context);
    final reduced = AppMotion.reduced(context);
    final active = widget.enabled && widget.hoverFeedback;
    final accentHovered = active && widget.accentButton && _hovered && !_pressed;
    final hoverFill = accentHovered
        ? NativeGlassTheme.accentHoverFill(
            accent,
            NativeGlassTheme.onAccentOf(context),
          )
        : null;
    final background = widget.accentButton && widget.enabled
        ? WidgetStatePropertyAll(hoverFill ?? accent)
        : null;
    final layer = InteractionMetrics.layer(
      colors,
      hovered: active && _hovered && !widget.accentButton,
      pressed: active && _pressed,
    );
    final side = _focused && widget.enabled
        ? BorderSide(color: accent, width: GlassMetrics.focusRingWidth)
        : BorderSide.none;

    const transparentOverlay = WidgetStatePropertyAll(Colors.transparent);
    final noneSide = const WidgetStatePropertyAll(BorderSide.none);
    final cleanChild = Theme(
      data: outerTheme.copyWith(
        filledButtonTheme: FilledButtonThemeData(
          style: outerTheme.filledButtonTheme.style?.copyWith(
            backgroundColor: background,
            overlayColor: transparentOverlay,
            side: noneSide,
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: outerTheme.outlinedButtonTheme.style?.copyWith(
            overlayColor: transparentOverlay,
            side: noneSide,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: outerTheme.textButtonTheme.style?.copyWith(
            backgroundColor: background,
            overlayColor: transparentOverlay,
            side: noneSide,
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: outerTheme.iconButtonTheme.style?.copyWith(
            overlayColor: transparentOverlay,
            side: noneSide,
          ),
        ),
      ),
      child: widget.child,
    );

    final duration = reduced ? Duration.zero : GlassMetrics.transition;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (value) =>
          setState(() => _focused = value && FocusVisibility.fromKeyboard),
      onKeyEvent: (_, event) {
        if (event.logicalKey == LogicalKeyboardKey.space ||
            event.logicalKey == LogicalKeyboardKey.enter) {
          setState(() => _pressed = event is! KeyUpEvent);
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        cursor: widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: Listener(
          onPointerDown: (_) => setState(() => _pressed = true),
          onPointerUp: (_) => setState(() => _pressed = false),
          onPointerCancel: (_) => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed && widget.enabled && !reduced
                ? widget.pressScale
                : 1.0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: Stack(
              children: [
                if (accentHovered && hoverFill == null)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(widget.radius),
                        ),
                        shadows: const [InteractionMetrics.accentHoverShadow],
                      ),
                    ),
                  ),
                cleanChild,
                Positioned.fill(
                  child: IgnorePointer(
                    child: Padding(
                      padding: widget.inset,
                      child: AnimatedContainer(
                        duration: duration,
                        decoration: ShapeDecoration(
                          color: layer,
                          shape: RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(widget.radius),
                            side: side,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
