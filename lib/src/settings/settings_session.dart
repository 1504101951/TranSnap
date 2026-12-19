import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../common/constants/protocol/method_names.dart';
import '../common/constants/speech.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/protocol/shortcut_keys.dart';
import '../common/constants/screenshot/toolbar_grid.dart';
import '../common/constants/translation/text_mode.dart';
import '../common/preferences/app_settings.dart';
import '../common/preferences/glossary.dart';
import '../common/preferences/service_config.dart';
import '../common/preferences/stickers.dart';
import '../history/recordings/meeting.dart';
import 'settings_autosave.dart';

enum SettingsPage {
  general,
  personalization,
  languages,
  services,
  shortcuts,
  exclusions,
  screenshotSave,
  recording,
  screenshotActions,
  stickers,
  toolbar,
  speechRecognition,
  captions,
  meetings,
  mcp,
  about,
}

typedef ServiceDraft = ({
  ServiceConfig config,
  Map<String, String> credentials,
});

typedef PromptDraft = ({
  Map<TextMode, String> prompts,
  Map<TextMode, bool> thinking,
});

typedef StickerImage = ({Uint8List bytes, int width, int height});

class SettingsSession extends ChangeNotifier {
  SettingsSession({
    required this.channel,
    required this.capabilities,
    required this.gifMaximumWidth,
    this.windowScrollOffset,
    this.onUnhandledCall,
  }) {
    channel.setMethodCallHandler(_handleCall);
    unawaited(load());
    if (has(PlatformCapability.appleTranslation)) {
      unawaited(_checkLanguagePacks());
    }
    if (has(PlatformCapability.screenshot)) unawaited(_loadStickerDirectory());
  }

  final MethodChannel channel;
  final Set<PlatformCapability> capabilities;
  final TextEditingController gifMaximumWidth;
  final double? Function()? windowScrollOffset;
  final Future<void> Function(MethodCall call)? onUnhandledCall;
  bool _disposed = false;

  AppSettings? _settings;
  Map<Object?, Object?> _status = {};
  Map<Object?, Object?> speechState = {};

  int _speechRequest = 0;
  List<MeetingInfo> _recent = const [];
  List<MeetingInfo> get recent => _recent;

  Future<void> openRecording([String? id]) async {
    try {
      if (id == null) {
        await channel.invokeMethod<void>(MethodNames.showRecordings);
      } else {
        await channel.invokeMethod<void>(DartEngineMethodNames.openMeeting, {
          'id': id,
        });
      }
    } on PlatformException catch (error) {
      _report(error.message);
    }
  }

  Future<void> _loadSpeech() async {
    final request = ++_speechRequest;
    try {
      final state = await channel.invokeMapMethod<Object?, Object?>(
        DartEngineMethodNames.speechState,
      );
      if (state == null || _disposed || request != _speechRequest) return;
      speechState = state;
      _recent = [
        for (final row in state['recent'] as List? ?? const [])
          MeetingInfo.fromMap(row as Map),
      ];
      _changed();
    } on PlatformException catch (error) {
      if (!_disposed && request == _speechRequest) _report(error.message);
    }
  }

  Future<void> model(
    SpeechModel kind,
    ModelAction action, {
    bool fromFolder = false,
  }) async {
    try {
      String? source;
      if (fromFolder) {
        source = await channel.invokeMethod<String>(
          MethodNames.chooseDirectory,
        );
        if (_disposed || source == null) return;
      }
      final installed = await channel.invokeMethod<bool>(
        DartEngineMethodNames.speechModel,
        {'kind': kind.name, 'action': action.name, 'source': ?source},
      );
      if (_disposed || action == ModelAction.cancel) return;
      if (action == ModelAction.install && installed != true) return;
      if (kind == SpeechModel.diarization) {
        edit(
          () => _settings!.speech.identifySpeakers =
              action == ModelAction.install,
        );
      } else if (action == ModelAction.install) {
        edit(() => _settings!.speech.engine = SpeechEngine.local);
      }
      await _loadSpeech();
    } on PlatformException catch (error) {
      _report(error.message);
    }
  }

