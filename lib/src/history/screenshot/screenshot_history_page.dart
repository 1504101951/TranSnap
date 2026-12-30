import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../common/widgets/icon/line_icon.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/screenshot/screenshot_actions.dart';
import '../../common/constants/protocol/method_names.dart';
import '../../common/utils/date_text.dart';
import '../../common/widgets/motion/app_motion.dart';
import '../../common/widgets/glass/glass_icon_button.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../../common/widgets/glass/glass_empty_state.dart';
import '../history_list_card.dart';
import 'screenshot_compose_dialogs.dart';
import 'screenshot_history.dart';

const _operationFailed = '操作失败，请重试。';

class ScreenshotHistoryPage extends StatefulWidget {
  const ScreenshotHistoryPage({
    super.key,
    required this.channel,
    required this.version,
    required this.onOpenSettings,
    this.screenshotShortcutTokens = const ['⌥', '⌃', 'S'],
  });
  final MethodChannel channel;
  final int version;
  final List<String> screenshotShortcutTokens;
  final VoidCallback onOpenSettings;

  static const thumbnailWidth = 240.0;
  static const thumbnailMaxHeight = 180.0;

  @override
  State<ScreenshotHistoryPage> createState() => _ScreenshotHistoryPageState();
}

class _ScreenshotHistoryPageState extends State<ScreenshotHistoryPage> {
  bool _recording = false;
  List<ScreenshotRecord>? _records;
  String? _loadError;
  String? _errorMessage;
  bool _loading = true;
  int _generation = 0;
  String? _busyAction;

  Set<int> _selected = {};

  final Map<int, int> _copyTriggers = {};

