import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/protocol/shortcut_keys.dart';
import '../common/constants/screenshot/screenshot_actions.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/constants/translation/system_translation.dart';
import '../common/preferences/app_settings.dart';
import '../common/preferences/language_direction.dart';
import '../common/preferences/service_config.dart';
import '../common/utils/shortcut_tokens.dart';
import '../common/widgets/glass/native_glass.dart';
import '../common/widgets/icon/line_icon.dart';
import '../common/widgets/motion/app_motion.dart';
import '../common/widgets/window/window_drag_area.dart';
import '../settings/mcp/mcp_platforms.dart';
import '../settings/mcp/mcp_settings_page.dart';
import '../settings/personalization/personalization_section.dart';
import '../settings/screenshot/screenshot_toolbar_editor.dart';
import '../settings/settings_session.dart';
import 'tutorial_constants.dart';
import 'tutorial_motion.dart';

part 'tutorial_steps.dart';

enum _SelectionGuideStage { select, trigger, done }

class TutorialApp extends StatelessWidget {
  const TutorialApp({
    super.key,
    required this.capabilities,
    this.channel = const MethodChannel(ChannelNames.settings),
    this.createMcpService = McpPlatformsCard.defaultService,
  });

  final Set<PlatformCapability> capabilities;
  final MethodChannel channel;
  final McpPlatformService Function(String helperPath) createMcpService;

  @override
  Widget build(BuildContext context) => NativeGlassApp(
    title: '使用教程',
    home: NativeGlassWindowPage(
      child: _TutorialPage(
        capabilities: capabilities,
        channel: channel,
        createMcpService: createMcpService,
      ),
    ),
  );
}

class _TutorialPage extends StatefulWidget {
  const _TutorialPage({
    required this.capabilities,
    required this.channel,
    required this.createMcpService,
  });

  final Set<PlatformCapability> capabilities;
  final MethodChannel channel;
  final McpPlatformService Function(String helperPath) createMcpService;

  @override
  State<_TutorialPage> createState() => _TutorialPageState();
}

