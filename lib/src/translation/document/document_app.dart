import 'dart:async';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/constants/protocol/channel_names.dart';
import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/style/app_colors.dart';
import '../../common/constants/translation/document.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../../common/widgets/icon/line_icon.dart';
import '../../common/widgets/window/result_export.dart';
import '../../common/widgets/window/result_window.dart';
import 'document_session.dart';

class DocumentApp extends StatelessWidget {
  const DocumentApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const NativeGlassApp(title: '翻译文档', home: _DocumentWindow());
}

class _DocumentWindow extends StatefulWidget {
  const _DocumentWindow();

  @override
  State<_DocumentWindow> createState() => _DocumentWindowState();
}

class _DocumentWindowState extends State<_DocumentWindow> {
  static const channel = MethodChannel(ChannelNames.settings);
  final _range = TextEditingController();
  String? _error;
  String _name = '';
  int _total = 0;
  String _caption = '';
  bool _billable = false;
  String? _id;
  String? _title;
  late final _session = DocumentSession(
    read: (page) async => (await channel.invokeMethod<String>(
      MethodNames.readDocumentPage,
      {'id': _id, 'number': page},
    ))!,
    translate: (texts) async => (await channel.invokeListMethod<String>(
      DartEngineMethodNames.translateDocumentPage,
      {'id': _id, 'texts': texts},
    ))!,
    pause: (paused) => unawaited(
      channel.invokeMethod<void>(DartEngineMethodNames.pauseDocument, {
        'id': _id,
        'paused': paused,
      }),
    ),
  )..addListener(_update);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final info = (await channel.invokeMapMethod<String, Object>(
        MethodNames.documentInfo,
      ))!;
      if (!mounted) return;
      _id = info['id'] as String;
      final settings = (await channel.invokeMapMethod<String, Object>(
        DartEngineMethodNames.prepareDocument,
        {'id': _id},
      ))!;
      if (!mounted) return;
      setState(() {
        _name = info['name'] as String;
        _total = info['count'] as int;
        _billable = settings['billable'] as bool;
        _caption = '$_total 页 · ${settings['service']} → ${settings['target']}';
        if (_total > documentPageLimit) _error = pageLimitMessage;
      });
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    }
  }

  void _update() {
    final current = _session.current;
    if (current != null) {
      final title =
          '$_name · 第 ${_session.pages.indexOf(current) + 1} / ${_session.pages.length} 页';
      if (_title != title) {
        _title = title;
        unawaited(
          channel.invokeMethod<void>(MethodNames.setWindowTitle, {
            'title': title,
          }),
        );
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    _range.dispose();
    _session.dispose();
    super.dispose();
  }

  void _start() {
    try {
      _error = null;
      unawaited(_session.start(_range.text, _total));
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<void> _export(DocumentExport format) async {
    if (_session.incomplete &&
        !await NativeGlassDialog.confirm(
          context: context,
          title: '还有未完成的页',
          message: '只导出已完成的页。',
          confirmLabel: '导出',
        )) {
      return;
    }
    if (!mounted) return;
    final stem = _name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    try {
      await channel.invokeMethod<String>(MethodNames.saveTextFile, {
        'suggestedName': '$stem-译文.${format.extension}',
        'text': _session.export(format),
      });
      if (mounted) setState(() => _error = null);
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (_session.pages.isEmpty) {
      return Scaffold(
        body: NativeGlassDialog(
          maxWidth: 420,
          title: const Text('翻译文档'),
          titleGap: 14,
          actionGap: 22,
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    LineIcon(
                      LucideIcons.fileText,
                      size: 32,
                      color: colors.onSurfaceVariant,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _name,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          GlassText.caption(
                            _caption,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const GlassText.fieldLabel('页范围'),
                NativeGlassInputBox(
                  hasError: _error != null,
                  child: TextField(
                    controller: _range,
                    autofocus: true,
                    maxLines: 1,
                    onSubmitted: _total == 0 ? null : (_) => _start(),
                  ),
                ),
                GlassText.caption(
                  '留空表示全部页。${_billable ? '使用 API 服务会产生调用费用。' : ''}',
                ),
                if (_error != null) NativeGlassBanner(message: _error!),
              ],
            ),
          ),
          actions: [
            GlassButton.text(
              onPressed: () =>
                  channel.invokeMethod<void>(MethodNames.closeDocument),
              child: const Text('取消'),
            ),
            GlassButton.primary(
              onPressed: _total == 0 ? null : _start,
              child: const Text('开始翻译'),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: ResultWindowCanvas(
              child: SelectionArea(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                  itemCount: _session.pages.length,
                  separatorBuilder: (_, index) => const SizedBox(height: 14),
                  itemBuilder: (context, index) => _page(_session.pages[index]),
                ),
              ),
            ),
          ),
          if (_error != null) NativeGlassBanner(message: _error!),
          ResultWindowBar(
            leading: [
              ResultTextButton(
                icon: _session.paused ? LucideIcons.play : LucideIcons.pause,
                label: _session.paused ? '继续' : '暂停',
                onPressed: _session.hasPending ? _session.togglePause : null,
              ),
              ResultTextButton(
                label: '重试失败的页',
                onPressed: _session.hasFailures ? _session.retry : null,
              ),
            ],
            trailing: [
              ResultTextButton(
                label: '复制全部',
                onPressed: !_session.hasResults
                    ? null
                    : () => Clipboard.setData(
                        ClipboardData(
                          text: _session.export(DocumentExport.bilingual),
                        ),
                      ),
              ),
              ResultExport(
                actions: {
                  for (final format in DocumentExport.values)
                    format.label: _session.hasResults
                        ? () => _export(format)
                        : null,
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _page(DocumentPage page) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final body = GlassFonts.resolve(context).body;
    Widget cell(String? text, {required bool translated}) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: translated
            ? BoxDecoration(
                color: AppColors.face(dark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.hairline(dark), width: 0.5),
              )
            : null,
        child: text == null
            ? Column(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final width in [0.85, 0.6])
                    FractionallySizedBox(
                      widthFactor: width,
                      child: Container(
                        height: 11,
                        decoration: BoxDecoration(
                          color: colors.onSurface.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                ],
              )
            : Text(
                text,
                style: body.copyWith(
                  color: translated
                      ? colors.onSurface
                      : colors.onSurfaceVariant,
                  fontSize: translated ? 16 : 15,
                  height: translated ? 26 / 16 : 23 / 15,
                ),
              ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(
          '第 ${page.number} 页',
          style: TextStyle(
            color: AppColors.onSurfaceTertiary(dark),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (page.error != null)
          NativeGlassBanner(
            message: page.error!,
            actionLabel: '重试',
            onAction: () => _session.retry(page),
          )
        else if (page.pairs == null)
          Row(
            spacing: 8,
            children: [
              cell(null, translated: false),
              cell(null, translated: true),
            ],
          )
        else
          for (final pair in page.pairs!)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                cell(pair.source, translated: false),
                cell(pair.translation, translated: true),
              ],
            ),
      ],
    );
  }
}