  List<ScreenshotRecord> get _chosen =>
      [
        for (final record in _records ?? const <ScreenshotRecord>[])
          if (_selected.contains(record.id)) record,
      ]..sort(
        (a, b) => a.capturedAt != b.capturedAt
            ? a.capturedAt.compareTo(b.capturedAt)
            : a.id.compareTo(b.id),
      );

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ScreenshotHistoryPage old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) _load();
  }

  Future<void> _load() async {
    final current = ++_generation;
    setState(() {
      _loading = true;
      if (_records == null) _loadError = null;
    });
    try {
      final rows = await widget.channel.invokeListMethod<Map<Object?, Object?>>(
        DartEngineMethodNames.screenshotHistoryList,
      );
      if (!mounted || current != _generation) return;
      final recording = await widget.channel.invokeMethod<bool>(
        MethodNames.screenshotHistoryRecording,
      );
      if (!mounted || current != _generation) return;
      final records = (rows ?? const []).map(ScreenshotRecord.fromMap).toList();
      setState(() {
        _records = records;
        _recording = recording!;
        _loading = false;
        _loadError = null;
        _selected = {
          for (final record in records)
            if (record.exists && _selected.contains(record.id)) record.id,
        };
      });
    } on PlatformException catch (error) {
      if (!mounted || current != _generation) return;
      final reason = error.message ?? '无法读取截图历史';
      setState(() {
        _loading = false;
        if (_records == null) {
          _loadError = reason;
        } else {
          _errorMessage = reason;
        }
      });
    }
  }

  Future<bool> _run(
    String method, [
    Map<String, Object>? arguments,
    bool reload = false,
    String? busyKey,
  ]) async {
    if (_busyAction != null) return false;
    setState(() {
      _errorMessage = null;
      if (busyKey != null) _busyAction = busyKey;
    });
    try {
      await widget.channel.invokeMethod<Object?>(method, arguments);
      if (!mounted) return false;
      if (reload) await _load();
      return true;
    } on PlatformException catch (error) {
      if (!mounted) return false;
      setState(() {
        _errorMessage = error.message ?? _operationFailed;
      });
      return false;
    } finally {
      if (mounted && busyKey != null) setState(() => _busyAction = null);
    }
  }

  Future<void> _clearAll() async {
    if (_busyAction != null) return;
    final confirmed = await NativeGlassDialog.confirm(
      context: context,
      title: '清空截图历史',
      message: '确定要清空全部截图历史吗？此操作将移除所有历史记录和截图文件，且不可撤销。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run(
      DartEngineMethodNames.clearScreenshotHistory,
      null,
      true,
      'clear',
    );
  }

  Future<void> _deleteRecord(ScreenshotRecord record) async {
    if (_busyAction != null) return;
    final timestamp = dateTimeText(
      DateTime.fromMillisecondsSinceEpoch(record.capturedAt),
    );
    final confirmed = await NativeGlassDialog.confirm(
      context: context,
      title: '删除截图',
      message:
          '确定要删除 $timestamp（${record.width}×${record.height}）的截图吗？此操作不可撤销。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run(
      DartEngineMethodNames.deleteScreenshotHistory,
      {'id': record.id},
      true,
      'delete-${record.id}',
    );
  }

  Future<void> _copyImage(ScreenshotRecord record) async {
    final copied = await _run(MethodNames.copyImageFile, {'path': record.path});
    if (!copied || !mounted) return;
    setState(() {
      _copyTriggers[record.id] = (_copyTriggers[record.id] ?? 0) + 1;
    });
  }

  Future<void> _compose(
    String action,
    Future<List<Uint8List>> Function() produce,
  ) async {
    if (_busyAction != null) return;
    setState(() {
      _busyAction = action;
      _errorMessage = null;
    });
    try {
      final images = await produce();
      await widget.channel.invokeMethod<void>(
        DartEngineMethodNames.addScreenshotHistory,
        {'images': images},
      );
      if (!mounted) return;
      setState(() => _selected = {});
      await _load();
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.message ?? _operationFailed;
      });
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  Future<void> _stitch() async {
    final chosen = _chosen;
    if (_busyAction != null || chosen.length < 2) return;
    final vertical = await NativeGlassDialog.show<bool>(
      context: context,
      builder: (_) => StitchDialog(count: chosen.length),
    );
    if (vertical == null || !mounted) return;
    await _compose('stitch', () async {
      final result = await widget.channel.invokeMethod<Uint8List>(
        MethodNames.stitchScreenshots,
        {
          'paths': [for (final record in chosen) record.path],
          'vertical': vertical,
        },
      );
      if (result == null) {
        throw PlatformException(
          code: 'INVALID_RESULT',
          message: _operationFailed,
        );
      }
      return [result];
    });
  }

  Future<void> _split() async {
    final chosen = _chosen;
    if (_busyAction != null || chosen.length != 1) return;
    final record = chosen.single;
    if (record.height < 2) return;
    final parts = await NativeGlassDialog.show<int>(
      context: context,
      builder: (_) => SplitDialog(height: record.height),
    );
    if (parts == null || !mounted) return;
    await _compose('split', () async {
      final result = await widget.channel.invokeListMethod<Uint8List>(
        MethodNames.splitScreenshot,
        {'path': record.path, 'parts': parts},
      );
      if (result == null) {
        throw PlatformException(
          code: 'INVALID_RESULT',
          message: _operationFailed,
        );
      }
      return result;
    });
  }

  Future<void> _compare() async {
    final chosen = _chosen;
    if (_busyAction != null || chosen.length != 2) return;
    setState(() {
      _busyAction = 'compare';
      _errorMessage = null;
    });
    Map<String, Object?>? result;
    try {
      result = await widget.channel.invokeMapMethod<String, Object?>(
        MethodNames.compareScreenshots,
        {'first': chosen[0].path, 'second': chosen[1].path},
      );
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _errorMessage = error.message ?? _operationFailed;
        });
      }
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
    if (!mounted || result == null) return;
    await NativeGlassDialog.show<void>(
      context: context,
      builder: (_) => ScreenshotCompareDialog(
        first: chosen[0],
        second: chosen[1],
        mask: result!['mask'] as Uint8List,
        different: result['different'] as int,
        total: result['total'] as int,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final records = _records;
    final chosen = _chosen;
    final canSplit = chosen.length == 1 && chosen.single.height >= 2;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            GlassMetrics.pagePadding,
            GlassMetrics.space12,
            GlassMetrics.pagePadding,
            GlassMetrics.space8,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: GlassMetrics.actionGap,
              runSpacing: GlassMetrics.space8,
              children: [
                GlassIconButton(
                  tooltip: '刷新截图历史',
                  busy: _loading && records != null,
                  onPressed: _loading ? null : _load,
                  icon: const LineIcon(LucideIcons.refreshCw),
                ),
                GlassButton.text(
                  busy: _busyAction == 'clear',
                  onPressed:
                      _busyAction != null || records == null || records.isEmpty
                      ? null
                      : _clearAll,
                  child: const Text('清空截图历史'),
                ),
              ],
            ),
          ),
        ),
        if (records != null && records.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassMetrics.pagePadding,
              0,
              GlassMetrics.pagePadding,
              GlassMetrics.space8,
            ),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: GlassMetrics.actionGap,
                runSpacing: GlassMetrics.space8,
                children: [
                  Text(
                    '已选 ${_selected.length} 张',
                    style: theme.textTheme.bodySmall,
                  ),
                  Wrap(
                    spacing: GlassMetrics.actionGap,
                    runSpacing: GlassMetrics.space8,
                    children: [
                      for (final (id, label, enabled, action) in [
                        ('stitch', '拼接', _selected.length >= 2, _stitch),
                        ('split', '拆分', canSplit, _split),
                        ('compare', '比较', _selected.length == 2, _compare),
                      ])
                        GlassButton.text(
                          busy: _busyAction == id,
                          onPressed: _busyAction == null && enabled
                              ? action
                              : null,
                          child: Text(label),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const Divider(height: 1, thickness: GlassMetrics.groupDividerThickness),
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassMetrics.pagePadding,
              GlassMetrics.space12,
              GlassMetrics.pagePadding,
              0,
            ),
            child: NativeGlassBanner(message: _errorMessage!),
          ),
        Expanded(
          child: records == null && _loadError != null
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Padding(
                      padding: const EdgeInsets.all(GlassMetrics.pagePadding),
                      child: NativeGlassBanner(
                        message: _loadError!,
                        actionLabel: '重试加载',
                        onAction: _load,
                      ),
                    ),
                  ),
                )
              : records == null
              ? const Center(child: CircularProgressIndicator())
              : records.isEmpty
              ? GlassEmptyState(
                  icon: LucideIcons.scan,
                  title: '还没有截图记录',
                  prefix: _recording ? '按' : '开启“记录截图历史”后，导出的截图会显示在这里',
                  shortcutTokens: _recording
                      ? widget.screenshotShortcutTokens
                      : const [],
                  suffix: _recording ? '截图后，导出的图片会显示在这里' : '',
                  action: _recording
                      ? null
                      : GlassButton.text(
                          onPressed: widget.onOpenSettings,
                          child: const Text('打开设置'),
                        ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(GlassMetrics.pagePadding),
                  itemCount: records.length,
                  itemBuilder: (context, index) => _card(theme, records[index]),
                ),
        ),
      ],
    );
  }

  Widget _card(ThemeData theme, ScreenshotRecord record) {
    final timestamp = dateTimeText(
      DateTime.fromMillisecondsSinceEpoch(record.capturedAt),
    );
    final height = record.width == 0
        ? ScreenshotHistoryPage.thumbnailMaxHeight
        : (ScreenshotHistoryPage.thumbnailWidth * record.height / record.width)
              .clamp(1.0, ScreenshotHistoryPage.thumbnailMaxHeight);
    final path = {'path': record.path};
    final deleting = _busyAction == 'delete-${record.id}';

    Widget action(
      String tooltip,
      Widget icon,
      VoidCallback? onPressed, {
      bool busy = false,
      String? semanticsLabel,
    }) => Semantics(
      label: semanticsLabel,
      button: semanticsLabel != null,
      child: GlassIconButton(
        tooltip: tooltip,
        busy: busy,
        onPressed: onPressed,
        icon: icon,
      ),
    );

    return Padding(
      key: ValueKey('screenshot-history-${record.id}'),
      padding: const EdgeInsets.only(bottom: GlassMetrics.groupGap),
      child: HistoryGroupCard(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              vertical: GlassMetrics.panelPadding,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: _selected.contains(record.id),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  semanticLabel: '选择 $timestamp 截图',
                  onChanged: record.exists && _busyAction == null
                      ? (checked) => setState(
                          () => checked == true
                              ? _selected.add(record.id)
                              : _selected.remove(record.id),
                        )
                      : null,
                ),
                const SizedBox(width: GlassMetrics.actionGap),
                SizedBox(
                  width: ScreenshotHistoryPage.thumbnailWidth,
                  height: height,
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(
                      GlassMetrics.readingFaceRadius,
                    ),
                    child: record.exists
                        ? Image.file(
                            File(record.path),
                            fit: BoxFit.contain,
                            cacheWidth:
                                (ScreenshotHistoryPage.thumbnailWidth * 2)
                                    .round(),
                            errorBuilder: (context, error, stackTrace) =>
                                ColoredBox(
                                  color:
                                      theme.colorScheme.surfaceContainerHighest,
                                  child: Center(
                                    child: Text(
                                      '截图文件不可用',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ),
                                ),
                          )
                        : Center(
                            child: Text(
                              '图片文件已缺失',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: GlassMetrics.space12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(timestamp, style: theme.textTheme.bodySmall),
                      const SizedBox(height: GlassMetrics.space4),
                      Text(
                        '${record.width} × ${record.height}',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: GlassMetrics.space8),
                      Wrap(
                        spacing: GlassMetrics.actionGap,
                        runSpacing: GlassMetrics.actionGap,
                        children: [
                          if (record.exists) ...[
                            action(
                              '打开',
                              const LineIcon(LucideIcons.externalLink),
                              _busyAction == null
                                  ? () => _run(MethodNames.openFile, path)
                                  : null,
                            ),
                            action(
                              '复制图片',
                              CopyConfirmIcon(
                                trigger: _copyTriggers[record.id] ?? 0,
                                size: GlassMetrics.iconButtonIcon,
                              ),
                              _busyAction == null
                                  ? () => _copyImage(record)
                                  : null,
                            ),
                            action(
                              ScreenshotActions.revealLabel,
                              const LineIcon(LucideIcons.folderOpen),
                              _busyAction == null
                                  ? () => _run(MethodNames.revealFile, path)
                                  : null,
                            ),
                          ],
                          action(
                            '删除截图',
                            const LineIcon(LucideIcons.trash2),
                            _busyAction == null
                                ? () => _deleteRecord(record)
                                : null,
                            busy: deleting,
                            semanticsLabel: '删除 $timestamp 截图',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
