import 'dart:async';

import '../common/constants/history.dart';
import '../common/constants/speech.dart';
import '../common/constants/protocol/method_names.dart';
import 'recordings/meeting.dart';
import 'recordings/meeting_dialogs.dart';
import '../common/widgets/icon/line_icon.dart';
import '../common/constants/protocol/channel_names.dart';
import '../common/constants/style/app_colors.dart';
import '../common/constants/settings_page.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/widgets/glass/glass_icon_button.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/utils/date_text.dart';
import '../common/widgets/motion/app_motion.dart';
import '../common/widgets/feedback/app_tooltip.dart';
import '../common/widgets/window/window_drag_area.dart';
import '../common/widgets/glass/native_glass.dart';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../common/widgets/glass/glass_empty_state.dart';
import 'history_list_card.dart';
import 'history_rules.dart';
import 'history_session.dart';
import 'screenshot/screenshot_history_page.dart';
import 'translation/translation_history.dart';
import 'vocabulary/vocabulary_page.dart';

part 'recordings/meeting_page.dart';

class HistoryApp extends StatefulWidget {
  const HistoryApp({
    super.key,
    required this.capabilities,
    this.channel = const MethodChannel(ChannelNames.settings),
  });

  final Set<PlatformCapability> capabilities;
  final MethodChannel channel;

  @override
  State<HistoryApp> createState() => _HistoryAppState();
}

class _HistoryAppState extends State<HistoryApp> {
  final _search = TextEditingController();
  final _pageKey = GlobalKey();
  final _filterMenu = MenuController();
  final _moreMenu = MenuController();
  late final AppLifecycleListener _lifecycle;
  late final HistorySession _session;

