part of '../settings_app.dart';

extension _TranslationPages on _SettingsPageState {
  List<Widget> _languagesPage(AppSettings settings) => [
    NativeGlassGroup(
      dividerIndent: 0,
      children: [
        NativeGlassCardHeader(
          title: '翻译语言',
          trailing: NativeGlassSegments<bool>(
            value: _session.inputLanguages,
            options: const {false: '全局翻译', true: '输入翻译'},
            onChanged: _session.showInputLanguages,
          ),
        ),
        _language(
          '主要语言',
          _session.inputLanguages
              ? settings.inputPrimaryLanguage
              : settings.primaryLanguage,
          (v) {
            if (_session.inputLanguages) {
              settings.inputPrimaryLanguage = v;
            } else {
              settings.primaryLanguage = v;
            }
          },
        ),
        _language(
          '次要语言（可选）',
          (_session.inputLanguages
                  ? settings.inputSecondaryLanguage
                  : settings.secondaryLanguage) ??
              '',
          (v) {
            final secondary = v.isEmpty ? null : v;
            if (_session.inputLanguages) {
              settings.inputSecondaryLanguage = secondary;
            } else {
              settings.secondaryLanguage = secondary;
            }
          },
          optional: true,
          caption: '当翻译文本识别为主要语言时，会自动翻译成次要语言',
        ),
      ],
    ),
    NativeGlassGroup(
      title: '服务与提示词',
      children: [
        NativeGlassDropdown<String>(
          label: '默认翻译服务',
          leading: const NativeGlassRowIcon(icon: LucideIcons.network),
          value: settings.defaultServiceId,
          items: {
            ...ServiceConfig.builtins(widget.capabilities),
            for (final service in settings.services)
              service.id: service.displayName,
          },
          onChanged: (value) =>
              _session.edit(() => settings.defaultServiceId = value),
        ),

        NativeGlassSettingRow(
          title: '术语与提示词',
          leading: const NativeGlassRowIcon(icon: LucideIcons.sparkles),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              NativeGlassSurface(
                material: true,
                child: TextButton(
                  onPressed: _manageGlossary,
                  child: Text('管理术语（${settings.glossary.length}）'),
                ),
              ),
              const SizedBox(width: GlassMetrics.actionGap),
              NativeGlassSurface(
                material: true,
                child: TextButton(
                  onPressed: _editPrompts,
                  child: const Text('编辑提示词'),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
    NativeGlassGroup(
      children: [
        NativeGlassSwitchTile(
          leading: const NativeGlassRowIcon(icon: LucideIcons.history),
          title: '记录翻译历史',
          value: _session.historyRecording ?? false,
          busy: _session.savingHistoryRecording,
          onChanged:
              _session.historyRecording == null ||
                  _session.savingHistoryRecording
              ? null
              : _session.setHistoryRecording,
        ),
      ],
    ),
  ];

  List<Widget> _servicesPage(AppSettings settings) => [
    NativeGlassGroup(
      dividerIndent: 0,
      children: [
        if (settings.services.isEmpty)
          GlassEmptyState(
            icon: LucideIcons.server,
            title: '还没有自定义翻译服务',
            prefix: _has(PlatformCapability.appleTranslation)
                ? '默认使用${ServiceConfig.builtinName}或 ${ServiceConfig.systemName}'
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

  List<Widget> _shortcutsPage(AppSettings settings) => [
    NativeGlassGroup(
      children: [
        NativeGlassSwitchTile(
          leading: const NativeGlassRowIcon(icon: LucideIcons.zap),
          title: '仅使用快捷键',
          value: !settings.automatic,
          onChanged: (v) => _session.edit(() => settings.automatic = !v),
        ),
      ],
    ),
    NativeGlassGroup(
      title: '全局快捷键',
      children: [
        ..._shortcutBlock(
          leading: const NativeGlassRowIcon(icon: LucideIcons.languages),
          title: '全局翻译快捷键',
          shortcut: settings.shortcut,
          apply: (target, shortcut) => target.shortcut = shortcut,
        ),
        ..._shortcutBlock(
          leading: const NativeGlassRowIcon(icon: LucideIcons.notebookPen),
          title: '输入翻译快捷键',
          shortcut: settings.inputShortcut,
          apply: (target, shortcut) => target.inputShortcut = shortcut,
        ),
      ],
    ),
  ];

  List<Widget> _exclusionsPage(AppSettings settings) => [
    NativeGlassGroup(
      dividerIndent: 0,
      children: [
        if (settings.excludedApps.isEmpty)
          const GlassEmptyState(
            icon: LucideIcons.appWindow,
            title: '还没有排除应用',
            prefix: '添加后，在这些应用中不会自动触发选区翻译',
          ),
        for (final app in settings.excludedApps.entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(app.value),
            trailing: GlassIconActions(
              children: [
                GlassIconButton(
                  tooltip: '移除排除项',
                  icon: const LineIcon(LucideIcons.circleMinus),
                  onPressed: () => _session.edit(
                    () => settings.excludedApps.remove(app.key),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  ];

  Widget _language(
    String label,
    String value,
    ValueChanged<String> onChanged, {
    bool optional = false,
    String? caption,
  }) {
    final languages = {
      if (optional) '': '不设置',
      ...AppSettings.languages,
      if (value.isNotEmpty && !AppSettings.languages.containsKey(value))
        value: value,
    };
    return NativeGlassDropdown<String>(
      label: label,
      caption: caption,
      value: value,
      items: languages,
      onChanged: (v) => _session.edit(() => onChanged(v)),
    );
  }
}
