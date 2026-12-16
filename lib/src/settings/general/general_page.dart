part of '../settings_app.dart';

extension _GeneralPage on _SettingsPageState {
  List<Widget> _generalPage(AppSettings settings) => [
    if (_has(PlatformCapability.permissions) ||
        _has(PlatformCapability.appleTranslation))
      NativeGlassGroup(
        title: '权限',
        children: [
          if (_has(PlatformCapability.permissions)) ...[
            NativeGlassSettingRow(
              title: '辅助功能',
              caption: '用于读取选中文字',
              leading: const NativeGlassRowIcon(icon: LucideIcons.shieldCheck),
              child: _permissionState(
                granted: _session.status['accessibility'] == true,
                onGrant: () =>
                    _session.openSystemPane(MethodNames.openAccessibility),
              ),
            ),
            NativeGlassSettingRow(
              key: const ValueKey('屏幕录制权限'),
              title: '屏幕录制',
              caption: '截图、录屏与实时翻译需要',
              leading: const NativeGlassRowIcon(icon: LucideIcons.monitor),
              child: _permissionState(
                granted: _session.status['screenAccess'] == true,
                onGrant: _session.requestScreenAccess,
              ),
            ),
          ],
          if (_has(PlatformCapability.appleTranslation))
            NativeGlassSettingRow(
              key: const ValueKey('离线翻译语言'),
              title: offlineTranslationLanguagePacks,
              caption: _session.languagePackStatus ?? '正在检查语言包…',
              leading: const NativeGlassRowIcon(icon: LucideIcons.languages),
              child: GlassButton.text(
                onPressed: () => _session.openSystemPane(
                  MethodNames.openTranslationLanguages,
                ),
                child: const Text('管理'),
              ),
            ),
        ],
      ),
    NativeGlassGroup(
      children: [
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
      ],
    ),
    NativeGlassGroup(
      children: [
        NativeGlassSwitchTile(
          title: '自动检查更新',
          value: settings.automaticUpdates,
          onChanged: (v) => _session.edit(() => settings.automaticUpdates = v),
        ),
        NativeGlassSettingRow(
          title: '当前版本',
          caption: _session.status[SystemStatusKeys.appVersion] as String?,
          child: GlassButton.text(
            onPressed: _session.checkingUpdates
                ? null
                : _session.checkForUpdates,
            child: Text(_session.checkingUpdates ? '正在检查…' : '检查更新'),
          ),
        ),
      ],
    ),
  ];

  Widget _permissionState({
    required bool granted,
    required VoidCallback onGrant,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      NativeGlassStatus.permission(granted: granted),
      if (!granted) ...[
        const SizedBox(width: GlassMetrics.space12),
        _grantButton(label: '授权', onPressed: onGrant),
      ],
    ],
  );

  Widget _grantButton({
    required String label,
    required VoidCallback onPressed,
  }) => GlassButton.text(onPressed: onPressed, child: Text(label));
}
