import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/constants/protocol/channel_names.dart';
import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/translation/document.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../../common/widgets/icon/line_icon.dart';
import '../../common/widgets/window/result_export.dart';
import '../../common/widgets/window/result_window.dart';
import 'document_images.dart';
import 'document_session.dart';
import 'document_view.dart';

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
  double _zoom = 1;
  bool _exporting = false;
  late final _images = DocumentImages(
    (number, edge, texts) async => (await channel.invokeMethod<Uint8List>(
      MethodNames.renderDocumentPage,
      {'id': _id, 'number': number, 'longestEdge': edge, 'texts': ?texts},
    ))!,
  );
  late final _session = DocumentSession(
    read: (page) async => DocumentLayout.fromMap(
      (await channel.invokeMapMethod<String, Object>(
        MethodNames.readDocumentPage,
        {'id': _id, 'number': page},
      ))!,
    ),
    translate: (texts) async {
      final result = (await channel.invokeMapMethod<String, Object>(
        DartEngineMethodNames.translateDocumentPage,
        {'id': _id, 'texts': texts},
      ))!;
      return (
        texts: List<String>.from(result['texts'] as List),
        alreadyTarget: result['alreadyTarget'] as bool,
      );
    },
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
    final title =
        '$_name · 已完成 ${_session.completed} / ${_session.pages.length} 页';
    if (_title != title) {
      _title = title;
      unawaited(
        channel.invokeMethod<void>(MethodNames.setWindowTitle, {
          'title': title,
        }),
      );
    }
    setState(() {});
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed) return KeyEventResult.ignored;
    if (keyboard.isMetaPressed || keyboard.isControlPressed) {
      final zoom = switch (key) {
        LogicalKeyboardKey.equal ||
        LogicalKeyboardKey.add ||
        LogicalKeyboardKey.numpadAdd => _zoom * documentZoomStep,
        LogicalKeyboardKey.minus ||
        LogicalKeyboardKey.numpadSubtract => _zoom / documentZoomStep,
        LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0 => 1.0,
        _ => null,
      };
      if (zoom == null) return KeyEventResult.ignored;
      setState(() => _zoom = zoom.clamp(1.0, documentZoomLimit));
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageUp) {
      _session.select(_session.index - 1);
    } else if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.pageDown) {
      _session.select(_session.index + 1);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _range.dispose();
    _session.dispose();
    _images.dispose();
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
    final suggestedName = '$stem-译文.${format.extension}';
    setState(() => _exporting = true);
    try {
      if (format == DocumentExport.pdf) {
        await channel.invokeMethod<String>(MethodNames.exportDocument, {
          'id': _id,
          'suggestedName': suggestedName,
          'pages': _session.translatedPages,
        });
      } else {
        await channel.invokeMethod<String>(MethodNames.saveTextFile, {
          'suggestedName': suggestedName,
          'text': _session.export(format),
        });
      }
      if (mounted) setState(() => _error = null);
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    } finally {
      if (mounted) setState(() => _exporting = false);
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
                              fontSize: GlassMetrics.bodyFont,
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
    final index = _session.index;
    final pages = _session.pages;
    return Scaffold(
      body: Focus(
        autofocus: true,
        onKeyEvent: _key,
        child: Column(
          children: [
            Expanded(
              child: ResultWindowCanvas(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: LayoutBuilder(
                    builder: (context, size) => DocumentView(
                      pages: pages,
                      index: index,
                      images: _images,
                      zoom: _zoom,
                      edge:
                          (math.max((size.maxWidth - 16) / 2, size.maxHeight) *
                                  MediaQuery.devicePixelRatioOf(context))
                              .ceil(),
                      retry: () => _session.retry(_session.current),
                    ),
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
              center: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ResultIconButton(
                    icon: LucideIcons.chevronLeft,
                    tooltip: '上一页',
                    compact: true,
                    onPressed: index == 0
                        ? null
                        : () => _session.select(index - 1),
                  ),
                  Text(
                    '第 ${index + 1} / ${pages.length} 页',
                    style: const TextStyle(
                      fontSize: GlassMetrics.bodyFont,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  ResultIconButton(
                    icon: LucideIcons.chevronRight,
                    tooltip: '下一页',
                    compact: true,
                    onPressed: index == pages.length - 1
                        ? null
                        : () => _session.select(index + 1),
                  ),
                ],
              ),
              trailing: [
                ResultTextButton(
                  label: '复制全部',
                  onPressed: !_session.hasResults
                      ? null
                      : () => Clipboard.setData(
                          ClipboardData(
                            text: _session.export(DocumentExport.text),
                          ),
                        ),
                ),
                ResultExport(
                  actions: {
                    for (final format in DocumentExport.values)
                      format.label: _session.hasResults && !_exporting
                          ? () => _export(format)
                          : null,
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
