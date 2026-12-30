part of '../history_app.dart';

class _MeetingPage extends StatefulWidget {
  const _MeetingPage({
    required this.channel,
    required this.version,
    required this.shortcut,
  });
  final MethodChannel channel;
  final int version;
  final List<String> shortcut;

  @override
  State<_MeetingPage> createState() => _MeetingPageState();
}

class _MeetingPageState extends State<_MeetingPage> {
  final _search = TextEditingController();
  List<MeetingInfo>? _items;
  String? _error;
  Timer? _debounce;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_MeetingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.version != oldWidget.version) _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final current = ++_generation;
    try {
      final rows = await widget.channel.invokeListMethod<Map>(
        DartEngineMethodNames.meetingList,
        {'query': _search.text},
      );
      if (!mounted || current != _generation) return;
      setState(() {
        _items = rows!.map(MeetingInfo.fromMap).toList();
        _error = null;
      });
    } on PlatformException catch (error) {
      if (mounted && current == _generation) {
        setState(() => _error = error.message ?? '无法读取录音。');
      }
    }
  }

  void _changed() {
    _debounce?.cancel();
    _generation++;
    setState(() {});
    _debounce = Timer(HistorySession.searchDelay, _load);
  }

  Future<void> _request(String method, Map<String, Object> args) async {
    try {
      await widget.channel.invokeMethod<void>(method, args);
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? '录音操作失败。');
    }
  }

  Future<void> _remove([MeetingInfo? item]) async {
    final all = item == null;
    final confirmed = await NativeGlassDialog.confirm(
      context: context,
      title: all ? '清空全部录音' : '删除录音',
      message: all
          ? '所有录音的音频、转写和总结都将被删除，无法撤销。'
          : '将删除「${item.title}」的音频、转写和总结，无法撤销。',
      confirmLabel: all ? '清空全部' : '删除',
      destructive: true,
    );
    if (confirmed && mounted) {
      await _request(DartEngineMethodNames.removeMeetings, {'id': ?item?.id});
    }
  }

  Future<void> _rename(MeetingInfo item) async {
    var name = item.title;
    final result = await NativeGlassDialog.show<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => NativeGlassDialog(
          title: const Text('重命名录音'),
          content: NativeGlassField(
            label: '标题',
            child: TextFormField(
              initialValue: item.title,
              autofocus: true,
              maxLines: 1,
              onChanged: (value) => update(() => name = value.trim()),
              onFieldSubmitted: (_) {
                if (name.isNotEmpty) Navigator.pop(context, name);
              },
            ),
          ),
          actions: [
            GlassButton.text(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            GlassButton.primary(
              onPressed: name.isEmpty
                  ? null
                  : () => Navigator.pop(context, name),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) {
      await _request(DartEngineMethodNames.meetingEdit, {
        'id': item.id,
        'name': result,
      });
    }
  }

  Widget? _status(MeetingInfo item) {
    final tone = switch (item.status) {
      MeetingStatus.transcribed => null,
      MeetingStatus.summarized => NativeGlassStatusTone.done,
      MeetingStatus.transcribing ||
      MeetingStatus.summarizing => NativeGlassStatusTone.checking,
      MeetingStatus.failed ||
      MeetingStatus.summaryFailed => NativeGlassStatusTone.failed,
      MeetingStatus.audio => NativeGlassStatusTone.audio,
    };
    if (tone == null) return null;
    return NativeGlassStatus(
      tone: tone,
      label: item.status == MeetingStatus.transcribing
          ? '转写中 ${item.progress}%'
          : item.status.label,
    );
  }

  Widget _row(MeetingInfo item) => HistoryHoverRow(
    key: ValueKey(item.id),
    padding: EdgeInsets.zero,
    builder: (context, visible) => NativeGlassTapRow(
      onTap: () => _request(DartEngineMethodNames.openMeeting, {'id': item.id}),
      builder: (context, detail) => Padding(
        padding: const EdgeInsets.symmetric(
          vertical: HistoryHoverRow.verticalPadding,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: GlassMetrics.itemFont,
                      height: 20 / GlassMetrics.itemFont,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${meetingTime(item.duration)} · ${item.people}',
                    style: TextStyle(
                      fontSize: GlassMetrics.captionFont,
                      height: 17 / GlassMetrics.captionFont,
                      color: detail,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: GlassMetrics.space8),
            HistoryHoverActions(
              visible: visible,
              alignment: Alignment.bottomRight,
              metadata: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    timeText(DateTime.fromMillisecondsSinceEpoch(item.started)),
                    style: TextStyle(
                      fontSize: GlassMetrics.microFont,
                      height: 16 / GlassMetrics.microFont,
                      color: detail,
                    ),
                  ),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: GlassMetrics.captionLine,
                    child: _status(item),
                  ),
                  const SizedBox(height: GlassMetrics.space4),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HistoryHoverIconButton(
                    tooltip: '重命名',
                    icon: const LineIcon(LucideIcons.pencil),
                    onPressed: () => _rename(item),
                  ),
                  HistoryHoverIconButton(
                    tooltip: '删除',
                    icon: const LineIcon(LucideIcons.trash2),
                    onPressed: () => _remove(item),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _body() {
    final rows = _items;
    if (rows == null) {
      return _error == null
          ? const Center(child: CircularProgressIndicator())
          : const SizedBox.shrink();
    }
    if (rows.isEmpty) {
      if (_search.text.trim().isNotEmpty) {
        return const GlassEmptyState(
          icon: LucideIcons.search,
          title: '没有匹配的录音',
        );
      }
      return GlassEmptyState(
        icon: LucideIcons.mic,
        title: '还没有录音',
        prefix: widget.shortcut.isEmpty ? '在菜单栏点「开始录音」' : '在菜单栏点「开始录音」，或按',
        shortcutTokens: widget.shortcut,
      );
    }
    final groups = <String, List<MeetingInfo>>{};
    final now = DateTime.now();
    for (final item in rows) {
      final label = dateGroupLabel(
        DateTime.fromMillisecondsSinceEpoch(item.started),
        now: now,
      );
      (groups[label] ??= []).add(item);
    }
    final colors = Theme.of(context).colorScheme;
    return CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: GlassMetrics.space12)),
        for (final group in groups.entries)
          SliverMainAxisGroup(
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _DateGroupHeaderDelegate(
                  label: group.key,
                  background: colors.surface,
                  textColor: colors.onSurfaceVariant,
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  GlassMetrics.pagePadding,
                  0,
                  GlassMetrics.pagePadding,
                  GlassMetrics.groupGap,
                ),
                sliver: SliverToBoxAdapter(
                  child: HistoryGroupCard(
                    children: [for (final item in group.value) _row(item)],
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(
          GlassMetrics.pagePadding,
          GlassMetrics.space8,
          GlassMetrics.pagePadding,
          0,
        ),
        child: Row(
          children: [
            Expanded(
              child: _historySearch(
                'meeting',
                _search,
                '搜索标题或转写文字',
                _changed,
                () {
                  _search.clear();
                  _changed();
                },
              ),
            ),
            const SizedBox(width: GlassMetrics.space8),
            GlassButton.text(
              onPressed: _items?.isNotEmpty == true || _search.text.isNotEmpty
                  ? () => _remove()
                  : null,
              child: const Text('清空全部'),
            ),
          ],
        ),
      ),
      if (_error != null)
        NativeGlassBanner(message: _error!, actionLabel: '重试', onAction: _load),
      Expanded(child: _body()),
    ],
  );
}
