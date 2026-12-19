import 'dart:io';

import '../common/widgets/icon/line_icon.dart';
import '../common/constants/project_links.dart';
import '../common/constants/style/app_colors.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/constants/translation/system_translation.dart';
import '../common/constants/style/drawing_metrics.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/protocol/shortcut_keys.dart';
import 'personalization/personalization_section.dart';
import '../common/constants/protocol/channel_names.dart';
import '../common/constants/screenshot/screenshot_enums.dart';

import 'package:material_ui/material_ui.dart';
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
import '../common/preferences/speech_preferences.dart';
import '../common/constants/speech.dart';
import '../common/utils/date_text.dart';
import '../history/recordings/meeting.dart';
import 'personalization/font_set_picker.dart';
import 'recording/click_effect_player.dart';
import 'translation/prompt_editor.dart';
import 'screenshot/sticker_upload_dialog.dart';
import '../common/preferences/stickers.dart';
import 'translation/glossary_editor.dart';
import 'mcp/mcp_platforms.dart';
import 'mcp/mcp_settings_page.dart';
import '../common/preferences/service_config.dart';
import 'screenshot/screenshot_toolbar_editor.dart';
import 'settings_session.dart';
import 'translation/service_editor.dart';

part 'general/general_page.dart';
part 'about_page.dart';
part 'speech/speech_pages.dart';
part 'personalization/personalization_page.dart';
part 'translation/translation_pages.dart';
part 'screenshot/screenshot_pages.dart';
part 'recording/recording_page.dart';

class SettingsApp extends StatelessWidget {
  const SettingsApp({
    super.key,
    required this.capabilities,
    this.windowState,
    this.createMcpService = McpPlatformsCard.defaultService,
    this.extraSidebarFooters = const [],
  });

  final Set<PlatformCapability> capabilities;
  final Map<String, Object?>? windowState;
  final McpPlatformService Function(String helperPath) createMcpService;
  final List<NativeGlassSidebarFooter> extraSidebarFooters;

  static String generalTitle(Set<PlatformCapability> capabilities) =>
      capabilities.contains(PlatformCapability.permissions) ? '权限与启动' : '启动';

  @override
  Widget build(BuildContext context) => NativeGlassApp(
    title: generalTitle(capabilities),
    home: NativeGlassWindowPage(
      glass: true,
      child: _SettingsPage(
        capabilities: capabilities,
        windowState: windowState,
        createMcpService: createMcpService,
        extraSidebarFooters: extraSidebarFooters,
      ),
    ),
  );
}

class _SettingsPage extends StatefulWidget {
  const _SettingsPage({
    required this.capabilities,
    required this.windowState,
    required this.createMcpService,
    required this.extraSidebarFooters,
  });

