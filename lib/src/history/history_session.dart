import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../common/constants/history.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/preference_keys.dart';
import '../common/constants/protocol/shortcut_keys.dart';
import '../common/constants/settings_page.dart';
import '../common/utils/shortcut_tokens.dart';
import 'history_rules.dart';
import 'translation/translation_history.dart';

typedef HistoryShortcutTokens = ({
  List<String> translate,
  List<String> screenshot,
  List<String> meeting,
});

typedef HistoryConfirm = Future<bool> Function({
  required String title,
  required String message,
  bool destructive,
});

class HistorySession extends ChangeNotifier {
  HistorySession({
    required this.channel,
    required this.search,
    required this.confirm,
  }) {
    channel.setMethodCallHandler(_handleCall);
    unawaited(loadMore());
    unawaited(loadManagement(prompt: true));
    unawaited(loadShortcuts());
  }

  static const searchDelay = Duration(milliseconds: 200);

  final MethodChannel channel;
  final TextEditingController search;
  final HistoryConfirm confirm;
  bool _disposed = false;

  final _items = <TranslationRecord>[];
  bool _loading = false;
  int _requestVersion = 0;
  bool _done = false;
  String? _pageError;
  bool _failedReset = false;
  String _source = '';
  List<String> _sources = [];
  DateTime? _from;
  DateTime? _to;
  int? _retentionDays;
  bool _retentionConfirmed = true;
  bool _managing = false;
  String? _managementError;
  HistoryShortcutTokens? _shortcutTokens;
  HistorySection _section = HistorySection.history;
  final _versions = {HistorySection.history: 0};
  final _pending = <HistorySection>{};
  Timer? _searchDebounce;
  final Map<int, int> _copyTriggers = {};

  List<TranslationRecord> get items => _items;
  bool get loading => _loading;
  bool get done => _done;
  String? get pageError => _pageError;
  String get source => _source;
  Set<String> get sourceOptions =>
      HistoryRules.sourceOptions(_sources, _source);
  DateTime? get from => _from;
  DateTime? get to => _to;
  int? get retentionDays => _retentionDays;
  bool get retentionConfirmed => _retentionConfirmed;
  bool get managing => _managing;
  String? get managementError => _managementError;
  HistoryShortcutTokens? get shortcuts => _shortcutTokens;
  HistorySection get section => _section;
  int? version(HistorySection section) => _versions[section];
  int copyTrigger(int id) => _copyTriggers[id] ?? 0;
  bool get hasChoiceFilters =>
      HistoryRules.hasChoiceFilters(source: _source, from: _from, to: _to);
  bool get hasActiveFilters => HistoryRules.hasActiveFilters(
    query: search.text,
    source: _source,
    from: _from,
    to: _to,
  );

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _handleCall(MethodCall call) async {
    if (call.method == MethodNames.showRecordings) {
      selectSection(HistorySection.meetings);
      return;
    }
    final changed = switch (call.method) {
      MethodNames.recordingsChanged => HistorySection.meetings,
      MethodNames.historyChanged => HistorySection.values.byName(
        (call.arguments as Map)['section'] as String,
      ),
      _ => null,
    };
    if (changed == null || !_versions.containsKey(changed)) return;
    if (changed != _section) {
      _pending.add(changed);
      return;
    }
    await _refreshSection(changed);
  }

  Future<void> _refreshSection(HistorySection section) async {
    if (section == HistorySection.history) {
      await refresh();
      return;
    }
    _versions[section] = _versions[section]! + 1;
    _changed();
  }

