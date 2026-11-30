import 'package:flutter/material.dart';

import '../constants/font_sets.dart';
import '../constants/glass_metrics.dart';

class GlassFonts extends ThemeExtension<GlassFonts> {
  const GlassFonts({required this.ui, required this.body, required this.title});

  final TextStyle ui;
  final TextStyle body;
  final TextStyle title;

  static TextStyle _style(FontPair pair) => TextStyle(
    fontFamily: pair.latin.family,
    fontFamilyFallback: [pair.cjk.family],
  );

  factory GlassFonts.of(FontSet set) => GlassFonts(
    ui: _style(set.ui),
    body: _style(set.body),
    title: _style(set.title),
  );

  static const _systemCjkLanguages = {'ja', 'ko', 'zh-TW', 'zh-HK', 'zh-Hant'};

  TextStyle bodyFor(String? language) {
    if (language == null ||
        !_systemCjkLanguages.contains(language) &&
            !_systemCjkLanguages.contains(language.split('-').first)) {
      return body;
    }
    final code = language.split('-').first;
    return TextStyle(
      fontFamily: body.fontFamily,
      locale: code == 'zh'
          ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')
          : Locale(code),
    );
  }

  static GlassFonts resolve(BuildContext context) =>
      Theme.of(context).extension<GlassFonts>() ??
      GlassFonts.of(FontSet.fallback);

  @override
  GlassFonts copyWith({TextStyle? ui, TextStyle? body, TextStyle? title}) =>
      GlassFonts(
        ui: ui ?? this.ui,
        body: body ?? this.body,
        title: title ?? this.title,
      );

  @override
  GlassFonts lerp(GlassFonts? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

enum GlassTextRole {
  pageTitle,
  cardHeader,
  sectionTitle,
  body,
  fieldLabel,
  caption,
  label,
  eyebrow,
  status,
}

abstract final class GlassTextStyles {
  static TextStyle pageTitle(BuildContext context) =>
      Theme.of(context).textTheme.headlineSmall!;

  static TextStyle cardHeader(BuildContext context) =>
      Theme.of(context).textTheme.titleSmall!;

  static TextStyle sectionTitle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium!;

  static TextStyle body(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium!;

  static TextStyle fieldLabel(BuildContext context) =>
      body(context).copyWith(fontWeight: FontWeight.w600);

  static TextStyle caption(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall!;

  static TextStyle label(BuildContext context) =>
      Theme.of(context).textTheme.labelLarge!;

  static TextStyle eyebrow(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall!.copyWith(
        letterSpacing: 0.2,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );

  static TextStyle status(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall!;

  static TextStyle reading(
    BuildContext context, {
    String? language,
    TextStyle? base,
  }) {
    final fontStyle = GlassFonts.resolve(context).bodyFor(language);
    return (base ?? body(context)).copyWith(
      fontFamily: fontStyle.fontFamily,
      fontFamilyFallback: fontStyle.fontFamilyFallback ?? const [],
      locale: fontStyle.locale,
    );
  }

  static TextStyle of(BuildContext context, GlassTextRole role) => switch (role) {
    GlassTextRole.pageTitle => pageTitle(context),
    GlassTextRole.cardHeader => cardHeader(context),
    GlassTextRole.sectionTitle => sectionTitle(context),
    GlassTextRole.body => body(context),
    GlassTextRole.fieldLabel => fieldLabel(context),
    GlassTextRole.caption => caption(context),
    GlassTextRole.label => label(context),
    GlassTextRole.eyebrow => eyebrow(context),
    GlassTextRole.status => status(context),
  };
}

class GlassText extends StatelessWidget {
  const GlassText(
    this.data, {
    super.key,
    required this.role,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  });

  const GlassText.pageTitle(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.pageTitle;

  const GlassText.cardHeader(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.cardHeader;

  const GlassText.sectionTitle(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.sectionTitle;

  const GlassText.body(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.body;

  const GlassText.fieldLabel(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.fieldLabel;

  const GlassText.caption(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.caption;

  const GlassText.label(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.label;

  const GlassText.eyebrow(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.eyebrow;

  const GlassText.status(
    this.data, {
    super.key,
    this.color,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.style,
  }) : role = GlassTextRole.status;

  final String data;
  final GlassTextRole role;
  final Color? color;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    var resolved = GlassTextStyles.of(context, role);
    if (style != null) resolved = resolved.merge(style);
    if (color != null) resolved = resolved.copyWith(color: color);
    return Text(
      data,
      style: resolved,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
    );
  }
}

class NativeGlassCardHeader extends StatelessWidget {
  const NativeGlassCardHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: GlassMetrics.rowHeight),
    child: Row(
      children: [
        Expanded(child: GlassText.cardHeader(title)),
        if (trailing != null) ...[
          const SizedBox(width: GlassMetrics.space12),
          trailing!,
        ],
      ],
    ),
  );
}
