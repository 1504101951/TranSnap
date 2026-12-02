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
                granted: _status['accessibility'] == true,
                onGrant: () => _SettingsPageState._channel.invokeMethod<void>(
                  MethodNames.openAccessibility,
                ),
              ),
            ),
            NativeGlassSettingRow(
              key: const ValueKey('屏幕录制权限'),
              title: '屏幕录制',
              caption: '截图、录屏与实时翻译需要',
              leading: const NativeGlassRowIcon(icon: LucideIcons.monitor),
              child: _permissionState(
                granted: _status['screenAccess'] == true,
                onGrant: _requestScreenAccess,
              ),
            ),
          ],
          if (_has(PlatformCapability.appleTranslation))
            NativeGlassSettingRow(
              key: const ValueKey('离线翻译语言'),
              title: 'Apple 离线翻译语言包',
              caption: _languagePackStatus ?? '正在检查语言包…',
              leading: const NativeGlassRowIcon(icon: LucideIcons.languages),
              child: NativeGlassSurface(
                material: true,
                child: TextButton(
                  onPressed: () => _SettingsPageState._channel
                      .invokeMethod<void>(MethodNames.openTranslationLanguages),
                  child: const Text('管理'),
                ),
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
          onChanged: (v) => _edit(() => settings.launchAtLogin = v),
        ),
        if (_status['loginNeedsApproval'] == true)
          NativeGlassSettingRow(
            title: '登录项需要在系统设置中允许',
            leading: const NativeGlassRowIcon(icon: LucideIcons.triangleAlert),
            child: _grantButton(
              label: '允许',
              onPressed: () => _SettingsPageState._channel.invokeMethod<void>(
                MethodNames.openLoginItems,
              ),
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
  }) => NativeGlassSurface(
    material: true,
    child: TextButton(onPressed: onPressed, child: Text(label)),
  );
}