  final Set<PlatformCapability> capabilities;
  final Map<String, Object?>? windowState;
  final McpPlatformService Function(String helperPath) createMcpService;
  final List<NativeGlassSidebarFooter> extraSidebarFooters;
  @override
  State<_SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<_SettingsPage>
    with WidgetsBindingObserver {
  final _gifMaximumWidth = TextEditingController();
  late final ScrollController _contentScroll;
  late final SettingsSession _session;
  final _selectedRow = GlobalKey();
  SettingsPage? _visiblePage;
  String? _mcpHelperPath;

  bool _has(PlatformCapability capability) => _session.has(capability);

  late final List<NativeGlassSidebarSection<SettingsPage>> _sidebarSections = [
    (
      title: '翻译',
      icon: LucideIcons.languages,
      value: null,
      children: {
        SettingsPage.languages: '语言与服务',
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
    if (_has(PlatformCapability.speech))
      (
        title: '语音',
        icon: LucideIcons.mic,
        value: null,
        children: {
          SettingsPage.speechRecognition: '识别',
          SettingsPage.captions: '实时字幕',
          SettingsPage.meetings: '录音',
        },
      ),
    (
      title: '通用',
      icon: LucideIcons.sliders,
      value: null,
      children: {
        SettingsPage.general: SettingsApp.generalTitle(widget.capabilities),
        SettingsPage.personalization: '个性化',
        SettingsPage.services: '服务列表',
        if (_has(PlatformCapability.mcp)) SettingsPage.mcp: 'MCP',
        SettingsPage.about: '关于',
      },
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
    SettingsPage.mcp => McpCopyConfigButton(helperPath: _mcpHelperPath),
    SettingsPage.services => _addButton('添加服务', _editService),
    SettingsPage.exclusions => _addButton('添加应用', _session.addExclusion),
    SettingsPage.stickers => _addButton('添加图片', _addSticker),
    _ => null,
  };

  Widget _addButton(String label, VoidCallback onPressed) => GlassButton.text(
    onPressed: onPressed,
    child: NativeGlassIconLabel(icon: LucideIcons.plus, label: Text(label)),
  );

  void _openPage(SettingsPage page) {
    if (page != SettingsPage.mcp) _mcpHelperPath = null;
    _session.openPage(page, _pageTitle(page));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = widget.windowState;
    _contentScroll = ScrollController(
      initialScrollOffset: state?['scrollOffset'] as double? ?? 0,
    );
    _session = SettingsSession(
      channel: const MethodChannel(ChannelNames.settings),
      capabilities: widget.capabilities,
      gifMaximumWidth: _gifMaximumWidth,
      onUnhandledCall: (call) async {
        if (call.method == MethodNames.showSpeechSettings &&
            _has(PlatformCapability.speech)) {
          _openPage(SettingsPage.speechRecognition);
          if (_contentScroll.hasClients) _contentScroll.jumpTo(0);
        }
        if (call.method == MethodNames.showAbout) {
          _openPage(SettingsPage.about);
          if (_contentScroll.hasClients) _contentScroll.jumpTo(0);
        }
      },
      windowScrollOffset: () {
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return null;
        return _contentScroll.hasClients ? _contentScroll.offset : 0;
      },
    );
    if (state != null) {
      _session.showInputLanguages(state['inputLanguages'] as bool);
      final page = SettingsPage.values.byName(state['page'] as String);
      if (page != SettingsPage.general) _openPage(page);
    }
    _session.addListener(_rebuild);
  }

  void _rebuild() {
    if (!mounted) return;
    if (_session.settings != null && _visiblePage != _session.page) {
      _visiblePage = _session.page;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _selectedRow.currentContext?.findRenderObject()?.showOnScreen();
      });
    }
    setState(() {});
  }

  Future<void> _addSticker() async {
    final picked = await _session.pickStickerImage();
    if (picked == null || !mounted) return;
    final size = await NativeGlassDialog.show<(double, double)>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StickerUploadDialog(
        bytes: picked.bytes,
        pixelWidth: picked.width,
        pixelHeight: picked.height,
      ),
    );
    if (size == null || !mounted) return;
    await _session.addSticker(picked.bytes, size);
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
    _session.removeSticker(sticker);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session
      ..removeListener(_rebuild)
      ..dispose();
    _gifMaximumWidth.dispose();
    _contentScroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _session.resumed();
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
    _session.deleteService(service);
  }

  Future<void> _editService([ServiceConfig? config]) async {
    final draft = await NativeGlassDialog.show<ServiceDraft>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ServiceEditor(
        config: config,
        credentials: _session.draftCredentials(config?.id),
        hasCredentials: _session.hasCredentials(config?.id),
      ),
    );
    if (draft == null || !mounted) return;
    _session.saveService(draft);
  }

