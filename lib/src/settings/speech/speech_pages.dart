part of '../settings_app.dart';

extension _SpeechPages on _SettingsPageState {
  Map _modelState(SpeechModel model) =>
      (_session.speechState['models'] as Map?)?[model.name] as Map? ?? const {};

  Widget _picker({
    required SpeechModel model,
    required String title,
    required String selected,
    required IconData icon,
    required String label,
    required String detail,
    required VoidCallback select,
    required DownloadChoice alternative,
    String? caption,
  }) {
    final state = _modelState(model);
    final installed = state['installed'] == true;
    final progress = state['progress'] as int?;
    final bytes = state['total'] as int? ?? 0;
    final status = progress != null
        ? '$progress%'
        : installed
        ? '已下载'
        : state['needsManifest'] == true
        ? '下载 约 165 MB'
        : bytes == 0
        ? '不可用'
        : '下载 约 ${(bytes / 1000000).round()} MB';
    final item = DownloadChoice(
      id: model.name,
      label: label,
      detail: detail,
      status: status,
      onSelect:
          progress != null || (bytes == 0 && state['needsManifest'] != true)
          ? null
          : installed
          ? select
          : () => _session.model(model, ModelAction.install),
      onUninstall: installed
          ? () => _session.model(model, ModelAction.uninstall)
          : null,
    );
    return DownloadPicker(
      id: model.name,
      title: title,
      icon: icon,
      caption: caption,
      value: selected,
      entries: model == SpeechModel.local
          ? [item, alternative]
          : [alternative, item],
      download: progress == null
          ? null
          : (
              label: label,
              received: (bytes * progress / 100).ceil(),
              total: bytes,
            ),
      onCancel: () => _session.model(model, ModelAction.cancel),
    );
  }

  List<Widget> _recognitionPage(AppSettings settings) {
    final speech = settings.speech;
    final capabilities = SpeechCapabilities(
      widget.capabilities,
      Map<String, String>.from(
        _session.speechState['languages'] as Map? ?? const {},
      ),
      hasOpenAI: settings.transcriptionService != null,
      localInstalled: _modelState(SpeechModel.local)['installed'] == true,
    );
    final languages = capabilities.languages(speech.engine);
    void select(SpeechEngine engine) => _session.edit(() {
      speech.engine = engine;
      if (speech.language != null) {
        speech.language = capabilities.language(engine, speech.language!);
      }
    });
    final caption = speech.engine == SpeechEngine.openAI
        ? '声音会上传到该服务'
        : capabilities.unavailable(speech.engine);
    final openAI = DownloadChoice(
      id: SpeechEngine.openAI.name,
      label: capabilities.label(SpeechEngine.openAI),
      detail: settings.transcriptionService == null
          ? SpeechDefaults.noOpenAI
          : '声音会上传到该服务',
      onSelect: settings.transcriptionService == null
          ? null
          : () => select(SpeechEngine.openAI),
    );
    return [
      NativeGlassGroup(
        children: [
          if (capabilities.windows)
            _picker(
              model: SpeechModel.local,
              title: '识别引擎',
              icon: LucideIcons.audioLines,
              selected: speech.engine.name,
              label: capabilities.label(SpeechEngine.local),
              detail: 'SenseVoice · 中英日韩粤',
              caption: caption,
              select: () => select(SpeechEngine.local),
              alternative: openAI,
            )
          else
            DownloadPicker(
              id: 'recognition',
              title: '识别引擎',
              icon: LucideIcons.audioLines,
              value: speech.engine.name,
              caption: caption,
              entries: [
                DownloadChoice(
                  id: SpeechEngine.system.name,
                  label: capabilities.label(SpeechEngine.system),
                  detail:
                      capabilities.unavailable(SpeechEngine.system) ?? '声音不出本机',
                  onSelect: capabilities.engines.contains(SpeechEngine.system)
                      ? () => select(SpeechEngine.system)
                      : null,
                ),
                openAI,
              ],
              onCancel: () {},
            ),
          NativeGlassDropdown<String>(
            label: '识别语言',
            leading: const NativeGlassRowIcon(icon: LucideIcons.languages),
            value: capabilities.language(
              speech.engine,
              settings.speechLanguage,
            ),
            items: languages,
            onChanged: languages.isEmpty
                ? null
                : (language) => _session.edit(() => speech.language = language),
          ),
          if (speech.engine == SpeechEngine.openAI)
            NativeGlassSettingRow(
              title: '转录模型',
              leading: const NativeGlassRowIcon(icon: LucideIcons.box),
              child: SizedBox(
                width: GlassMetrics.dropdownMaxWidth,
                child: NativeGlassInputBox(
                  child: TextFormField(
                    initialValue: speech.model,
                    decoration: const InputDecoration(
                      hintText: SpeechDefaults.model,
                    ),
                    onChanged: (text) =>
                        _session.edit(() => speech.model = text.trim()),
                  ),
                ),
              ),
            ),
        ],
      ),
    ];
  }

