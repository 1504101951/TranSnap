import 'dart:async';
import 'dart:io';

import '../common/widgets/icon/line_icon.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/constants/style/interaction_metrics.dart';
import '../common/constants/protocol/preference_keys.dart';
import '../common/constants/project_links.dart';
import '../common/constants/style/drawing_metrics.dart';
import '../common/constants/style/appearance_modes.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/screenshot/toolbar_grid.dart';
import '../common/constants/protocol/shortcut_keys.dart';
import '../common/fonts/font_state.dart';
import 'personalization/font_set_picker.dart';
import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/error_codes.dart';
import '../common/constants/screenshot/screenshot_enums.dart';
import '../common/constants/translation/text_mode.dart';
import '../common/utils/shortcut_tokens.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';
import 'package:motor/motor.dart';

import '../common/widgets/motion/app_motion.dart';
import '../common/widgets/window/window_drag_area.dart';
import '../common/widgets/feedback/focus_visibility.dart';
import '../common/widgets/glass/glass_empty_state.dart';
import '../common/widgets/feedback/app_tooltip.dart';
import '../common/widgets/glass/glass_icon_button.dart';
import '../common/widgets/glass/native_glass.dart';

import '../common/preferences/app_settings.dart';
import 'recording/click_effect_player.dart';
import 'translation/prompt_editor.dart';
import 'screenshot/sticker_upload_dialog.dart';
import '../screenshot/drawing/drawing_controls.dart';
import '../common/preferences/stickers.dart';
import '../common/preferences/glossary.dart';
import 'translation/glossary_editor.dart';
import 'mcp/mcp_platforms.dart';
import 'mcp/mcp_settings_page.dart';
import '../common/preferences/service_config.dart';
import 'screenshot/screenshot_toolbar_editor.dart';
import 'translation/service_editor.dart';
import '../common/constants/style/app_colors.dart';

part 'general/general_page.dart';
part 'personalization/personalization_page.dart';
part 'translation/translation_pages.dart';
part 'screenshot/screenshot_pages.dart';
part 'recording/recording_page.dart';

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
  mcp,
}

class SettingsApp extends StatelessWidget {
  const SettingsApp({
    super.key,
    required this.capabilities,
    this.createMcpService = McpSettingsPage.defaultService,
  });

  final Set<PlatformCapability> capabilities;
  final McpPlatformService Function(String helperPath) createMcpService;

  static String generalTitle(Set<PlatformCapability> capabilities) =>
      capabilities.contains(PlatformCapability.permissions) ? '权限与启动' : '启动';

  @override
  Widget build(BuildContext context) => NativeGlassApp(
    title: generalTitle(capabilities),
    home: NativeGlassWindowPage(
      child: _SettingsPage(
        capabilities: capabilities,
        createMcpService: createMcpService,
      ),
    ),
  );
}

class _SettingsPage extends StatefulWidget {
  const _SettingsPage({
    required this.capabilities,
    required this.createMcpService,
  });

  final Set<PlatformCapability> capabilities;
  final McpPlatformService Function(String helperPath) createMcpService;
  @override
  State<_SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<_SettingsPage>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel(ChannelNames.settings);
  AppSettings? _settings;
  final _gifMaximumWidth = TextEditingController();
  Map<Object?, Object?> _status = {};
  String? _message;
  bool _saving = false;
  Completer<bool>? _saveCompletion;

  String? _recordingTarget;
  bool _failed = false;
  bool _dirty = false;
  bool _conflicted = false;
  int _revision = 0;
  int _editGeneration = 0;
  bool _adjustingOpacity = false;
  Set<String> _credentialIds = {};
  final Map<String, Map<String, String>?> _credentials = {};
  SettingsPage _page = SettingsPage.general;

  String? _languagePackStatus;
  bool? _historyRecording;
  bool _savingHistoryRecording = false;
  bool? _screenshotHistoryRecording;
  bool _savingScreenshotHistoryRecording = false;

  bool _has(PlatformCapability capability) =>
      widget.capabilities.contains(capability);

