part of 'settings_app.dart';

extension _AboutPage on _SettingsPageState {
  List<Widget> _aboutPage(AppSettings settings) {
    final colors = Theme.of(context).colorScheme;
    final secondary = colors.onSurfaceVariant;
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
          NativeGlassSwitchTile(
            title: '自动检查更新',
            value: settings.automaticUpdates,
            onChanged: (v) =>
                _session.edit(() => settings.automaticUpdates = v),
          ),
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
        children: [
          for (final (label, url) in const [
            ('GitHub 主页', ProjectLinks.repository),
            ('问题反馈', ProjectLinks.issues),
            ('开源许可', ProjectLinks.license),
          ])
            NativeGlassButtonFeedback(
              enabled: true,
              radius: GlassMetrics.controlRadius,
              child: TextButton(
                onPressed: () => _session.openLink(url),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size.fromHeight(GlassMetrics.rowHeight),
                  foregroundColor: colors.onSurface,
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(label)),
                    if (url == ProjectLinks.license) ...[
                      GlassText.caption('Apache License 2.0', color: secondary),
                      const SizedBox(width: GlassMetrics.space8),
                    ],
                    LineIcon(
                      LucideIcons.externalLink,
                      size: GlassMetrics.icon,
                      color: secondary,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ];
  }
}