  Future<void> loadShortcuts() async {
    try {
      final settings = await channel.invokeMapMethod<Object?, Object?>(
        DartEngineMethodNames.getSettings,
      );
      if (_disposed || settings == null) return;
      List<String> tokens(String key) =>
          switch (ShortcutKeys.parse(settings[key] as Map?)) {
            final shortcut? => shortcutTokens(shortcut),
            null => const [],
          };
      _shortcutTokens = (
        translate: tokens(PreferenceKeys.shortcut),
        screenshot: tokens(PreferenceKeys.screenshotShortcut),
        meeting: tokens(PreferenceKeys.meetingShortcut),
      );
      _changed();
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
  }

  void selectSection(HistorySection section) {
    _section = section;
    _versions[section] ??= 0;
    if (_pending.remove(section)) {
      unawaited(_refreshSection(section));
    } else {
      _changed();
    }
  }

  Future<void> loadMore({bool reset = false}) async {
    if (!reset && (_loading || _done)) return;
    final version = reset ? ++_requestVersion : _requestVersion;
    bool current() => !_disposed && version == _requestVersion;
    _loading = true;
    _pageError = null;
    _changed();
    try {
      final page = await channel.invokeListMethod<Map<Object?, Object?>>(
        DartEngineMethodNames.historyPage,
        HistoryRules.pageArguments(
          query: search.text.trim(),
          source: _source,
          from: _from,
          to: _to,
          after: reset ? null : _items.lastOrNull,
        ),
      );
      if (!current()) return;
      final records = page!.map(TranslationRecord.fromMap).toList();
      if (reset) _items.clear();
      _items.addAll(records);
      _done = HistoryRules.isLastPage(records.length);
      _changed();
    } on PlatformException catch (error) {
      if (!current()) return;
      _failedReset = reset;
      _pageError = error.message ?? '无法读取翻译历史';
      _changed();
    } finally {
      if (current()) {
        _loading = false;
        _changed();
      }
    }
  }

  Future<void> retryPage() => loadMore(reset: _failedReset);

  Future<void> refresh() async {
    await Future.wait([loadMore(reset: true), loadManagement()]);
  }

  Future<void> loadManagement({bool prompt = false}) async {
    try {
      final results = await Future.wait<Object?>([
        channel.invokeListMethod<String>(DartEngineMethodNames.historySources),
        channel.invokeMapMethod<String, Object?>(
          DartEngineMethodNames.historyRetention,
        ),
      ]);
      final sources = results[0] as List<String>?;
      final retention = results[1] as Map<String, Object?>?;
      if (_disposed) return;
      _sources = sources!;
      _retentionDays = retention!['days'] as int;
      _retentionConfirmed = retention['confirmed'] as bool;
      _managementError = null;
      _changed();
      if (!prompt || _retentionConfirmed) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) unawaited(changeRetention(_retentionDays!));
      });
    } on PlatformException catch (error) {
      if (_disposed) return;
      _managementError = error.message ?? '无法读取历史管理设置';
      _changed();
    }
  }

  void _setManaging(bool value) {
    if (_disposed) return;
    _managing = value;
    _changed();
  }

  Future<void> changeRetention(int days) async {
    _setManaging(true);
    try {
      final preview = await channel.invokeMapMethod<String, Object?>(
        DartEngineMethodNames.historyRetention,
        {'days': days},
      );
      if (_disposed) return;
      final count = preview!['expiredCount'] as int;
      if (days != 0 &&
          !await confirm(
            title: '设置历史保留期限',
            message: '保留最近 $days 天的翻译历史，将清理 $count 条记录。确认后持续自动清理。',
          )) {
        return;
      }
      await channel.invokeMethod<void>(
        DartEngineMethodNames.setHistoryRetention,
        {'days': days},
      );
      if (!_disposed) await refresh();
    } on PlatformException catch (error) {
      if (_disposed) return;
      _managementError = error.message ?? '无法保存历史保留期限';
      _changed();
    } finally {
      _setManaging(false);
    }
  }

  Future<void> deleteHistory({int? id}) async {
    final confirmed = await confirm(
      title: id == null ? '清空全部翻译历史' : '删除翻译记录',
      message: id == null
          ? '清空全部翻译历史，不受当前筛选范围限制。此操作无法撤销。'
          : '删除这条翻译记录？此操作无法撤销。',
      destructive: true,
    );
    if (!confirmed || _disposed) return;
    _setManaging(true);
    try {
      await channel.invokeMethod<void>(
        id == null
            ? DartEngineMethodNames.clearHistory
            : DartEngineMethodNames.deleteHistory,
        id == null ? null : {'id': id},
      );
      if (_disposed) return;
      if (id == null) _resetFilters();
      await refresh();
    } on PlatformException catch (error) {
      if (_disposed) return;
      _managementError = error.message ?? '无法删除翻译历史';
      _changed();
    } finally {
      _setManaging(false);
    }
  }

  void _resetFilters() {
    _searchDebounce?.cancel();
    search.clear();
    _source = '';
    _from = null;
    _to = null;
    _changed();
  }

  void searchChanged() {
    _changed();
    _searchDebounce?.cancel();
    _searchDebounce = Timer(searchDelay, () {
      if (!_disposed) unawaited(loadMore(reset: true));
    });
  }

  void clearSearch() {
    _searchDebounce?.cancel();
    search.clear();
    _changed();
    unawaited(loadMore(reset: true));
  }

  void clearFilters() {
    _resetFilters();
    unawaited(loadMore(reset: true));
  }

  void selectAllSources() {
    if (_source.isEmpty) return;
    clearSource();
  }

  void toggleSource(String source) {
    _source = HistoryRules.toggledSource(_source, source);
    _changed();
    unawaited(loadMore(reset: true));
  }

  void clearSource() {
    _source = '';
    _changed();
    unawaited(loadMore(reset: true));
  }

  Future<void> setDate({required bool start, required DateTime date}) async {
    if (start) {
      _from = date;
    } else {
      _to = date;
    }
    _changed();
    await loadMore(reset: true);
  }

  void clearFrom() {
    _from = null;
    _changed();
    unawaited(loadMore(reset: true));
  }

  void clearTo() {
    _to = null;
    _changed();
    unawaited(loadMore(reset: true));
  }

  Future<void> copy(TranslationRecord item) async {
    await Clipboard.setData(ClipboardData(text: item.translatedText));
    if (_disposed) return;
    _copyTriggers[item.id] = copyTrigger(item.id) + 1;
    _changed();
  }

  Future<void> retranslate(TranslationRecord item) =>
      channel.invokeMethod<void>(MethodNames.translateText, {
        'text': item.sourceText,
        'sourceAppName': item.sourceLabel,
      });

  Future<void> openSettings([SettingsPage? page]) => channel.invokeMethod<void>(
    MethodNames.openSettings,
    {'page': page?.name},
  );

  @override
  void dispose() {
    _disposed = true;
    _searchDebounce?.cancel();
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}