  late final List<NativeGlassSidebarSection<SettingsPage>> _sidebarSections = [
    (
      title: '通用',
      icon: LucideIcons.sliders,
      value: null,
      children: {
        SettingsPage.general: SettingsApp.generalTitle(widget.capabilities),
        SettingsPage.personalization: '个性化',
      },
    ),
    (
      title: '翻译',
      icon: LucideIcons.languages,
      value: null,
      children: {
        SettingsPage.languages: '语言与服务',
        SettingsPage.services: '服务列表',
        SettingsPage.shortcuts: '快捷键',
        SettingsPage.exclusions: '排除应用',
      },
    ),
    if (_has(PlatformCapability.screenshot))
      (
        title: '截图',
        icon: LucideIcons.scan,
        value: null,
        children: {
          SettingsPage.screenshotSave: '保存与导出',
          SettingsPage.recording: '录制',
          SettingsPage.screenshotActions: '操作',
          SettingsPage.stickers: '贴纸',
          SettingsPage.toolbar: '工具栏',
        },
      ),
    if (_has(PlatformCapability.mcp))
      (
        title: 'MCP',
        icon: LucideIcons.network,
        value: SettingsPage.mcp,
        children: {},
      ),
  ];

  String _pageTitle(SettingsPage page) {
    for (final section in _sidebarSections) {
      if (section.value == page) return section.title;
      final title = section.children[page];
      if (title != null) return title;
    }
    throw StateError('侧边栏缺少子页 $page');
  }

  Widget? _pageAction(SettingsPage page) => switch (page) {
    SettingsPage.services => _addButton('添加服务', _editService),
    SettingsPage.exclusions => _addButton('添加应用', _addExclusion),
    SettingsPage.stickers => _addButton('添加图片', _addSticker),
    _ => null,
  };

  Widget _addButton(String label, VoidCallback onPressed) => NativeGlassSurface(
    material: true,
    child: TextButton(
      onPressed: onPressed,
      child: NativeGlassIconLabel(icon: LucideIcons.plus, label: Text(label)),
    ),
  );

  void _openPage(SettingsPage page) {
    setState(() {
      _page = page;
      if (page == SettingsPage.general) _languagePackStatus = null;
      _recordingTarget = null;
      if (!_dirty && !_conflicted) {
        _message = null;
        _failed = false;
      }
    });
    unawaited(_syncWindowTitle(_pageTitle(page)));
    if (page == SettingsPage.general &&
        _has(PlatformCapability.appleTranslation)) {
      _checkLanguagePacks();
    }
    if (page == SettingsPage.toolbar) _loadSystemShortcuts();
  }

  Future<void> _openRepository() async {
    bool? opened;
    try {
      opened = await _channel.invokeMethod<bool>(MethodNames.openLink, {
        'url': ProjectLinks.repository,
      });
    } on PlatformException catch (_) {}
    if (opened == true || !mounted) return;
    setState(() {
      _message = '无法打开链接';
      _failed = true;
    });
  }

