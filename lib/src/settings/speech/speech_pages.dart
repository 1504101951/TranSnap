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
    final bundled = state['bundled'] == true;
    final progress = state['progress'] as int?;
    final bytes = state['total'] as int? ?? 0;
    final status = progress != null
        ? '$progress%'
        : bundled
        ? '内置'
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
      onUninstall: installed && !bundled
          ? () => _session.model(model, ModelAction.uninstall)
          : null,
    );
    return DownloadPicker(
      id: model.name,
      title: title,
      icon: icon,
      caption: caption,
      value: selected,
      entries: [
        if (model == SpeechModel.local) ...[
          item,
          alternative,
        ] else ...[
          alternative,
          item,
        ],
        if (!installed && bytes > 0 && progress == null) ...[
          DownloadChoice(
            id: 'import',
            label: '从文件夹导入…',
            detail: '选择包含原始 ZIP 或 ONNX 文件的文件夹',
            onSelect: () =>
                _session.model(model, ModelAction.install, fromFolder: true),
          ),
          DownloadChoice(
            id: 'release',
            label: '在浏览器中下载',
            detail: 'GitHub · ${SpeechDefaults.modelRelease}',
            onSelect: () => _session.openLink(
              '${ProjectLinks.repository}/releases/tag/${SpeechDefaults.modelRelease}',
            ),
          ),
        ],
      ],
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

  Widget _recognitionGroup(AppSettings settings) {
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
    final service = settings.transcriptionService;
    final destination = service == null
        ? SpeechDefaults.noOpenAI
        : '声音会上传至「${service.displayName}」，需支持 OpenAI 音频转录接口';
    final caption = speech.engine == SpeechEngine.openAI
        ? (service == null ? SpeechDefaults.noOpenAI : '声音会上传到该服务')
        : capabilities.unavailable(speech.engine);
    final openAI = DownloadChoice(
      id: SpeechEngine.openAI.name,
      label: capabilities.label(SpeechEngine.openAI),
      detail: destination,
      onSelect: service == null ? null : () => select(SpeechEngine.openAI),
    );
    return NativeGlassGroup(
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
          value: capabilities.language(speech.engine, settings.speechLanguage),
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
    );
  }

  Widget _captionsGroup(AppSettings settings) => NativeGlassGroup(
    children: [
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
      NativeGlassSettingRow(
        title: '默认显示模式',
        leading: const NativeGlassRowIcon(icon: LucideIcons.rows2),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space12),
          child: NativeGlassImageOptions<CaptionMode>(
            value: settings.speech.captionMode,
            options: {for (final mode in CaptionMode.values) mode: mode.label},
            preview: (mode) => CustomPaint(
              painter: _CaptionPreview(
                mode,
                NativeGlassTheme.accentOf(context),
              ),
            ),
            onChanged: (mode) =>
                _session.edit(() => settings.speech.captionMode = mode),
          ),
        ),
      ),
      if (settings.speech.captionMode != CaptionMode.original)
        _language(
          '字幕译成',
          settings.secondaryLanguage ?? '',
          (value) => settings.secondaryLanguage = value.isEmpty ? null : value,
          emptyLabel:
              '自动（${AppSettings.languages[settings.defaultCaptionTarget]}）',
          captions: true,
        ),
    ],
  );

  Future<void> _summaryPrompt(AppSettings settings) async {
    final controller = TextEditingController(
      text: settings.speech.summaryPrompt,
    );
    final saved = await NativeGlassDialog.show<String>(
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

  Future<void> _removeRecording(MeetingInfo item) async {
    if (await confirmMeetingRemoval(context, item.title) && mounted) {
      await _session.removeRecording(item.id);
    }
  }

  Widget _recentRow(MeetingInfo item) {
    final time = DateTime.fromMillisecondsSinceEpoch(item.started);
    final day = dateGroupLabel(time);
    final label = day == '今天' || day == '昨天'
        ? '$day ${timeText(time)}'
        : '${padZero(time.month)}-${padZero(time.day)}';
    return HistoryHoverRow(
      padding: EdgeInsets.zero,
      builder: (context, visible) => NativeGlassTapRow(
        onTap: () => _session.openRecording(item.id),
        builder: (context, color) {
          final detail = GlassTextStyles.caption(context)
              .copyWith(color: color);
          return ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: GlassMetrics.captionRowHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: GlassMetrics.space8,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: GlassTextStyles.body(context).copyWith(
                            fontSize: GlassMetrics.itemFont,
                            height: 20 / GlassMetrics.itemFont,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${meetingTime(item.duration)} · ${item.people}',
                          style: detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: GlassMetrics.space16),
                  HistoryHoverActions(
                    visible: visible,
                    alignment: Alignment.centerRight,
                    metadata: Text(
                      label,
                      style: detail.copyWith(fontSize: GlassMetrics.microFont),
                    ),
                    child: HistoryHoverIconButton(
                      tooltip: '删除',
                      icon: const LineIcon(LucideIcons.trash2),
                      onPressed: () => _removeRecording(item),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _meetingsPage(AppSettings settings) {
    final speech = settings.speech;
    final service = settings.summaryService;
    final state = _session.speechState;
    return [
      NativeGlassGroup(
        children: [
          NativeGlassDropdown<MeetingSource>(
            label: '默认录音来源',
            leading: const NativeGlassRowIcon(icon: LucideIcons.volume2),
            value: speech.meetingSource,
            items: {for (final item in MeetingSource.values) item: item.label},
            onChanged: (source) =>
                _session.edit(() => speech.meetingSource = source),
          ),
          if (service == null)
            NativeGlassSettingRow(
              title: '自动总结',
              leading: const NativeGlassRowIcon(icon: LucideIcons.sparkles),
              caption: '还没有 AI 模型服务，录音只会转成文字',
              child: GlassButton.text(
                onPressed: () => _openPage(SettingsPage.services),
                child: const Text('添加服务'),
              ),
            )
          else ...[
            NativeGlassSwitchTile(
              title: '转写完成后自动总结',
              leading: const NativeGlassRowIcon(icon: LucideIcons.sparkles),
              value: settings.autoSummarize,
              subtitle: '转写文字会发送给所选模型服务',
              onChanged: (value) =>
                  _session.edit(() => speech.autoSummary = value),
            ),
            NativeGlassDropdown<String>(
              label: '总结服务',
              leading: const NativeGlassRowIcon(icon: LucideIcons.bot),
              value: service.id,
              items: {
                for (final entry in settings.modelServices)
                  entry.id: entry.displayName,
              },
              onChanged: (id) =>
                  _session.edit(() => speech.summaryServiceId = id),
            ),
            NativeGlassSettingRow(
              title: '总结提示词',
              leading: const NativeGlassRowIcon(
                icon: LucideIcons.messageSquare,
              ),
              child: GlassButton.text(
                onPressed: () => _summaryPrompt(settings),
                child: const Text('编辑提示词'),
              ),
            ),
          ],
        ],
      ),
      if ((state['count'] as int? ?? 0) > 0)
        NativeGlassGroup(
          dividerIndent: 0,
          bottomSpacing: 0,
          children: [
            NativeGlassSettingRow(
              title:
                  '共 ${state['count']} 条录音，占用 ${FontSetPicker.megabytes(state['bytes'] as int)}',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: GlassMetrics.actionGap,
                children: [
                  GlassButton.text(
                    onPressed: () => _session.channel.invokeMethod<void>(
                      MethodNames.openRecordings,
                    ),
                    child: const Text('打开文件夹'),
                  ),
                  GlassButton.text(
                    onPressed: _session.showRecordings,
                    child: const Text('查看全部'),
                  ),
                ],
              ),
            ),
            for (final item in _session.recent) _recentRow(item),
          ],
        ),
    ];
  }
}

class _CaptionPreview extends CustomPainter {
  const _CaptionPreview(this.mode, this.accent);

  final CaptionMode mode;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.panel(true));
    final landscape = Path()
      ..moveTo(0, 24)
      ..lineTo(20, 9)
      ..lineTo(38, 22)
      ..lineTo(54, 15)
      ..lineTo(72, 25)
      ..lineTo(72, 46)
      ..lineTo(0, 46)
      ..close();
    canvas.drawPath(landscape, Paint()..color = accent.withValues(alpha: 0.32));
    canvas.drawCircle(
      const Offset(45, 10),
      4,
      Paint()..color = AppColors.onSurfaceVariant(true),
    );
    void line(double width, double top, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH((size.width - width) / 2, top, width, 3),
          const Radius.circular(1.5),
        ),
        Paint()..color = color,
      );
    }

    if (mode != CaptionMode.translated) {
      line(
        38,
        mode == CaptionMode.bilingual ? 29 : 35,
        AppColors.onSurfaceVariant(true),
      );
    }
    if (mode != CaptionMode.original) line(50, 35, Colors.white);
  }

  @override
  bool shouldRepaint(_CaptionPreview old) =>
      old.mode != mode || old.accent != accent;
}
