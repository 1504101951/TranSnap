import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../glass/native_glass.dart';
import 'result_window.dart';

class ResultExport extends StatelessWidget {
  const ResultExport({super.key, required this.actions});
  final Map<String, VoidCallback?> actions;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    style: NativeGlassMenuPanel.anchorStyle,
    menuChildren: [
      NativeGlassMenuPanel(
        children: [
          for (final entry in actions.entries)
            NativeGlassMenuItem(label: entry.key, onPressed: entry.value),
        ],
      ),
    ],
    builder: (context, controller, _) => ResultTextButton(
      label: '导出',
      trailing: LucideIcons.chevronDown,
      primary: true,
      onPressed: actions.values.any((action) => action != null)
          ? () => controller.isOpen ? controller.close() : controller.open()
          : null,
    ),
  );
}
