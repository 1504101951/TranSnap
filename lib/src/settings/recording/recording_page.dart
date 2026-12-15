part of '../settings_app.dart';

extension _RecordingPage on _SettingsPageState {
  List<Widget> _recordingPage(AppSettings settings) => [
    NativeGlassGroup(
      title: '录制选项',
      children: [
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
    ),
    if (_has(PlatformCapability.recording))
      NativeGlassGroup(
        title: '录制点击特效',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space4),
            child: Center(
              child: ClickEffectPlayer(
                effect: settings.recordingClickEffect,
                systemEffect: _has(PlatformCapability.systemClickEffect),
                onChanged: (v) =>
                    _session.edit(() => settings.recordingClickEffect = v),
              ),
            ),
          ),
        ],
      ),
  ];
}