  @override
  void initState() {
    super.initState();
    _session = HistorySession(
      channel: widget.channel,
      search: _search,
      confirm: _confirm,
    )..addListener(_rebuild);
    _lifecycle = AppLifecycleListener(onResume: _session.loadShortcuts);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    bool destructive = false,
  }) => NativeGlassDialog.confirm(
    context: _pageKey.currentContext!,
    title: title,
    message: message,
    confirmLabel: '确认',
    destructive: destructive,
  );

  Future<void> _pickDate(BuildContext context, {required bool start}) async {
    final range = HistoryRules.pickerRange(
      start: start,
      from: _session.from,
      to: _session.to,
      today: DateTime.now(),
    );
    final date = await showDatePicker(
      context: context,
      initialDate: range.initial,
      firstDate: range.first,
      lastDate: range.last,
    );
    if (date == null || !mounted) return;
    await _session.setDate(start: start, date: date);
  }

  Widget _buildHeader(BuildContext context) {
    final capabilities = widget.capabilities;
    final options = {
      HistorySection.history: '翻译',
      if (capabilities.contains(PlatformCapability.dictionary))
        HistorySection.vocabulary: '生词本',
      if (capabilities.contains(PlatformCapability.screenshot))
        HistorySection.screenshots: '截图',
      if (capabilities.contains(PlatformCapability.speech))
        HistorySection.meetings: '录音',
    };
    final segments = options.length > 1
        ? NativeGlassSegments<HistorySection>(
            value: _session.section,
            options: options,
            onChanged: _session.selectSection,
          )
        : null;
    return SizedBox(
      height: GlassMetrics.compactTitlebarHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: WindowDragArea(
              channel: widget.channel,
              child: const SizedBox.expand(),
            ),
          ),
          if (segments != null) Center(child: segments),
        ],
      ),
    );
  }

  Widget _buildFilterMenu(BuildContext context) {
    final hasFilterChoices = _session.hasChoiceFilters;
    final sources = _session.sourceOptions;
    return MenuAnchor(
      controller: _filterMenu,
      style: NativeGlassMenuPanel.anchorStyle,
      menuChildren: [
        NativeGlassMenuPanel(
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: GlassText.eyebrow('来源'),
            ),
            NativeGlassMenuItem(
              label: '全部来源',
              checked: _session.source.isEmpty,
              onPressed: _session.selectAllSources,
            ),
            for (final source in sources)
              NativeGlassMenuItem(
                label: source,
                checked: _session.source == source,
                onPressed: () => _session.toggleSource(source),
              ),
            const NativeGlassMenuDivider(),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: GlassText.eyebrow('日期范围'),
            ),
            NativeGlassMenuItem(
              label: _session.from == null
                  ? '起始日期'
                  : '起始：${dateText(_session.from!)}',
              onPressed: () => _pickDate(context, start: true),
            ),
            NativeGlassMenuItem(
              label: _session.to == null
                  ? '结束日期'
                  : '结束：${dateText(_session.to!)}',
              onPressed: () => _pickDate(context, start: false),
            ),
            if (hasFilterChoices) ...[
              const NativeGlassMenuDivider(),
              NativeGlassMenuItem(
                label: '清除筛选',
                onPressed: _session.clearFilters,
              ),
            ],
          ],
        ),
      ],
      builder: (context, controller, _) => GlassButton.text(
        buttonKey: const ValueKey('history-filter-button'),
        style: TextButton.styleFrom(
          minimumSize: const Size(
            GlassMetrics.buttonMinWidth,
            GlassMetrics.hitSize,
          ),
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        child: const NativeGlassIconLabel(
          icon: LucideIcons.listFilter,
          label: Text('筛选'),
        ),
      ),
    );
  }

  Widget _buildMoreMenu(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final retentionTitle = _session.retentionConfirmed ? '保留期限' : '保留期限（未确认）';
    return MenuAnchor(
      controller: _moreMenu,
      style: NativeGlassMenuPanel.anchorStyle,
      menuChildren: [
        NativeGlassMenuPanel(
          children: [
            NativeGlassMenuItem(
              label: '刷新',
              onPressed: _session.loading ? null : _session.refresh,
            ),
            const NativeGlassMenuDivider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: GlassText.eyebrow(
                retentionTitle,
                color: _session.retentionConfirmed ? null : colors.primary,
              ),
            ),
            for (final option
                in TranslationHistoryStore.retentionOptions.entries)
              NativeGlassMenuItem(
                label:
                    !_session.retentionConfirmed &&
                        option.key == (_session.retentionDays ?? 30)
                    ? '${option.value}（未确认）'
                    : option.value,
                checked: (_session.retentionDays ?? 30) == option.key,
                onPressed: _session.retentionDays == null || _session.managing
                    ? null
                    : () => _session.changeRetention(option.key),
              ),
            const NativeGlassMenuDivider(),
            NativeGlassMenuItem(
              label: '清空全部',
              destructive: true,
              onPressed: _session.managing ? null : _session.deleteHistory,
            ),
          ],
        ),
      ],
      builder: (context, controller, _) => GlassIconButton(
        buttonKey: const ValueKey('history-more-button'),
        tooltip: '更多操作',
        busy: _session.loading && _session.items.isNotEmpty,
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const LineIcon(LucideIcons.ellipsis),
      ),
    );
  }

  Widget _buildFilterChip(
    BuildContext context, {
    required String label,
    required VoidCallback onRemove,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final borderColor = (dark ? Colors.white : Colors.black).withValues(
      alpha: 0.12,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.onSurface.withValues(alpha: dark ? 0.08 : 0.05),
        borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
        border: Border.all(
          color: borderColor,
          width: GlassMetrics.groupBorderWidth,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: GlassMetrics.captionFont,
                height: GlassMetrics.captionLine / GlassMetrics.captionFont,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(width: 2),
            AppTooltip(
              message: '移除$label筛选',
              child: InkWell(
                onTap: onRemove,
                borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
                child: SizedBox.square(
                  dimension: GlassMetrics.minTouchTarget,
                  child: LineIcon(
                    LucideIcons.x,
                    size: 14,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildManagement(BuildContext context) {
    final hasChipFilters = _session.hasChoiceFilters;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        GlassMetrics.pagePadding,
        GlassMetrics.space8,
        GlassMetrics.pagePadding,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _historySearch(
                  'history',
                  _search,
                  '搜索原文或译文',
                  _session.searchChanged,
                  _session.clearSearch,
                ),
              ),
              const SizedBox(width: GlassMetrics.space8),
              _buildFilterMenu(context),
              const SizedBox(width: GlassMetrics.space8),
              _buildMoreMenu(context),
            ],
          ),
          if (hasChipFilters) ...[
            const SizedBox(height: GlassMetrics.space8),
            Wrap(
              spacing: GlassMetrics.space8,
              runSpacing: GlassMetrics.space8,
              children: [
                if (_session.source.isNotEmpty)
                  _buildFilterChip(
                    context,
                    label: '来源：${_session.source}',
                    onRemove: _session.clearSource,
                  ),
                if (_session.from != null)
                  _buildFilterChip(
                    context,
                    label: '自 ${dateText(_session.from!)}',
                    onRemove: _session.clearFrom,
                  ),
                if (_session.to != null)
                  _buildFilterChip(
                    context,
                    label: '至 ${dateText(_session.to!)}',
                    onRemove: _session.clearTo,
                  ),
              ],
            ),
          ],
          if (_session.managementError != null) ...[
            const SizedBox(height: GlassMetrics.space8),
            NativeGlassBanner(
              message: _session.managementError!,
              actionLabel: '重新读取管理设置',
              onAction: _session.loadManagement,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRecordRow(BuildContext context, TranslationRecord item) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dt = DateTime.fromMillisecondsSinceEpoch(item.completedAt);
    final timestamp = dateTimeText(dt);
    final source = item.sourceLabel == null || item.sourceLabel!.isEmpty
        ? TranslationHistoryStore.unknownSource
        : item.sourceLabel!;

    return HistoryHoverRow(
      key: ValueKey('history-${item.id}'),
      builder: (context, showActions) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 2,
              children: [
                SelectableText(
                  item.translatedText,
                  style: GlassFonts.resolve(context)
                      .bodyFor(item.targetLanguage)
                      .copyWith(
                        fontSize: GlassMetrics.headingFont,
                        height: 22 / GlassMetrics.headingFont,
                        color: colors.onSurface,
                      ),
                ),
                SelectableText(
                  item.sourceText,
                  style: GlassFonts.resolve(context).body.copyWith(
                    fontSize: GlassMetrics.captionFont,
                    height: GlassMetrics.captionLine / GlassMetrics.captionFont,
                    color: AppColors.onSurfaceTertiary(dark),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: GlassMetrics.space12),
          HistoryHoverActions(
            visible: showActions,
            metadata: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth:
                    (MediaQuery.sizeOf(context).width -
                        2 *
                            (GlassMetrics.pagePadding +
                                GlassMetrics.panelPadding)) /
                    2,
              ),
              child: Text(
                '$source · ${timeText(dt)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: GlassMetrics.microFont,
                  height: 16 / GlassMetrics.microFont,
                  color: AppColors.onSurfaceTertiary(dark),
                ),
              ),
            ),
            child: GlassIconActions(
              children: [
                HistoryHoverIconButton(
                  tooltip: '复制译文',
                  semanticsLabel: '复制 $timestamp 的译文',
                  onPressed: () => _session.copy(item),
                  icon: CopyConfirmIcon(
                    trigger: _session.copyTrigger(item.id),
                    size: GlassMetrics.iconButtonIcon,
                  ),
                ),
                HistoryHoverIconButton(
                  tooltip: '重新翻译',
                  semanticsLabel: '重新翻译 $timestamp 的原文',
                  onPressed: () => _session.retranslate(item),
                  icon: const LineIcon(LucideIcons.refreshCw),
                ),
                HistoryHoverIconButton(
                  tooltip: '删除翻译记录',
                  semanticsLabel: '删除 $timestamp 的翻译记录',
                  onPressed: _session.managing
                      ? null
                      : () => _session.deleteHistory(id: item.id),
                  icon: const LineIcon(LucideIcons.trash2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _session
      ..removeListener(_rebuild)
      ..dispose();
    _search.dispose();
    super.dispose();
  }

  Widget _buildFooter() {
    if (_session.loading) {
      return Row(
        key: const ValueKey('history-loading-more'),
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoActivityIndicator(
            radius: 8,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: GlassMetrics.space8),
          const GlassText.caption('正在加载更早的记录'),
        ],
      );
    }
    if (_session.pageError != null) {
      return NativeGlassBanner(
        message: _session.pageError!,
        actionLabel: '重试加载',
        onAction: _session.retryPage,
      );
    }
    return GlassButton.text(
      onPressed: _session.loadMore,
      child: const Text('加载更多'),
    );
  }

  Widget _buildHistoryBody(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (_session.items.isEmpty && _session.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_session.items.isEmpty && _session.pageError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(GlassMetrics.pagePadding),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: _buildFooter(),
          ),
        ),
      );
    }
    if (_session.items.isEmpty) {
      if (_session.hasActiveFilters) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(GlassMetrics.pagePadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const GlassText.sectionTitle('没有匹配的翻译历史'),
                const SizedBox(height: GlassMetrics.space12),
                GlassButton.text(
                  onPressed: _session.clearFilters,
                  child: const Text('清除筛选'),
                ),
              ],
            ),
          ),
        );
      }
      final shortcut = _session.shortcuts?.translate ?? const <String>[];
      return GlassEmptyState(
        illustration: const _TranslationExample(),
        title: shortcut.isEmpty ? '选中文字，就能翻译' : '选中一句话，按下快捷键',
        prefix: shortcut.isEmpty ? '翻译过的内容会留在这里' : '',
        shortcutTokens: shortcut,
        action: shortcut.isEmpty
            ? GlassButton.text(
                onPressed: () => _session.openSettings(SettingsPage.shortcuts),
                child: const Text('打开设置'),
              )
            : null,
      );
    }

    final groups = HistoryRules.groupByDate(_session.items, DateTime.now());
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 &&
            notification.metrics.extentAfter < 160 &&
            _session.pageError == null) {
          _session.loadMore();
        }
        return false;
      },
      child: CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(
            child: SizedBox(height: GlassMetrics.space12),
          ),
          for (final group in groups)
            SliverMainAxisGroup(
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _DateGroupHeaderDelegate(
                    label: group.label,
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
                      children: [
                        for (final item in group.records)
                          _buildRecordRow(context, item),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          if (!_session.done || _session.loading || _session.pageError != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  GlassMetrics.pagePadding,
                  0,
                  GlassMetrics.pagePadding,
                  GlassMetrics.space24,
                ),
                child: Center(child: _buildFooter()),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return NativeGlassApp(
      title: '历史记录',
      home: NativeGlassWindowPage(
        glass: true,
        child: Builder(key: _pageKey, builder: _buildPage),
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          _buildHeader(context),
          Expanded(
            child: IndexedStack(
              index: _session.section.index,
              children: [
                Column(
                  children: [
                    _buildManagement(context),
                    Expanded(child: _buildHistoryBody(context)),
                  ],
                ),
                if (_session.version(HistorySection.vocabulary)
                    case final version?)
                  VocabularyPage(channel: widget.channel, version: version)
                else
                  const SizedBox.shrink(),
                if (_session.version(HistorySection.screenshots)
                    case final version?)
                  ScreenshotHistoryPage(
                    channel: widget.channel,
                    version: version,
                    screenshotShortcutTokens:
                        _session.shortcuts?.screenshot ?? const [],
                    onOpenSettings: () =>
                        _session.openSettings(SettingsPage.developer),
                  )
                else
                  const SizedBox.shrink(),
                if (_session.version(HistorySection.meetings)
                    case final version?)
                  _MeetingPage(
                    channel: widget.channel,
                    version: version,
                    shortcut: _session.shortcuts?.meeting ?? const [],
                  )
                else
                  const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TranslationExample extends StatelessWidget {
  const _TranslationExample();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = NativeGlassTheme.accentOf(context);
    final text = Theme.of(context).textTheme;
    Widget line(double width) => Container(
      width: width,
      height: GlassMetrics.space8,
      decoration: BoxDecoration(
        color: AppColors.onSurfaceTertiary(dark).withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(GlassMetrics.space4),
      ),
    );

    return Semantics(
      image: true,
      label: '选中文字后点击翻译按钮',
      excludeSemantics: true,
      child: SizedBox(
        width: 232,
        height: 104,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: GlassMetrics.space12,
          children: [
            line(204),
            line(232),
            Row(
              spacing: GlassMetrics.space8,
              children: [
                line(36),
                ColoredBox(
                  color: accent.withValues(alpha: 0.22),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: GlassMetrics.space4,
                    ),
                    child: Text('Hello!', style: text.titleMedium),
                  ),
                ),
                Container(
                  width: 72,
                  height: 28,
                  decoration: NativeGlassTheme.faceDecoration(
                    Theme.of(context).brightness,
                    radius: GlassMetrics.controlRadius,
                    color: AppColors.panel(dark),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: GlassMetrics.iconGap,
                    children: [
                      LineIcon(
                        LucideIcons.languages,
                        size: GlassMetrics.iconButtonIcon,
                        color: accent,
                      ),
                      Text(
                        '翻译',
                        style: text.labelLarge!.copyWith(
                          fontSize: GlassMetrics.bodyFont,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            line(156),
          ],
        ),
      ),
    );
  }
}

class _DateGroupHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _DateGroupHeaderDelegate({
    required this.label,
    required this.background,
    required this.textColor,
  });

  final String label;
  final Color background;
  final Color textColor;

  @override
  double get minExtent => 32;

  @override
  double get maxExtent => 32;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => ColoredBox(
    color: overlapsContent ? background : Colors.transparent,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
        GlassMetrics.pagePadding + GlassMetrics.groupHeaderIndent,
        7,
        GlassMetrics.pagePadding,
        8,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          label,
          style: TextStyle(
            fontSize: GlassMetrics.captionFont,
            height: GlassMetrics.captionLine / GlassMetrics.captionFont,
            fontWeight: FontWeight.w600,
            color: textColor,
          ),
        ),
      ),
    ),
  );

  @override
  bool shouldRebuild(_DateGroupHeaderDelegate oldDelegate) =>
      oldDelegate.label != label ||
      oldDelegate.background != background ||
      oldDelegate.textColor != textColor;
}

Widget _historySearch(
  String id,
  TextEditingController controller,
  String hint,
  VoidCallback changed,
  VoidCallback clear,
) => SizedBox(
  height: GlassMetrics.hitSize,
  child: NativeGlassInputBox(
    child: TextField(
      key: ValueKey('$id-search'),
      controller: controller,
      maxLines: 1,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        hintText: hint,
        prefixIconConstraints: const BoxConstraints.tightFor(
          width: GlassMetrics.hitSize,
          height: GlassMetrics.hitSize,
        ),
        prefixIcon: const LineIcon(LucideIcons.search, size: GlassMetrics.icon),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
        suffixIconConstraints: const BoxConstraints.tightFor(
          width: GlassMetrics.hitSize,
          height: GlassMetrics.hitSize,
        ),
        suffixIcon: controller.text.isEmpty
            ? null
            : AppTooltip(
                message: '清空搜索',
                child: IconButton(
                  key: ValueKey('$id-search-clear'),
                  constraints: const BoxConstraints.tightFor(
                    width: GlassMetrics.hitSize,
                    height: GlassMetrics.hitSize,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const LineIcon(LucideIcons.x, size: GlassMetrics.icon),
                  onPressed: clear,
                ),
              ),
      ),
      onChanged: (_) => changed(),
    ),
  ),
);
