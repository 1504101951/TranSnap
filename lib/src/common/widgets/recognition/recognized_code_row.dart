import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../icon/line_icon.dart';
import '../../constants/style/glass_metrics.dart';
import '../../constants/screenshot/screenshot_enums.dart';
import '../motion/app_motion.dart';
import '../glass/glass_icon_button.dart';

bool isOpenableLink(String payload) {
  final uri = Uri.tryParse(payload);
  return uri != null &&
      ScreenshotDefaults.openableLinkSchemes.contains(
        uri.scheme.toLowerCase(),
      ) &&
      uri.host.isNotEmpty;
}

class RecognizedCodeRow extends StatelessWidget {
  const RecognizedCodeRow({
    super.key,
    required this.code,
    this.copyTrigger = 0,
    required this.onCopy,
    this.onOpen,
  });

  final RecognizedCode code;
  final int copyTrigger;
  final VoidCallback onCopy;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final kind = code.symbology == 'qr'
        ? '二维码'
        : '条码 · ${code.symbology.toUpperCase()}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kind,
                  style: TextStyle(
                    fontSize: GlassMetrics.captionFont,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                Text(
                  code.payload,
                  style: const TextStyle(fontSize: GlassMetrics.bodyFont),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GlassIconButton(
            tooltip: '复制内容',
            onPressed: onCopy,
            icon: CopyConfirmIcon(
              trigger: copyTrigger,
              size: GlassMetrics.iconButtonIcon,
            ),
          ),
          if (onOpen != null) ...[
            const SizedBox(width: 8),
            GlassIconButton(
              tooltip: '打开链接',
              onPressed: onOpen,
              icon: const LineIcon(LucideIcons.externalLink),
            ),
          ],
        ],
      ),
    );
  }
}
