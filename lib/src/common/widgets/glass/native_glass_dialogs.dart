part of 'native_glass.dart';

class NativeGlassDialog extends StatelessWidget {
  const NativeGlassDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.maxWidth = 568,
  });
  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final double maxWidth;

  static Future<bool> confirm({
    required BuildContext context,
    required String title,
    required String message,
    String confirmLabel = '确认',
    String cancelLabel = '取消',
    bool destructive = false,
  }) async {
    final colors = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => NativeGlassDialog(
        maxWidth: 420,
        title: Text(title),
        content: GlassText.body(message, color: colors.onSurfaceVariant),
        actions: [
          NativeGlassSurface(
            material: true,
            child: TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(cancelLabel),
            ),
          ),
          NativeGlassSurface(
            material: true,
            child: FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: colors.error,
                      foregroundColor: colors.onError,
                    )
                  : null,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  @override
  Widget build(BuildContext context) => BouncyPresence(
    fromScale: 0.94,
    child: Dialog(
      backgroundColor: Theme.of(context).dialogTheme.backgroundColor,
      insetPadding: const EdgeInsets.all(GlassMetrics.space24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: GlassMetrics.dialogPaddingX,
            vertical: GlassMetrics.dialogPaddingY,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DefaultTextStyle(
                style: GlassTextStyles.dialogTitle(context),
                child: title,
              ),
              const SizedBox(height: GlassMetrics.space16),
              Flexible(
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context)
                      .copyWith(scrollbars: false),
                  child: content,
                ),
              ),
              const SizedBox(height: GlassMetrics.space16),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: GlassMetrics.space8,
                overflowSpacing: GlassMetrics.space8,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

enum NativeGlassBannerTone { error, warning, info }

class NativeGlassBanner extends StatelessWidget {
  const NativeGlassBanner({
    super.key,
    required this.message,
    this.tone = NativeGlassBannerTone.error,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final NativeGlassBannerTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme.bodyMedium!;
    final (icon, foreground) = switch (tone) {
      NativeGlassBannerTone.error => (LucideIcons.circleAlert, colors.error),
      NativeGlassBannerTone.warning => (
        LucideIcons.triangleAlert,
        AppColors.warning(theme.brightness == Brightness.dark),
      ),
      NativeGlassBannerTone.info => (LucideIcons.info, colors.onSurfaceVariant),
    };
    return Semantics(
      liveRegion: tone != NativeGlassBannerTone.info,
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: GlassMetrics.hitSize,
            child: LineIcon(
              icon,
              size: GlassMetrics.inlineIcon,
              color: foreground,
            ),
          ),
          const SizedBox(width: GlassMetrics.space8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: (GlassMetrics.hitSize - GlassMetrics.bodyLine) / 2,
              ),
              child: Text(message, style: text.copyWith(color: foreground)),
            ),
          ),
          if (actionLabel != null) ...[
            const SizedBox(width: GlassMetrics.space8),
            SizedBox(
              height: GlassMetrics.hitSize,
              child: Center(
                child: NativeGlassButtonFeedback(
                  radius: GlassMetrics.smallRadius,
                  enabled: onAction != null,
                  child: TextButton(
                    onPressed: onAction,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.primary,
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: GlassMetrics.space8,
                        vertical: GlassMetrics.space4,
                      ),
                      textStyle: text.copyWith(fontWeight: FontWeight.w600),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(
                          GlassMetrics.smallRadius,
                        ),
                      ),
                    ),
                    child: Text(actionLabel!),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
