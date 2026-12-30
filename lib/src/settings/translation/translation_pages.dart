part of '../settings_app.dart';

extension _TranslationPages on _SettingsPageState {
  List<Widget> _languagesPage(AppSettings settings) {
    final input = _session.inputLanguages;
    final primary = input
        ? settings.inputPrimaryLanguage
        : settings.primaryLanguage;
    final secondary = input
        ? settings.inputSecondaryLanguage
        : settings.secondaryLanguage;
    return [
      NativeGlassGroup(
        dividerIndent: 0,
        children: [
          NativeGlassCardHeader(
            title: '翻译语言',
            minHeight: GlassMetrics.hitSize,
            trailing: NativeGlassSegments<bool>(
              value: _session.inputLanguages,
              options: const {false: '全局翻译', true: '输入翻译'},
              onChanged: _session.showInputLanguages,
            ),
          ),
          _language('其他语言', primary, (v) {
            if (input) {
              settings.inputPrimaryLanguage = v;
            } else {
              settings.primaryLanguage = v;
            }
          }),
          _language(
            AppSettings.languages[primary] ?? primary,
            secondary ?? '',
            (v) {
              if (input) {
                settings.inputSecondaryLanguage = v.isEmpty ? null : v;
              } else {
                settings.secondaryLanguage = v.isEmpty ? null : v;
              }
            },
            emptyLabel: '不翻译',
          ),
        ],
      ),
      NativeGlassGroup(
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
                GlassButton.text(
                  onPressed: _manageGlossary,
                  child: Text('管理术语（${settings.glossary.length}）'),
                ),
                const SizedBox(width: GlassMetrics.actionGap),
                GlassButton.text(
                  onPressed: _editPrompts,
                  child: const Text('编辑提示词'),
                ),
              ],
            ),
          ),
          NativeGlassSettingRow(
            title: '排除应用',
            leading: const NativeGlassRowIcon(icon: LucideIcons.appWindow),
            child: GlassButton.text(
              onPressed: _manageExclusions,
              child: Text('管理应用（${settings.excludedApps.length}）'),
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _shortcutsPage(AppSettings settings) => [
    NativeGlassGroup(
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
        if (_has(PlatformCapability.screenshot))
          ..._shortcutBlock(
            leading: const NativeGlassRowIcon(icon: LucideIcons.crop),
            title: '区域截图快捷键',
            shortcut: settings.screenshotShortcut,
            apply: (target, shortcut) => target.screenshotShortcut = shortcut,
          ),
        if (_has(PlatformCapability.speech)) ...[
          ..._shortcutBlock(
            leading: const NativeGlassRowIcon(icon: LucideIcons.captions),
            title: '实时字幕快捷键',
            shortcut: settings.speech.captionShortcut,
            optional: true,
            apply: (target, shortcut) =>
                target.speech.captionShortcut = shortcut,
          ),
          ..._shortcutBlock(
            leading: const NativeGlassRowIcon(icon: LucideIcons.mic),
            title: '开始/停止录音快捷键',
            shortcut: settings.speech.meetingShortcut,
            optional: true,
            apply: (target, shortcut) =>
                target.speech.meetingShortcut = shortcut,
          ),
        ],
      ],
    ),
  ];

  Future<void> _manageExclusions() => NativeGlassDialog.show<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        final apps = _session.settings!.excludedApps;
        return NativeGlassDialog(
          title: const Text('排除应用'),
          content: apps.isEmpty
              ? const GlassEmptyState(
                  icon: LucideIcons.appWindow,
                  title: '还没有排除应用',
                  prefix: '添加后，在这些应用中不会自动触发选区翻译',
                )
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final app in apps.entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(app.value),
                        trailing: GlassIconButton(
                          tooltip: '移除 ${app.value}',
                          icon: const LineIcon(LucideIcons.circleMinus),
                          onPressed: () =>
                              _session.edit(() => apps.remove(app.key)),
                        ),
                      ),
                  ],
                ),
          actions: [
            _addButton('添加应用', _session.addExclusion),
            GlassButton.primary(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        );
      },
    ),
  );

  Widget _language(
    String label,
    String value,
    ValueChanged<String> onChanged, {
    String? emptyLabel,
    bool captions = false,
  }) {
    final languages = {
      '': ?emptyLabel,
      ...AppSettings.languages,
      if (value.isNotEmpty && !AppSettings.languages.containsKey(value))
        value: value,
    };
    final menu = NativeGlassMenuButton<String>(
      value: value,
      items: languages,
      onChanged: (v) => _session.edit(() => onChanged(v)),
    );
    return NativeGlassSettingRow(
      title: label,
      leading: captions
          ? const NativeGlassRowIcon(icon: LucideIcons.languages)
          : null,
      caption: captions ? '与划词翻译共用' : null,
      semanticLabel: captions ? null : '$label译成',
      child: captions
          ? menu
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: LineIcon(
                    LucideIcons.arrowRight,
                    size: GlassMetrics.icon,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: GlassMetrics.space16),
                menu,
              ],
            ),
    );
  }
}