  Future<void> _manageGlossary() => NativeGlassDialog.show<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => GlossaryManager(
      glossary: _session.settings!.glossary,
      defaultLanguage: _session.settings!.primaryLanguage,
      channel: _session.channel,
      onImport: _session.importGlossary,
      onChanged: _session.replaceGlossary,
    ),
  );

  Future<void> _editPrompts() async {
    final settings = _session.settings!;
    final saved = await NativeGlassDialog.show<PromptDraft>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          PromptEditor(prompts: settings.prompts, thinking: settings.thinking),
    );
    if (saved == null || !mounted) return;
    _session.savePrompts(saved);
  }

  List<Widget> _shortcutBlock({
    required String title,
    required Shortcut? shortcut,
    required void Function(AppSettings, Shortcut?) apply,
    Widget? leading,
    bool optional = false,
  }) => [
    ShortcutRecordRow(
      title: title,
      shortcut: shortcut,
      isRecording: _session.recordingTarget == title,
      disabled: _session.recordingTarget != null,
      onRecord: () => _session.recordShortcut(title, apply),
      leading: leading,
      trailing: !optional && _has(PlatformCapability.defaultShortcuts)
          ? null
          : Visibility(
              visible: shortcut != null,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: GlassButton.text(
                buttonKey: ValueKey('清除$title'),
                onPressed: _session.recordingTarget != null
                    ? null
                    : () => _session.clearShortcut(apply),
                child: Semantics(
                  label: '清除$title',
                  excludeSemantics: true,
                  child: const Text('清除'),
                ),
              ),
            ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final settings = _session.settings;
    if (settings == null) {
      return Scaffold(
        body: Center(
          child: _session.autosave.message == null
              ? const CircularProgressIndicator()
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: NativeGlassBanner(
                    message: _session.autosave.message!,
                    actionLabel: '重新加载',
                    onAction: _session.load,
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
            selectedRowKey: _selectedRow,
            value: _session.page,
            sections: _sidebarSections,
            topPadding: GlassMetrics.sidebarTopInset,
            onChanged: _openPage,
            footers: [
              ...widget.extraSidebarFooters,
              (
                label: '在 GitHub 点星',
                icon: LucideIcons.star,
                onPressed: () => _session.openLink(ProjectLinks.repository),
              ),
            ],
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WindowDragArea(
                  channel: _session.channel,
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
                        Expanded(
                          child: GlassText.pageTitle(_pageTitle(_session.page)),
                        ),
                        ?_pageAction(_session.page),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: _contentScroll,
                    padding: const EdgeInsets.fromLTRB(
                      GlassMetrics.pagePadding,
                      0,
                      GlassMetrics.pagePadding,
                      GlassMetrics.pagePadding,
                    ),
                    children: [
                      _SubpageReveal(
                        key: ValueKey(_session.page),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...switch (_session.page) {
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
                              SettingsPage.speechRecognition =>
                                _recognitionPage(settings),
                              SettingsPage.captions => _captionsPage(settings),
                              SettingsPage.meetings => _meetingsPage(settings),
                              SettingsPage.about => _aboutPage(settings),
                              SettingsPage.mcp => [
                                McpSettingsPage(
                                  previewFrameRate:
                                      settings.mcpPreviewFrameRate,
                                  onPreviewFrameRateChanged: (rate) =>
                                      _session.edit(
                                        () =>
                                            settings.mcpPreviewFrameRate = rate,
                                      ),
                                  controlMode: settings.mcpControlMode,
                                  onControlModeChanged: (mode) => _session.edit(
                                    () => settings.mcpControlMode = mode,
                                  ),
                                  channel: _session.channel,
                                  createService: widget.createMcpService,
                                  onHelperPathChanged: (path) {
                                    if (_session.page == SettingsPage.mcp) {
                                      setState(() => _mcpHelperPath = path);
                                    }
                                  },
                                ),
                              ],
                            },
                            if (_session.autosave.showsBanner) ...[
                              const SizedBox(height: GlassMetrics.space16),
                              NativeGlassBanner(
                                message:
                                    _session.autosave.message ??
                                    (_session.autosave.conflicted
                                        ? '设置已在其他位置更新，请重新加载。'
                                        : '自动保存失败，请重试。'),
                                tone: _session.autosave.conflicted
                                    ? NativeGlassBannerTone.warning
                                    : _session.autosave.failed
                                    ? NativeGlassBannerTone.error
                                    : NativeGlassBannerTone.info,
                                actionLabel: _session.autosave.conflicted
                                    ? '重新加载设置'
                                    : _session.autosave.retryable
                                    ? '重试自动保存'
                                    : null,
                                onAction: _session.autosave.conflicted
                                    ? _session.reloadDiscardingEdits
                                    : _session.save,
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
