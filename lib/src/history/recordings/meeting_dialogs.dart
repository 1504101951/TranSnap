import 'package:material_ui/material_ui.dart';

import '../../common/widgets/glass/native_glass.dart';

Future<bool> confirmMeetingRemoval(BuildContext context, String title) =>
    NativeGlassDialog.confirm(
      context: context,
      title: '删除录音',
      message: '将删除「$title」的音频、转写和总结，无法撤销。',
      confirmLabel: '删除',
      destructive: true,
    );
