part of 'settings_app.dart';

extension _AboutPage on _SettingsPageState {
  Future<void> _showLicenses() async {
    const licenses = {
      'SenseVoiceSmall · 阿里巴巴 · FunASR 模型开源协议 1.1':
          'speech/sensevoice-MODEL_LICENSE.txt',
      'Silero VAD v5 · MIT': 'speech/silero-vad-LICENSE.txt',
      'sherpa-onnx · Apache 2.0': 'speech/sherpa-onnx-LICENSE.txt',
      'pyannote segmentation 3.0 · MIT':
          'speech/pyannote-segmentation-LICENSE.txt',
      '3D-Speaker CAM++ · Apache 2.0': 'speech/3dspeaker-campplus-LICENSE.txt',
      'FluidAudio · Apache 2.0': 'speech/fluidaudio-LICENSE.txt',
      'FluidAudio 离线模型 · CC BY 4.0': 'speech/fluidaudio-diarizer-LICENSE.txt',
      'FluidAudio 离线模型 · 署名与来源': 'speech/fluidaudio-diarizer-NOTICE.md',
      'fastcluster': 'speech/fastcluster-LICENSE.md',
      'VBx': 'speech/vbx-LICENSE.md',
      'pinyin · BSD 2-Clause': 'pronunciation/pinyin-LICENSE.txt',
      'Unicode Unihan': 'pronunciation/UNICODE-LICENSE.txt',
      'CMU 发音词典': 'pronunciation/CMU-LICENSE.txt',
    };
    var selected = licenses.keys.first;
    await NativeGlassDialog.show<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => NativeGlassDialog(
          title: const Text('语音与注音开源许可'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NativeGlassMenuButton<String>(
                value: selected,
                items: {for (final name in licenses.keys) name: name},
                onChanged: (value) => update(() => selected = value),
              ),
              const SizedBox(height: GlassMetrics.space12),
              Flexible(
                child: FutureBuilder<String>(
                  key: ValueKey(selected),
                  future: rootBundle.loadString('assets/${licenses[selected]}'),
                  builder: (context, snapshot) => SingleChildScrollView(
                    child: SelectionArea(
                      child: Text(
                        snapshot.hasError ? '无法读取许可文件。' : snapshot.data ?? '',
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            GlassButton.text(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _aboutPage(AppSettings settings) {
    final secondary = Theme.of(context).colorScheme.onSurfaceVariant;
    final version = _session.status[SystemStatusKeys.appVersion] as String?;
    return [
      NativeGlassGroup(
        children: [
          Row(
            children: [
              Image.asset(
                'assets/app-icon.png',
                width: GlassMetrics.aboutIconSize,
                height: GlassMetrics.aboutIconSize,
              ),
              const SizedBox(width: GlassMetrics.space16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: GlassMetrics.space4,
                  children: [
                    const GlassText.pageTitle('TranSnap'),
                    if (version != null)
                      GlassText.caption(
                        '版本 ${version.replaceFirst('+', '（')}）',
                        color: secondary,
                      ),
                    GlassText.caption('全局选区翻译、截图标注、录屏与实时翻译', color: secondary),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      NativeGlassGroup(
        children: [
          NativeGlassSettingRow(
            title: '软件更新',
            child: GlassButton.text(
              onPressed: _session.checkingUpdates
                  ? null
                  : _session.checkForUpdates,
              child: Text(_session.checkingUpdates ? '正在检查…' : '检查更新'),
            ),
          ),
        ],
      ),
      NativeGlassGroup(
        dividerIndent:
            GlassMetrics.space8 +
            GlassMetrics.rowIconSize +
            GlassMetrics.rowIconGap,
        children: [
          for (final (icon, label, url) in const [
            (LucideIcons.globe, 'GitHub 主页', ProjectLinks.repository),
            (LucideIcons.messageCircle, '问题反馈', ProjectLinks.issues),
            (LucideIcons.scale, '开源许可', ProjectLinks.license),
            (LucideIcons.bookOpen, '语音与注音开源许可', null),
          ])
            _aboutRow(
              icon: icon,
              label: label,
              note: url == ProjectLinks.license ? 'Apache License 2.0' : null,
              trailing: url == null
                  ? LucideIcons.chevronRight
                  : LucideIcons.externalLink,
              onPressed: url == null
                  ? _showLicenses
                  : () => _session.openLink(url),
            ),
          for (final link in widget.aboutLinks)
            _aboutRow(
              icon: link.icon,
              label: link.label,
              trailing: LucideIcons.chevronRight,
              onPressed: link.onPressed,
            ),
        ],
      ),
      NativeGlassGroup(children: [_developerHeader(expanded: false)]),
    ];
  }

  Widget _aboutRow({
    required IconData icon,
    required String label,
    required IconData trailing,
    required VoidCallback onPressed,
    String? note,
    double inset = GlassMetrics.space8,
  }) {
    final colors = Theme.of(context).colorScheme;
    return NativeGlassButtonFeedback(
      enabled: true,
      radius: GlassMetrics.controlRadius,
      inset: const EdgeInsets.symmetric(vertical: GlassMetrics.space4),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          padding: EdgeInsets.symmetric(horizontal: inset),
          minimumSize: const Size.fromHeight(GlassMetrics.rowHeight),
          foregroundColor: colors.onSurface,
        ),
        child: Row(
          children: [
            NativeGlassRowIcon(icon: icon),
            const SizedBox(width: GlassMetrics.rowIconGap),
            Expanded(child: Text(label)),
            if (note != null) ...[
              GlassText.caption(note, color: colors.onSurfaceVariant),
              const SizedBox(width: GlassMetrics.space8),
            ],
            LineIcon(
              trailing,
              size: GlassMetrics.icon,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