class _TutorialPageState extends State<_TutorialPage>
    with WidgetsBindingObserver {
  final _gifUnused = TextEditingController();
  final _inputResultController = TextEditingController();
  late final SettingsSession _session;

  TutorialStep _step = TutorialStep.values.first;
  bool _sameLangConfirmed = false;
  _SelectionGuideStage _inputStage = _SelectionGuideStage.select;
  _SelectionGuideStage _selectionStage = _SelectionGuideStage.select;
  bool _translatingInput = false;
  bool _ocrCompleted = false;
  bool _liveCompleted = false;
  String? _stepError;
  String? _mcpHelperPath;

  bool _has(PlatformCapability capability) => _session.has(capability);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = SettingsSession(
      channel: widget.channel,
      capabilities: widget.capabilities,
      gifMaximumWidth: _gifUnused,
      onUnhandledCall: _handleExtraCall,
    )..addListener(_rebuild);
    unawaited(_syncHostStep());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _session.resumed();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void dispose() {
    unawaited(
      _session.channel.invokeMethod<void>(TutorialMethods.setTutorialStep, {
        'step': null,
      }),
    );
    WidgetsBinding.instance.removeObserver(this);
    _session
      ..removeListener(_rebuild)
      ..dispose();
    _gifUnused.dispose();
    _inputResultController.dispose();
    super.dispose();
  }

  Future<void> _handleExtraCall(MethodCall call) async {
    if (call.method != TutorialMethods.tutorialEvent) return;
    await _onTutorialEvent(Map<Object?, Object?>.from(call.arguments as Map));
  }

  Future<void> _syncHostStep() async {
    try {
      await _session.channel.invokeMethod<void>(
        TutorialMethods.setTutorialStep,
        {'step': _step.usesHost ? _step.name : null},
      );
    } on MissingPluginException catch (_) {
      return;
    } on PlatformException catch (_) {
      return;
    }
  }

  void _goToStep(TutorialStep next) {
    setState(() {
      _step = next;
      _mcpHelperPath = null;
      _stepError = null;
      if (next == TutorialStep.input) {
        _sameLangConfirmed = false;
        _inputStage = _SelectionGuideStage.select;
        _inputResultController.clear();
      } else if (next == TutorialStep.selection) {
        _selectionStage = _SelectionGuideStage.select;
      }
    });
    if (next == TutorialStep.toolbar) {
      unawaited(_session.loadSystemShortcuts());
    }
    unawaited(_syncHostStep());
  }

  String _inputSampleText() =>
      switch (LanguageDirection.normalize(_session.systemLanguage)) {
        'zh-CN' => '欢迎使用',
        'zh-TW' => '歡迎使用',
        _ => 'Welcome',
      };

  String _selectionSampleText(AppSettings settings) =>
      LanguageDirection.normalize(settings.primaryLanguage) == 'en'
      ? '欢迎您的使用'
      : 'Welcome to TranSnap';

  Future<void> _onTutorialEvent(Map<Object?, Object?> event) async {
    if (!mounted) return;
    final type = event['type'] as String?;
    switch (type) {
      case 'inputHotkey':
        if (_step != TutorialStep.input || _translatingInput) return;
        await _executeInputTutorial();
      case 'selectionHotkey':
        if (_step != TutorialStep.selection) return;
        await _executeSelectionTutorial();
      case 'ocrCompleted':
      case 'ocrTranslateCompleted':
        if (_step == TutorialStep.ocr) setState(() => _ocrCompleted = true);
      case 'liveStarted':
        if (_step == TutorialStep.recording) {
          setState(() => _liveCompleted = true);
        }
    }
  }

  Future<void> _executeInputTutorial() async {
    final settings = _session.settings;
    if (settings == null || settings.inputShortcut == null) return;
    setState(() {
      _inputStage = _SelectionGuideStage.trigger;
      _translatingInput = true;
      _stepError = null;
    });
    try {
      final reply = await _session.channel.invokeMapMethod<Object?, Object?>(
        TutorialMethods.tutorialTranslate,
        {'text': _inputSampleText()},
      );
      if (!mounted) return;
      final translated = reply?['translatedText'] as String? ?? '';
      _inputResultController.text = translated;
      setState(() {
        _translatingInput = false;
        _inputStage = _SelectionGuideStage.done;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _translatingInput = false;
        _stepError = error.message ?? '输入翻译执行失败，请重试。';
      });
    }
  }

  Future<void> _executeSelectionTutorial() async {
    final settings = _session.settings;
    if (settings == null || settings.shortcut == null) return;
    setState(() {
      _selectionStage = _SelectionGuideStage.trigger;
      _stepError = null;
    });
    try {
      await _session.channel.invokeMethod<void>(
        TutorialMethods.tutorialShowSelectionCard,
        {'text': _selectionSampleText(settings)},
      );
      if (!mounted) return;
      setState(() => _selectionStage = _SelectionGuideStage.done);
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _stepError = error.message ?? '划词翻译触发失败，请重试。');
    }
  }

  void _restoreToolbarActions(AppSettings settings, List<String> ids) {
    final nextHidden = {...settings.screenshotToolbar.hidden}..removeAll(ids);
    _session.edit(
      () => settings.screenshotToolbar = settings.screenshotToolbar.copyWith(
        hidden: nextHidden,
      ),
    );
  }

  bool _canAdvance(AppSettings settings) => switch (_step) {
    TutorialStep.services ||
    TutorialStep.personalization ||
    TutorialStep.mcp => true,
    TutorialStep.input =>
      _inputStage == _SelectionGuideStage.done ||
          (LanguageDirection.normalize(settings.inputPrimaryLanguage) ==
                  LanguageDirection.normalize(_session.systemLanguage) &&
              _sameLangConfirmed),
    TutorialStep.selection => _selectionStage == _SelectionGuideStage.done,
    TutorialStep.toolbar => settings.screenshotShortcut != null,
    TutorialStep.ocr => _ocrCompleted,
    TutorialStep.recording => _liveCompleted,
  };

  Future<void> _finishAndClose() async {
    await _session.channel.invokeMethod<void>(TutorialMethods.finishTutorial);
    await _session.channel.invokeMethod<void>(TutorialMethods.closeTutorial);
  }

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

    final canNext = _canAdvance(settings);
    final isLast = _step == TutorialStep.values.last;
    final accentFill = NativeGlassTheme.accentFillOf(context);

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WindowDragArea(
            channel: _session.channel,
            child: const SizedBox(height: GlassMetrics.titlebarHeight),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassMetrics.pagePadding,
              GlassMetrics.space4,
              GlassMetrics.pagePadding,
              GlassMetrics.space12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: GlassText.pageTitle(_step.title)),
                    Text(
                      '第 ${_step.index + 1} / ${TutorialStep.values.length} 步',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: GlassMetrics.space8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
                  child: LinearProgressIndicator(
                    value: (_step.index + 1) / TutorialStep.values.length,
                    minHeight: 4,
                    valueColor: AlwaysStoppedAnimation<Color>(accentFill),
                  ),
                ),
              ],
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
                ..._buildCurrentStep(context, settings),
                if (_session.autosave.showsBanner) ...[
                  const SizedBox(height: GlassMetrics.space16),
                  NativeGlassBanner(
                    message: _session.autosave.message ?? '自动保存失败，请重试。',
                    tone: _session.autosave.failed
                        ? NativeGlassBannerTone.error
                        : NativeGlassBannerTone.info,
                    actionLabel: _session.autosave.retryable ? '重试自动保存' : null,
                    onAction: _session.save,
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassMetrics.pagePadding,
              GlassMetrics.space12,
              GlassMetrics.pagePadding,
              GlassMetrics.pagePadding,
            ),
            child: Row(
              children: [
                if (_step.index > 0) ...[
                  GlassButton.secondary(
                    onPressed: () =>
                        _goToStep(TutorialStep.values[_step.index - 1]),
                    child: const Text('上一步'),
                  ),
                  const SizedBox(width: GlassMetrics.actionGap),
                ],
                GlassButton.text(
                  onPressed: _finishAndClose,
                  child: Text(isLast ? '跳过此步' : '跳过教程'),
                ),
                const Spacer(),
                GlassButton.primary(
                  onPressed: canNext
                      ? (isLast
                            ? _finishAndClose
                            : () => _goToStep(
                                TutorialStep.values[_step.index + 1],
                              ))
                      : null,
                  child: Text(isLast ? '完成教程' : '下一步'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
