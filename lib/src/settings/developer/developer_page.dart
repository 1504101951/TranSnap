part of '../settings_app.dart';

extension _DeveloperPage on _SettingsPageState {
  List<Widget> _developerPage(AppSettings settings) => [
    NativeGlassGroup(
      bottomSpacing: 0,
      children: [
        _developerHeader(expanded: true),
        NativeGlassSwitchTile(
          leading: const NativeGlassRowIcon(icon: LucideIcons.zap),
          title: '登录时启动',
          value: settings.launchAtLogin,
          onChanged: (v) => _session.edit(() => settings.launchAtLogin = v),
        ),
        if (_session.status['loginNeedsApproval'] == true)
          NativeGlassSettingRow(
            title: '登录项需要在系统设置中允许',
            leading: const NativeGlassRowIcon(icon: LucideIcons.triangleAlert),
            child: _grantButton(
              label: '允许',
              onPressed: () =>
                  _session.openSystemPane(MethodNames.openLoginItems),
            ),
          ),
        NativeGlassSwitchTile(
          leading: const NativeGlassRowIcon(icon: LucideIcons.keyboard),
          title: '仅使用快捷键',
          value: !settings.automatic,
          onChanged: (v) => _session.edit(() => settings.automatic = !v),
        ),
        if (_has(PlatformCapability.screenshot)) ...[
          NativeGlassSwitchTile(
            leading: const NativeGlassRowIcon(icon: LucideIcons.history),
            title: '记录截图历史',
            value: _session.screenshotHistoryRecording ?? false,
            busy: _session.savingScreenshotHistoryRecording,
            onChanged:
                _session.screenshotHistoryRecording == null ||
                    _session.savingScreenshotHistoryRecording
                ? null
                : _session.setScreenshotHistoryRecording,
          ),
          if (_has(PlatformCapability.liveTranslation))
            NativeGlassSwitchTile(
              leading: const NativeGlassRowIcon(icon: LucideIcons.circleDot),
              title: '实时翻译时同时录制',
              value: settings.liveRecording,
              onChanged: (v) => _session.edit(() => settings.liveRecording = v),
            ),
          NativeGlassSwitchTile(
            leading: const NativeGlassRowIcon(icon: LucideIcons.mouse),
            title: '截图包含鼠标指针',
            value: settings.screenshotIncludesCursor,
            onChanged: (v) =>
                _session.edit(() => settings.screenshotIncludesCursor = v),
          ),
          if (_has(PlatformCapability.recording))
            NativeGlassSwitchTile(
              leading: const NativeGlassRowIcon(icon: LucideIcons.hand),
              title: '录制包含点击特效',
              value: settings.recordingClickEffectEnabled,
              onChanged: (v) =>
                  _session.edit(() => settings.recordingClickEffectEnabled = v),
            ),
        ],
        if (_has(PlatformCapability.speech)) ...[
          NativeGlassSwitchTile(
            title: '录音后自动转文字',
            leading: const NativeGlassRowIcon(icon: LucideIcons.fileText),
            value: settings.speech.autoTranscribe,
            onChanged: (value) =>
                _session.edit(() => settings.speech.autoTranscribe = value),
          ),
          if (_has(PlatformCapability.fluidAudio) ||
              _has(PlatformCapability.sherpaOnnx))
            _speakerPicker(settings.speech),
        ],
        if (settings.modelServices.isNotEmpty)
          NativeGlassSwitchTile(
            leading: const NativeGlassRowIcon(icon: LucideIcons.languages),
            title: '按段落双语对照',
            value: settings.semanticPairs,
            onChanged: (v) => _session.edit(() => settings.semanticPairs = v),
          ),
      ],
    ),
  ];

  Widget _developerHeader({required bool expanded}) => Semantics(
    expanded: expanded,
    child: _aboutRow(
      icon: LucideIcons.slidersHorizontal,
      label: '开发者模式',
      trailing: expanded ? LucideIcons.chevronDown : LucideIcons.chevronRight,
      inset: expanded ? 0 : GlassMetrics.space8,
      onPressed: () =>
          _openPage(expanded ? SettingsPage.about : SettingsPage.developer),
    ),
  );

  Widget _speakerPicker(SpeechPreferences speech) {
    final model = _modelState(SpeechModel.diarization);
    return _picker(
      model: SpeechModel.diarization,
      title: '说话人区分',
      icon: LucideIcons.users,
      label:
          model['engine'] as String? ??
          (_has(PlatformCapability.fluidAudio) ? 'FluidAudio' : 'sherpa-onnx'),
      detail: '本机声纹区分',
      caption: '录音结束后在本机按声纹区分说话人',
      selected: speech.identifySpeakers && model['installed'] == true
          ? SpeechModel.diarization.name
          : 'off',
      alternative: DownloadChoice(
        id: 'off',
        label: '关闭',
        detail: '按录音来源标注',
        onSelect: () => _session.edit(() => speech.identifySpeakers = false),
      ),
      select: () => _session.edit(() => speech.identifySpeakers = true),
    );
  }
}