  Future<void> _syncWindowTitle(String title) async {
    try {
      await _channel.invokeMethod<void>(MethodNames.setWindowTitle, {
        'title': title,
      });
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
  }

  Set<({int modifiers, int digit})> _systemShortcutSlots = const {};

  Future<void> _loadSystemShortcuts() async {
    final entries =
        await _channel.invokeListMethod<Map<Object?, Object?>>(
          MethodNames.systemShortcuts,
        ) ??
        const [];
    if (!mounted) return;
    setState(
      () => _systemShortcutSlots = {
        for (final entry in entries)
          ?ToolbarGrid.slotOf(
            entry['key']! as String,
            ShortcutModifiers.parse(entry['modifiers']! as List),
          ),
      },
    );
  }

  Future<void> _checkLanguagePacks() async {
    String status;
    try {
      status =
          await _channel.invokeMethod<String>(
            MethodNames.checkSystemTranslation,
          ) ??
          '无法检查语言包状态';
    } on PlatformException catch (error) {
      status = error.message ?? '无法检查语言包状态';
    } on MissingPluginException {
      status = '无法检查语言包状态';
    }
    if (mounted) setState(() => _languagePackStatus = status);
  }

  bool _inputLanguages = false;

  void _showInputLanguages(bool value) =>
      setState(() => _inputLanguages = value);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (call.method == MethodNames.refreshSettings) await _load();
    });
    _load();
    if (_has(PlatformCapability.appleTranslation)) _checkLanguagePacks();
    if (_has(PlatformCapability.screenshot)) {
      _channel.invokeMethod<String>(MethodNames.stickerDirectory).then((path) {
        if (mounted) setState(() => _stickerDirectory = path);
      });
    }
  }

  String? _stickerDirectory;

  Future<void> _addSticker() async {
    final picked = await _channel.invokeMapMethod<String, Object?>(
      MethodNames.importStickerImage,
    );
    if (picked == null || !mounted) return;
    final bytes = picked['bytes'] as Uint8List;
    final size = await showDialog<(double, double)>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StickerUploadDialog(
        bytes: bytes,
        pixelWidth: picked['width'] as int,
        pixelHeight: picked['height'] as int,
      ),
    );
    if (size == null || !mounted) return;
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    await _channel.invokeMethod<String>(MethodNames.saveSticker, {
      'id': id,
      'bytes': bytes,
    });
    if (!mounted) return;
    _edit(
      () => _settings!.stickers.add(
        StickerEntry(id: id, width: size.$1, height: size.$2),
      ),
    );
  }

  void _removeSticker(StickerEntry sticker) {
    _edit(
      () => _settings!.stickers.removeWhere((item) => item.id == sticker.id),
    );
    unawaited(
      _channel.invokeMethod<void>(MethodNames.deleteSticker, {
        'id': sticker.id,
      }),
    );
  }

  Future<void> _confirmRemoveSticker(StickerEntry sticker) async {
    final confirmed = await NativeGlassDialog.confirm(
      context: context,
      title: '删除贴纸',
      message: '确定删除这张贴纸吗？本地贴纸文件将被永久移除，且无法撤销。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    _removeSticker(sticker);
  }

  @override
  void dispose() {
    _gifMaximumWidth.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _refreshStatus();
    if (_page == SettingsPage.general &&
        _has(PlatformCapability.appleTranslation)) {
      _checkLanguagePacks();
    }
  }

  Future<void> _refreshStatus() async {
    final status = await _channel.invokeMapMethod<Object?, Object?>(
      MethodNames.systemStatus,
    );
    if (mounted) setState(() => _status = status!);
  }

  Future<void> _refreshHistoryRecording() async {
    bool? historyRecording;
    bool? screenshotRecording;
    try {
      historyRecording = await _channel.invokeMethod<bool>(
        MethodNames.historyRecording,
      );
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
    try {
      screenshotRecording = await _channel.invokeMethod<bool>(
        MethodNames.screenshotHistoryRecording,
      );
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
    if (!mounted) return;
    setState(() {
      if (historyRecording != null) _historyRecording = historyRecording;
      if (screenshotRecording != null) {
        _screenshotHistoryRecording = screenshotRecording;
      }
    });
  }

  Future<void> _setHistoryRecording(bool enabled) async {
    setState(() {
      _savingHistoryRecording = true;
      _failed = false;
      _message = null;
    });
    try {
      await _channel.invokeMethod<void>(MethodNames.setHistoryRecording, {
        'enabled': enabled,
      });
      if (!mounted) return;
      setState(() => _historyRecording = enabled);
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _message = error.message ?? '无法保存记录设置';
        _failed = true;
      });
    } finally {
      if (mounted) setState(() => _savingHistoryRecording = false);
    }
  }

  Future<void> _setScreenshotHistoryRecording(bool enabled) async {
    setState(() {
      _savingScreenshotHistoryRecording = true;
      _failed = false;
      _message = null;
    });
    try {
      await _channel.invokeMethod<void>(
        MethodNames.setScreenshotHistoryRecording,
        {'enabled': enabled},
      );
      if (!mounted) return;
      setState(() => _screenshotHistoryRecording = enabled);
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _message = error.message ?? '无法保存记录设置';
        _failed = true;
      });
    } finally {
      if (mounted) setState(() => _savingScreenshotHistoryRecording = false);
    }
  }

  Future<void> _fontRequest(String method, String set) async {
    try {
      await _channel.invokeMethod<Object?>(method, set);
      await _load();
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _message = error.message;
          _failed = true;
        });
      }
    }
  }

  Future<void> _load() async {
    try {
      final map = (await _channel.invokeMapMethod<Object?, Object?>(
        MethodNames.getSettings,
      ))!;
      await _refreshStatus();
      await _refreshHistoryRecording();
      if (!mounted) return;
      if ((map['revision'] as int) < _revision) return;
      if (_dirty) {
        if (map['revision'] != _revision) {
          setState(() {
            _conflicted = true;
            _failed = true;
            _message = '设置已在菜单中更新。重新加载将放弃当前未保存的编辑。';
          });
        }
        return;
      }
      setState(() {
        _revision = map['revision'] as int;
        _conflicted = false;
        _settings = AppSettings.fromMap(map);
        _gifMaximumWidth.text = _settings!.gifMaximumWidth?.toString() ?? '';
        _credentialIds = Set<String>.from(
          map[MethodNames.credentialIds] as List? ?? [],
        );
        _credentials.clear();
        _message = map['error'] as String?;
        _failed = _message != null;
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _message = error.message;
          _failed = true;
        });
      }
    }
  }

  Future<void> _previewAppearance(Map<String, Object>? fields) =>
      _channel.invokeMethod<void>(MethodNames.previewAppearance, fields);

  Future<bool> _save() async {
    if (_saving) return _saveCompletion!.future;
    if (!_dirty || _conflicted || _adjustingOpacity) {
      return !_dirty && !_conflicted;
    }
    final completion = Completer<bool>();
    _saveCompletion = completion;
    setState(() {
      _saving = true;
      _failed = false;
      _message = null;
    });
    try {
      while (_dirty && !_conflicted && !_adjustingOpacity) {
        _settings!.validate();
        if (_has(PlatformCapability.screenshot)) {
          _settings!.validateToolbarSlots();
        }
        final generation = _editGeneration;
        final preferences = AppSettings.fromMap(_settings!.toMap()).toMap();
        final credentials = _credentials.map(
          (id, value) => MapEntry(
            id,
            value == null ? null : Map<String, String>.from(value),
          ),
        );
        final saved = (await _channel.invokeMapMethod<Object?, Object?>(
          MethodNames.saveSettings,
          {...preferences, 'revision': _revision, 'credentials': credentials},
        ))!;
        if (!mounted) return false;
        setState(() {
          _revision = saved['revision'] as int;
          _credentialIds = Set<String>.from(
            saved[MethodNames.credentialIds] as List? ?? [],
          );
          for (final entry in credentials.entries) {
            if (_credentials.containsKey(entry.key) &&
                mapEquals(_credentials[entry.key], entry.value)) {
              _credentials.remove(entry.key);
            }
          }
          if (generation == _editGeneration) {
            _settings = AppSettings.fromMap(saved);
            _dirty = false;
          }
          if (!_conflicted) {
            _message = null;
          }
        });
        await _refreshStatus();
      }
    } catch (error) {
      if (!mounted) return false;
      unawaited(_previewAppearance(null));
      setState(() {
        if (error is PlatformException &&
            error.code == ErrorCodes.settingsConflict) {
          _conflicted = true;
        }
        _message = switch (error) {
          PlatformException(:final message) => message,
          FormatException(:final message) => message,
          _ => '自动保存失败，请重试。',
        };
        _failed = true;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
      completion.complete(!_dirty && !_conflicted);
    }
    return !_dirty && !_conflicted;
  }

  Future<void> _recordShortcut(
    String target,
    void Function(AppSettings settings, Shortcut? shortcut) apply,
  ) async {
    if (_recordingTarget != null) return;
    setState(() => _recordingTarget = target);
    try {
      final key = await _channel.invokeMapMethod<Object?, Object?>(
        MethodNames.recordShortcut,
      );
      if (!mounted || key == null || _recordingTarget != target) return;
      _edit(() => apply(_settings!, ShortcutKeys.parse(key)!));
    } on PlatformException catch (error) {
      if (mounted && _recordingTarget == target) {
        setState(() {
          _message = error.message;
          _failed = true;
        });
      }
    } finally {
      if (mounted && _recordingTarget == target) {
        setState(() => _recordingTarget = null);
      }
    }
  }

  Future<void> _addExclusion() async {
    final app = await _channel.invokeMapMethod<String, String>(
      MethodNames.chooseExcludedApp,
    );
    if (app == null || !mounted) return;
    _edit(() => _settings!.excludedApps[app['id']!] = app['name']!);
  }

  Future<void> _chooseScreenshotDirectory() async {
    final path = await _channel.invokeMethod<String>(
      MethodNames.chooseScreenshotDirectory,
    );
    if (!mounted || path == null) return;
    _edit(() => _settings!.screenshotSaveDirectory = path);
  }

  Future<void> _requestScreenAccess() async {
    try {
      final status = await _channel.invokeMapMethod<Object?, Object?>(
        MethodNames.requestScreenAccess,
      );
      if (!mounted || status == null) return;
      setState(() {
        _status = {..._status, ...status};
        _message = status['screenAccess'] == true
            ? '已获得屏幕录制权限。'
            : '请在系统设置中允许 TranSnap 的屏幕录制。';
        _failed = status['screenAccess'] != true;
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _message = error.message;
          _failed = true;
        });
      }
    }
  }

  void _edit(VoidCallback change, {bool submit = true}) {
    setState(() {
      change();
      _editGeneration += 1;
      _dirty = true;
    });
    if (submit) _save();
  }

  Future<void> _confirmDeleteService(ServiceConfig service) async {
    final confirmed = await NativeGlassDialog.confirm(
      context: context,
      title: '删除翻译服务',
      message:
          '确定删除“${service.displayName}”吗？关联的${ServiceConfig.credentialStore}凭据将一并清除，且无法撤销。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    _edit(() {
      _settings!.services.remove(service);
      _credentials[service.id] = null;
      if (_settings!.defaultServiceId == service.id) {
        _settings!.defaultServiceId = ServiceConfig.builtins(
          widget.capabilities,
        ).keys.first;
      }
    });
  }

  Future<void> _editService([ServiceConfig? config]) async {
    final draft =
        await showDialog<
          ({ServiceConfig config, Map<String, String> credentials})
        >(
          context: context,
          barrierDismissible: false,
          builder: (_) => ServiceEditor(
            config: config,
            credentials: _credentials[config?.id] ?? const {},
            hasCredentials: _credentialIds.contains(config?.id),
          ),
        );
    if (draft == null || !mounted) return;
    _edit(() {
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
  }

  Future<void> _manageGlossary() => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => GlossaryManager(
      glossary: _settings!.glossary,
      defaultLanguage: _settings!.primaryLanguage,
      channel: _channel,
      onImport: _importGlossary,
      onChanged: (entries) => _edit(
        () => _settings!.glossary
          ..clear()
          ..addAll(entries),
      ),
    ),
  );

  Future<void> _importGlossary(List<GlossaryEntry> entries) async {
    if (_saving) await _save();
    if (!mounted) return;
    final previous = [..._settings!.glossary];
    final wasDirty = _dirty;
    _edit(
      () => _settings!.glossary
        ..clear()
        ..addAll(entries),
      submit: false,
    );
    if (!await _save()) {
      if (!mounted) return;
      setState(() {
        _settings!.glossary
          ..clear()
          ..addAll(previous);
        _dirty = wasDirty;
      });
      throw FormatException(
        _conflicted ? '设置已在其他窗口修改，请关闭设置窗口后重新打开再导入。' : _message ?? '导入保存失败，请重试。',
      );
    }
  }

  Future<void> _editPrompts() async {
    final saved =
        await showDialog<
          ({Map<TextMode, String> prompts, Map<TextMode, bool> thinking})
        >(
          context: context,
          barrierDismissible: false,
          builder: (_) => PromptEditor(
            prompts: _settings!.prompts,
            thinking: _settings!.thinking,
          ),
        );
    if (saved == null || !mounted) return;
    _edit(() {
      _settings!.prompts.addAll(saved.prompts);
      _settings!.thinking.addAll(saved.thinking);
    });
  }

  List<Widget> _shortcutBlock({
    required String title,
    required Shortcut? shortcut,
    required void Function(AppSettings, Shortcut?) apply,
    Widget? leading,
  }) {
    final isThisRecording = _recordingTarget == title;
    return [
      NativeGlassSettingRow(
        title: title,
        leading: leading,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            NativeGlassSurface(
              material: true,
              busy: isThisRecording,
              child: OutlinedButton(
                key: ValueKey(title),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(
                    GlassMetrics.shortcutButtonMinWidth,
                    GlassMetrics.buttonHeight,
                  ),
                ),
                onPressed: _recordingTarget != null
                    ? null
                    : () => _recordShortcut(title, apply),
                child: NativeGlassIconLabel(
                  icon: LucideIcons.keyboard,
                  label: isThisRecording
                      ? const Text('请按下组合键，Esc 取消…')
                      : shortcut == null
                      ? Text(
                          '未设置',
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        )
                      : NativeGlassKeycaps(tokens: shortcutTokens(shortcut)),
                ),
              ),
            ),
            if (!_has(PlatformCapability.defaultShortcuts)) ...[
              const SizedBox(width: GlassMetrics.space8),
              Visibility(
                visible: shortcut != null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: NativeGlassSurface(
                  material: true,
                  child: TextButton(
                    key: ValueKey('清除$title'),
                    onPressed: _recordingTarget != null
                        ? null
                        : () => _edit(() => apply(_settings!, null)),
                    child: Semantics(
                      label: '清除$title',
                      excludeSemantics: true,
                      child: const Text('清除'),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    if (settings == null) {
      return Scaffold(
        body: Center(
          child: _message == null
              ? const CircularProgressIndicator()
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: NativeGlassBanner(
                    message: _message!,
                    actionLabel: '重新加载',
                    onAction: _load,
                  ),
                ),
        ),
      );
    }
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NativeGlassSidebar<SettingsPage>(
            key: const ValueKey('settings-sidebar'),
            value: _page,
            sections: _sidebarSections,
            topPadding: GlassMetrics.sidebarTopInset,
            onChanged: _openPage,
            footer: (
              label: '在 GitHub 点星',
              icon: LucideIcons.star,
              onPressed: _openRepository,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WindowDragArea(
                  channel: _channel,
                  child: const SizedBox(height: GlassMetrics.titlebarHeight),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    GlassMetrics.pagePadding,
                    GlassMetrics.space8,
                    GlassMetrics.pagePadding,
                    GlassMetrics.space16,
                  ),
                  child: SizedBox(
                    height: GlassMetrics.buttonHeight,
                    child: Row(
                      children: [
                        Expanded(child: GlassText.pageTitle(_pageTitle(_page))),
                        ?_pageAction(_page),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      GlassMetrics.pagePadding,
                      0,
                      GlassMetrics.pagePadding,
                      GlassMetrics.pagePadding,
                    ),
                    children: [
                      _SubpageReveal(
                        key: ValueKey(_page),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...switch (_page) {
                              SettingsPage.general => _generalPage(settings),
                              SettingsPage.personalization =>
                                _personalizationPage(settings),
                              SettingsPage.languages => _languagesPage(
                                settings,
                              ),
                              SettingsPage.services => _servicesPage(settings),
                              SettingsPage.shortcuts => _shortcutsPage(
                                settings,
                              ),
                              SettingsPage.exclusions => _exclusionsPage(
                                settings,
                              ),
                              SettingsPage.screenshotSave =>
                                _screenshotSavePage(settings),
                              SettingsPage.recording => _recordingPage(
                                settings,
                              ),
                              SettingsPage.screenshotActions =>
                                _screenshotActionsPage(settings),
                              SettingsPage.stickers => _stickersPage(settings),
                              SettingsPage.toolbar => _toolbarPage(settings),
                              SettingsPage.mcp => [
                                McpSettingsPage(
                                  controlEnabled: settings.mcpControlEnabled,
                                  onControlChanged: (v) => _edit(
                                    () => settings.mcpControlEnabled = v,
                                  ),
                                  channel: _channel,
                                  createService: widget.createMcpService,
                                ),
                              ],
                            },
                            if (_conflicted ||
                                (_failed && _dirty) ||
                                (_message != null && !_saving)) ...[
                              const SizedBox(height: GlassMetrics.space16),
                              NativeGlassBanner(
                                message:
                                    _message ??
                                    (_conflicted
                                        ? '设置已在其他位置更新，请重新加载。'
                                        : '自动保存失败，请重试。'),
                                tone: _conflicted
                                    ? NativeGlassBannerTone.warning
                                    : _failed
                                    ? NativeGlassBannerTone.error
                                    : NativeGlassBannerTone.info,
                                actionLabel: _conflicted
                                    ? '重新加载设置'
                                    : (_failed && _dirty)
                                    ? '重试自动保存'
                                    : null,
                                onAction: _conflicted
                                    ? () {
                                        _dirty = false;
                                        _load();
                                      }
                                    : _save,
                              ),
                            ],
                          ],
                        ),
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

class _SubpageReveal extends StatelessWidget {
  const _SubpageReveal({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return child;
    return SingleMotionBuilder(
      from: 0.0,
      value: 1.0,
      motion: AppMotion.bouncy(context),
      child: child,
      builder: (context, progress, target) {
        final clamped = progress.clamp(0.0, 1.0);
        return Opacity(
          opacity: clamped,
          child: Transform.translate(
            offset: Offset(0, 8 * (1 - progress)),
            child: target,
          ),
        );
      },
    );
  }
}
