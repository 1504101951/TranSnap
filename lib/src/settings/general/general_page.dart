part of '../settings_app.dart';

extension _GeneralPage on _SettingsPageState {
  List<Widget> _servicesPage(AppSettings settings) => [
    NativeGlassGroup(
      dividerIndent: 0,
      children: [
        if (settings.services.isEmpty)
          GlassEmptyState(
            icon: LucideIcons.server,
            title: '还没有自定义服务',
            prefix: _has(PlatformCapability.appleTranslation)
                ? '默认使用${ServiceConfig.builtinName}或${ServiceConfig.systemName}'
                : '默认使用${ServiceConfig.builtinName}',
          ),
        for (final service in settings.services)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(service.displayName),
            subtitle: Text(
              '${ServiceConfig.kinds[service.kind]}${service.isModel ? ' · ${service.model}' : ''}',
            ),
            trailing: GlassIconActions(
              children: [
                GlassIconButton(
                  tooltip: '编辑 ${service.displayName}',
                  icon: const LineIcon(LucideIcons.pencil),
                  onPressed: () => _editService(service),
                ),
                GlassIconButton(
                  tooltip: '删除 ${service.displayName}',
                  onPressed: () => _confirmDeleteService(service),
                  icon: const LineIcon(LucideIcons.trash2),
                ),
              ],
            ),
          ),
      ],
    ),
  ];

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