  List<Widget> _captionsPage(AppSettings settings) => [
    NativeGlassGroup(
      children: [
        ..._shortcutBlock(
          title: '实时字幕',
          leading: const NativeGlassRowIcon(icon: LucideIcons.captions),
          shortcut: settings.speech.captionShortcut,
          optional: true,
          apply: (candidate, key) => candidate.speech.captionShortcut = key,
        ),
        NativeGlassDropdown<SoundSource>(
          label: '默认声音来源',
          leading: const NativeGlassRowIcon(icon: LucideIcons.volume2),
          value: settings.speech.captionSource,
          items: {
            for (final source in [SoundSource.system, SoundSource.microphone])
              source: source.label,
          },
          onChanged: (source) =>
              _session.edit(() => settings.speech.captionSource = source),
        ),
        NativeGlassDropdown<CaptionMode>(
          label: '默认显示模式',
          leading: const NativeGlassRowIcon(icon: LucideIcons.rows2),
          value: settings.speech.captionMode,
          items: {for (final mode in CaptionMode.values) mode: mode.label},
          onChanged: (mode) =>
              _session.edit(() => settings.speech.captionMode = mode),
        ),
      ],
    ),
  ];

  Future<void> _summaryPrompt(AppSettings settings) async {
    final controller = TextEditingController(
      text: settings.speech.summaryPrompt,
    );
    final saved = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => NativeGlassDialog(
          title: const Text('总结提示词'),
          content: SingleChildScrollView(
            child: PromptField(
              controller: controller,
              label: '总结',
              fallback: SpeechDefaults.summaryPrompt,
              icon: LucideIcons.sparkles,
              onChanged: () => update(() {}),
            ),
          ),
          actions: [
            GlassButton.text(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            GlassButton.primary(
              onPressed: controller.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, controller.text),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (saved == null || !mounted) return;
    _session.edit(() => _session.settings!.speech.summaryPrompt = saved);
  }

  List<Widget> _meetingsPage(AppSettings settings) {
    final speech = settings.speech;
    final service = settings.summaryService;
    final state = _session.speechState;
    final model = _modelState(SpeechModel.diarization);
    final engine =
        model['engine'] as String? ??
        (_has(PlatformCapability.fluidAudio) ? 'FluidAudio' : 'sherpa-onnx');
    return [
      NativeGlassGroup(
        children: [
          ..._shortcutBlock(
            title: '开始/停止录音',
            leading: const NativeGlassRowIcon(icon: LucideIcons.mic),
            shortcut: speech.meetingShortcut,
            optional: true,
            apply: (candidate, key) => candidate.speech.meetingShortcut = key,
          ),
          NativeGlassDropdown<MeetingSource>(
            label: '默认录音来源',
            leading: const NativeGlassRowIcon(icon: LucideIcons.volume2),
            value: speech.meetingSource,
            items: {for (final item in MeetingSource.values) item: item.label},
            onChanged: (source) =>
                _session.edit(() => speech.meetingSource = source),
          ),
          NativeGlassSwitchTile(
            title: '录音后自动转文字',
            leading: const NativeGlassRowIcon(icon: LucideIcons.fileText),
            value: speech.autoTranscribe,
            onChanged: (value) =>
                _session.edit(() => speech.autoTranscribe = value),
          ),
          NativeGlassSwitchTile(
            title: '转写完成后自动总结',
            leading: const NativeGlassRowIcon(icon: LucideIcons.sparkles),
            value: speech.autoSummary,
            subtitle: service == null
                ? SpeechDefaults.noModel
                : '转写文字会发送给所选模型服务',
            onChanged: service == null && !speech.autoSummary
                ? null
                : (value) => _session.edit(() => speech.autoSummary = value),
          ),
          NativeGlassDropdown<String>(
            label: '总结服务',
            leading: const NativeGlassRowIcon(icon: LucideIcons.bot),
            value: service?.id ?? '',
            items: {
              if (service == null) '': '未配置',
              for (final entry in settings.services.where(
                (item) => item.isModel,
              ))
                entry.id: entry.displayName,
            },
            onChanged: service == null
                ? null
                : (id) => _session.edit(() => speech.summaryServiceId = id),
          ),
          NativeGlassSettingRow(
            title: '总结提示词',
            leading: const NativeGlassRowIcon(icon: LucideIcons.messageSquare),
            child: GlassButton.text(
              onPressed: () => _summaryPrompt(settings),
              child: const Text('编辑提示词'),
            ),
          ),
          if (_has(PlatformCapability.fluidAudio) ||
              _has(PlatformCapability.sherpaOnnx))
            _picker(
              model: SpeechModel.diarization,
              title: '说话人区分',
              icon: LucideIcons.users,
              label: engine,
              detail: '本机声纹区分',
              caption: '录音结束后在本机按声纹区分说话人',
              selected: speech.identifySpeakers && model['installed'] == true
                  ? SpeechModel.diarization.name
                  : 'off',
              alternative: DownloadChoice(
                id: 'off',
                label: '关闭',
                detail: '按录音来源标注',
                onSelect: () =>
                    _session.edit(() => speech.identifySpeakers = false),
              ),
              select: () => _session.edit(() => speech.identifySpeakers = true),
            ),
        ],
      ),
      NativeGlassGroup(
        children: [
          NativeGlassSettingRow(
            title: '录音占用空间',
            leading: const NativeGlassRowIcon(icon: LucideIcons.hardDrive),
            caption:
                '${FontSetPicker.megabytes(state['bytes'] as int? ?? 0)} · ${state['count'] ?? 0} 条录音',
            child: GlassButton.text(
              onPressed: () => _session.channel.invokeMethod<void>(
                MethodNames.openRecordings,
              ),
              child: const Text('打开录音文件夹'),
            ),
          ),
        ],
      ),
    ];
  }
}
