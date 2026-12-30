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
          emptyLabel: '不设置',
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
      ],
    ),
    NativeGlassGroup(
      children: [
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

  List<Widget> _shortcutsPage(AppSettings settings) => [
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
    String? caption,
  }) {
    final languages = {
      '': ?emptyLabel,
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
