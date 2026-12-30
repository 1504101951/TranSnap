part of '../settings_app.dart';

extension _RecordingPage on _SettingsPageState {
  Widget _clickEffectGroup(AppSettings settings) => NativeGlassGroup(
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
  );
}
