import 'package:material_ui/material_ui.dart';

import '../../constants/style/glass_metrics.dart';
import '../icon/line_icon.dart';
import 'native_glass.dart';

class GlassEmptyState extends StatelessWidget {
  const GlassEmptyState({
    super.key,
    this.icon,
    this.illustration,
    required this.title,
    this.prefix = '',
    this.shortcutTokens = const [],
    this.suffix = '',
    this.action,
  }) : assert((icon == null) != (illustration == null));

  final IconData? icon;
  final Widget? illustration;
  final String title;
  final String prefix;
  final List<String> shortcutTokens;
  final String suffix;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bodyStyle = GlassTextStyles.body(context)
        .copyWith(color: colors.onSurfaceVariant);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GlassMetrics.pagePadding),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (illustration case final picture?) ...[
                picture,
                const SizedBox(height: GlassMetrics.space24),
              ] else ...[
                LineIcon(icon, size: 32, color: colors.onSurfaceVariant),
                const SizedBox(height: GlassMetrics.space8),
              ],
              GlassText.sectionTitle(title, textAlign: TextAlign.center),
              const SizedBox(height: GlassMetrics.space8),
              if (shortcutTokens.isEmpty)
                Text(
                  '$prefix$suffix',
                  textAlign: TextAlign.center,
                  style: bodyStyle,
                )
              else if (prefix.isEmpty && suffix.isEmpty)
                NativeGlassKeycaps(tokens: shortcutTokens)
              else
                Text.rich(
                  TextSpan(
                    style: bodyStyle,
                    children: [
                      TextSpan(text: prefix),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: GlassMetrics.space4,
                          ),
                          child: NativeGlassKeycaps(tokens: shortcutTokens),
                        ),
                      ),
                      if (suffix.isNotEmpty) TextSpan(text: suffix),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              if (action case final action?) ...[
                const SizedBox(height: GlassMetrics.space8),
                action,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