  AutosaveState _autosave = const AutosaveState();
  Completer<bool>? _saveCompletion;
  String? _recordingTarget;
  bool _adjustingOpacity = false;
  Set<String> _credentialIds = {};
  final Map<String, Map<String, String>?> _credentials = {};
  SettingsPage _page = SettingsPage.general;
  bool _checkingUpdates = false;
  String? _languagePackStatus;
  bool? _historyRecording;
  bool _savingHistoryRecording = false;
  bool? _screenshotHistoryRecording;
  bool _savingScreenshotHistoryRecording = false;
  Set<ToolbarShortcut> _systemShortcutSlots = const {};
  bool _inputLanguages = false;
  String? _stickerDirectory;
  String? _systemLanguage;

  AppSettings? get settings => _settings;
  Map<Object?, Object?> get status => _status;
  AutosaveState get autosave => _autosave;
  String? get recordingTarget => _recordingTarget;
  SettingsPage get page => _page;
  bool get checkingUpdates => _checkingUpdates;
  String? get languagePackStatus => _languagePackStatus;
  bool? get historyRecording => _historyRecording;
  bool get savingHistoryRecording => _savingHistoryRecording;
  bool? get screenshotHistoryRecording => _screenshotHistoryRecording;
  bool get savingScreenshotHistoryRecording =>
      _savingScreenshotHistoryRecording;
  Set<ToolbarShortcut> get systemShortcutSlots => _systemShortcutSlots;
  Map<ToolbarShortcut, String> get globalShortcutSlots {
    final settings = _settings!;
    return {
      for (final (shortcut, purpose) in [
        (settings.shortcut, '全局翻译'),
        (settings.inputShortcut, '输入翻译'),
        (settings.screenshotShortcut, '区域截图'),
        (settings.speech.captionShortcut, '实时字幕'),
        (settings.speech.meetingShortcut, '开始/停止录音'),
      ])
        if (shortcut != null)
          ?ToolbarGrid.slotOf(shortcut.key, shortcut.modifiers): purpose,
    };
  }

  bool get inputLanguages => _inputLanguages;
  String? get stickerDirectory => _stickerDirectory;
  String get systemLanguage =>
      (_status['systemLanguage'] as String?) ?? _systemLanguage ?? 'en';

  bool has(PlatformCapability capability) => capabilities.contains(capability);

  Map<String, String> draftCredentials(String? id) =>
      _credentials[id] ?? const {};

  bool hasCredentials(String? id) => _credentialIds.contains(id);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _report(String? message, {bool failed = true}) {
    _autosave = AutosaveRules.report(_autosave, message, failed: failed);
    _changed();
  }

  Future<Object?> _handleCall(MethodCall call) async {
    if (call.method == MethodNames.recordingsChanged) {
      if (_page == SettingsPage.meetings) await _loadSpeech();
      return null;
    }
    if (call.method == MethodNames.publishSpeechState) {
      speechState = {...speechState, ...call.arguments as Map};
      _changed();
      return null;
    }
    if (call.method == MethodNames.settingsWindowState) {
      if (_autosave.saving) await _saveCompletion!.future;
      if (_disposed ||
          !_autosave.settled ||
          _autosave.saving ||
          _adjustingOpacity ||
          _recordingTarget != null ||
          _savingHistoryRecording ||
          _savingScreenshotHistoryRecording) {
        return null;
      }
      final offset = windowScrollOffset?.call();
      if (offset == null) return null;
      return {
        'page': _page.name,
        'inputLanguages': _inputLanguages,
        'scrollOffset': offset,
      };
    }
    if (call.method == MethodNames.refreshSettings) {
      await load();
      return null;
    }
    await onUnhandledCall?.call(call);
    return null;
  }

  void openPage(SettingsPage page, String title) {
    _page = page;
    if (page == SettingsPage.general) _languagePackStatus = null;
    _recordingTarget = null;
    _autosave = AutosaveRules.pageOpened(_autosave);
    _changed();
    unawaited(_syncWindowTitle(title));
    if (page == SettingsPage.general &&
        has(PlatformCapability.appleTranslation)) {
      unawaited(_checkLanguagePacks());
    }
    if (page == SettingsPage.toolbar) unawaited(_loadSystemShortcuts());
    if (page == SettingsPage.speechRecognition ||
        page == SettingsPage.meetings) {
      unawaited(_loadSpeech());
    }
  }

  void resumed() {
    unawaited(refreshStatus());
    if (_page == SettingsPage.general &&
        has(PlatformCapability.appleTranslation)) {
      unawaited(_checkLanguagePacks());
    }
  }

  Future<void> openLink(String url) async {
    bool? opened;
    try {
      opened = await channel.invokeMethod<bool>(MethodNames.openLink, {
        'url': url,
      });
    } on PlatformException catch (_) {}
    if (opened == true || _disposed) return;
    _report('无法打开链接');
  }

  Future<void> checkForUpdates() async {
    if (_checkingUpdates) return;
    _checkingUpdates = true;
    _changed();
    try {
      await channel.invokeMethod<void>(MethodNames.checkForUpdates);
    } on PlatformException catch (error) {
      _report(error.message ?? '无法检查更新');
    } finally {
      _checkingUpdates = false;
      _changed();
    }
  }

  Future<void> openSystemPane(String method) =>
      channel.invokeMethod<void>(method);

  Future<void> _syncWindowTitle(String title) async {
    try {
      await channel.invokeMethod<void>(MethodNames.setWindowTitle, {
        'title': title,
      });
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
  }

  Future<void> loadSystemShortcuts() => _loadSystemShortcuts();

  Future<void> checkLanguagePacks() => _checkLanguagePacks();

  Future<void> _loadSystemShortcuts() async {
    final entries =
        await channel.invokeListMethod<Map<Object?, Object?>>(
          MethodNames.systemShortcuts,
        ) ??
        const [];
    _systemShortcutSlots = {
      for (final entry in entries)
        ?ToolbarGrid.slotOf(
          entry['key']! as String,
          ShortcutModifiers.parse(entry['modifiers']! as List),
        ),
    };
    _changed();
  }

  Future<void> _checkLanguagePacks() async {
    String? status;
    try {
      status = await channel.invokeMethod<String>(
        DartEngineMethodNames.checkSystemTranslation,
      );
      if (status == null) return;
    } on PlatformException catch (error) {
      status = error.message ?? '无法检查语言包状态';
    } on MissingPluginException {
      status = '无法检查语言包状态';
    }
    _languagePackStatus = status;
    _changed();
  }

  Future<void> _loadStickerDirectory() async {
    _stickerDirectory = await channel.invokeMethod<String>(
      MethodNames.stickerDirectory,
    );
    _changed();
  }

  void showInputLanguages(bool value) {
    _inputLanguages = value;
    _changed();
  }

  Future<void> refreshStatus() async {
    final status = await channel.invokeMapMethod<Object?, Object?>(
      MethodNames.systemStatus,
    );
    _status = status!;
    _changed();
  }

  Future<void> _refreshHistoryRecording() async {
    bool? historyRecording;
    bool? screenshotRecording;
    try {
      historyRecording = await channel.invokeMethod<bool>(
        DartEngineMethodNames.historyRecording,
      );
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
    try {
      screenshotRecording = await channel.invokeMethod<bool>(
        MethodNames.screenshotHistoryRecording,
      );
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
    _historyRecording = historyRecording ?? _historyRecording;
    _screenshotHistoryRecording =
        screenshotRecording ?? _screenshotHistoryRecording;
    _changed();
  }

  Future<void> setHistoryRecording(bool enabled) async {
    _savingHistoryRecording = true;
    _autosave = AutosaveRules.cleared(_autosave);
    _changed();
    try {
      await channel.invokeMethod<void>(
        DartEngineMethodNames.setHistoryRecording,
        {'enabled': enabled},
      );
      _historyRecording = enabled;
    } on PlatformException catch (error) {
      _autosave = AutosaveRules.report(_autosave, error.message ?? '无法保存记录设置');
    } finally {
      _savingHistoryRecording = false;
      _changed();
    }
  }

  Future<void> setScreenshotHistoryRecording(bool enabled) async {
    _savingScreenshotHistoryRecording = true;
    _autosave = AutosaveRules.cleared(_autosave);
    _changed();
    try {
      await channel.invokeMethod<void>(
        DartEngineMethodNames.setScreenshotHistoryRecording,
        {'enabled': enabled},
      );
      _screenshotHistoryRecording = enabled;
    } on PlatformException catch (error) {
      _autosave = AutosaveRules.report(_autosave, error.message ?? '无法保存记录设置');
    } finally {
      _savingScreenshotHistoryRecording = false;
      _changed();
    }
  }

  Future<void> fontRequest(String method, String set) async {
    try {
      await channel.invokeMethod<Object?>(method, set);
      await load();
    } on PlatformException catch (error) {
      _report(error.message);
    }
  }

  Future<void> load() async {
    try {
      final map = (await channel.invokeMapMethod<Object?, Object?>(
        DartEngineMethodNames.getSettings,
      ))!;
      await refreshStatus();
      await _refreshHistoryRecording();
      if (_disposed) return;
      final revision = map['revision'] as int;
      switch (AutosaveRules.loadDecision(_autosave, revision)) {
        case AutosaveLoad.ignore:
          return;
        case AutosaveLoad.conflict:
          _autosave = AutosaveRules.remoteConflict(_autosave);
          _changed();
          return;
        case AutosaveLoad.apply:
          break;
      }
      _autosave = AutosaveRules.loaded(
        _autosave,
        revision: revision,
        error: map['error'] as String?,
      );
      _settings = AppSettings.fromMap(map);
      _systemLanguage = (map['systemLanguage'] as String?) ?? _systemLanguage;
      gifMaximumWidth.text = _settings!.gifMaximumWidth?.toString() ?? '';
      if (map[MethodNames.credentialIds] case final List ids) {
        _credentialIds = Set<String>.from(ids);
      }
      _credentials.clear();
      _changed();
    } on PlatformException catch (error) {
      _report(error.message);
    }
  }

  Future<void> reloadDiscardingEdits() {
    _autosave = AutosaveRules.discardEdits(_autosave);
    return load();
  }

  Future<void> previewAppearance(Map<String, Object>? fields) =>
      channel.invokeMethod<void>(MethodNames.previewAppearance, fields);

  void startAdjusting() => _adjustingOpacity = true;

  Future<bool> finishAdjusting() {
    _adjustingOpacity = false;
    return save();
  }

  Future<bool> save() async {
    if (_autosave.saving) return _saveCompletion!.future;
    if (!AutosaveRules.canSave(_autosave, adjusting: _adjustingOpacity)) {
      return _autosave.settled;
    }
    final completion = Completer<bool>();
    _saveCompletion = completion;
    _autosave = AutosaveRules.saveStarted(_autosave);
    _changed();
    try {
      while (AutosaveRules.canSave(_autosave, adjusting: _adjustingOpacity)) {
        _settings!.validate();
        final generation = _autosave.editGeneration;
        final preferences = AppSettings.fromMap(_settings!.toMap()).toMap();
        final credentials = _credentials.map(
          (id, value) => MapEntry(
            id,
            value == null ? null : Map<String, String>.from(value),
          ),
        );
        final saved = (await channel.invokeMapMethod<Object?, Object?>(
          DartEngineMethodNames.saveSettings,
          {
            ...preferences,
            'revision': _autosave.revision,
            'credentials': credentials,
          },
        ))!;
        if (_disposed) return false;
        if (generation == _autosave.editGeneration) {
          _settings = AppSettings.fromMap(saved);
        }
        _autosave = AutosaveRules.saved(
          _autosave,
          revision: saved['revision'] as int,
          generation: generation,
        );
        if (saved[MethodNames.credentialIds] case final List ids) {
          _credentialIds = Set<String>.from(ids);
        }
        if (saved['error'] case final String warning
            when !_autosave.conflicted) {
          _autosave = AutosaveRules.report(_autosave, warning, failed: false);
        }
        for (final entry in credentials.entries) {
          if (_credentials.containsKey(entry.key) &&
              mapEquals(_credentials[entry.key], entry.value)) {
            _credentials.remove(entry.key);
          }
        }
        _changed();
        await refreshStatus();
      }
    } catch (error) {
      if (_disposed) return false;
      unawaited(previewAppearance(null));
      _autosave = AutosaveRules.saveFailed(_autosave, error);
    } finally {
      _autosave = AutosaveRules.saveFinished(_autosave);
      _changed();
      completion.complete(_autosave.settled);
    }
    return _autosave.settled;
  }

  Future<void> recordShortcut(
    String target,
    void Function(AppSettings settings, Shortcut? shortcut) apply,
  ) async {
    if (_recordingTarget != null) return;
    _recordingTarget = target;
    _changed();
    try {
      final key = await channel.invokeMapMethod<Object?, Object?>(
        MethodNames.recordShortcut,
      );
      if (_disposed || key == null || _recordingTarget != target) return;
      edit(() => apply(_settings!, ShortcutKeys.parse(key)!));
    } on PlatformException catch (error) {
      if (_recordingTarget == target) _report(error.message);
    } finally {
      if (_recordingTarget == target) {
        _recordingTarget = null;
        _changed();
      }
    }
  }

  void clearShortcut(
    void Function(AppSettings settings, Shortcut? shortcut) apply,
  ) => edit(() => apply(_settings!, null));

  Future<void> addExclusion() async {
    final app = await channel.invokeMapMethod<String, String>(
      MethodNames.chooseExcludedApp,
    );
    if (app == null || _disposed) return;
    edit(() => _settings!.excludedApps[app['id']!] = app['name']!);
  }

  Future<void> chooseScreenshotDirectory() async {
    final path = await channel.invokeMethod<String>(
      MethodNames.chooseDirectory,
    );
    if (_disposed || path == null) return;
    edit(() => _settings!.screenshotSaveDirectory = path);
  }

  Future<void> requestScreenAccess() async {
    try {
      final status = await channel.invokeMapMethod<Object?, Object?>(
        MethodNames.requestScreenAccess,
      );
      if (_disposed || status == null) return;
      _status = {..._status, ...status};
      _report(
        status['screenAccess'] == true
            ? '已获得屏幕录制权限。'
            : '请在系统设置中允许 TranSnap 的屏幕录制。',
        failed: status['screenAccess'] != true,
      );
    } on PlatformException catch (error) {
      _report(error.message);
    }
  }

  void edit(VoidCallback change, {bool submit = true}) {
    change();
    _autosave = AutosaveRules.edited(_autosave);
    _changed();
    if (submit) unawaited(save());
  }

  void deleteService(ServiceConfig service) => edit(() {
    _settings!.services.remove(service);
    _credentials[service.id] = null;
    if (_settings!.speech.summaryServiceId == service.id) {
      _settings!.speech.summaryServiceId = null;
    }
    if (_settings!.defaultServiceId == service.id) {
      _settings!.defaultServiceId = ServiceConfig.builtins(capabilities)
          .keys
          .first;
    }
  });

  void saveService(ServiceDraft draft) => edit(() {
    final index = _settings!.services.indexWhere(
      (e) => e.id == draft.config.id,
    );
    if (index < 0) {
      _settings!.services.add(draft.config);
    } else {
      _settings!.services[index] = draft.config;
    }
    if (draft.credentials.isNotEmpty) {
      _credentials[draft.config.id] = draft.credentials;
    }
  });

  void replaceGlossary(List<GlossaryEntry> entries) => edit(
    () => _settings!.glossary
      ..clear()
      ..addAll(entries),
  );

  Future<void> importGlossary(List<GlossaryEntry> entries) async {
    if (_autosave.saving) await save();
    if (_disposed) return;
    final previous = [..._settings!.glossary];
    final wasDirty = _autosave.dirty;
    edit(
      () => _settings!.glossary
        ..clear()
        ..addAll(entries),
      submit: false,
    );
    if (await save() || _disposed) return;
    _settings!.glossary
      ..clear()
      ..addAll(previous);
    _autosave = AutosaveRules.restoreDirty(_autosave, wasDirty);
    _changed();
    throw FormatException(
      _autosave.conflicted
          ? '设置已在其他窗口修改，请关闭设置窗口后重新打开再导入。'
          : _autosave.message ?? '导入保存失败，请重试。',
    );
  }

  void savePrompts(PromptDraft draft) => edit(() {
    _settings!.prompts.addAll(draft.prompts);
    _settings!.thinking.addAll(draft.thinking);
  });

  Future<StickerImage?> pickStickerImage() async {
    final picked = await channel.invokeMapMethod<String, Object?>(
      MethodNames.importStickerImage,
    );
    if (picked == null) return null;
    return (
      bytes: picked['bytes'] as Uint8List,
      width: picked['width'] as int,
      height: picked['height'] as int,
    );
  }

  Future<void> addSticker(Uint8List bytes, (double, double) size) async {
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    await channel.invokeMethod<String>(MethodNames.saveSticker, {
      'id': id,
      'bytes': bytes,
    });
    if (_disposed) return;
    edit(
      () => _settings!.stickers.add(
        StickerEntry(id: id, width: size.$1, height: size.$2),
      ),
    );
  }

  void removeSticker(StickerEntry sticker) {
    edit(
      () => _settings!.stickers.removeWhere((item) => item.id == sticker.id),
    );
    unawaited(
      channel.invokeMethod<void>(MethodNames.deleteSticker, {'id': sticker.id}),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}
