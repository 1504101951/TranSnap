part of 'tutorial_app.dart';

extension _TutorialSteps on _TutorialPageState {
  List<Widget> _buildCurrentStep(BuildContext context, AppSettings settings) =>
      switch (_step) {
        TutorialStep.personalization => buildPersonalizationGroups(
          context,
          settings,
          _session,
        ),
        TutorialStep.services => _serviceAndLanguageStep(context, settings),
        TutorialStep.input => _inputTranslationStep(context, settings),
        TutorialStep.selection => _selectionTranslationStep(context, settings),
        TutorialStep.toolbar => _screenshotToolbarStep(context, settings),
        TutorialStep.ocr => _ocrStep(context, settings),
        TutorialStep.recording => _recordingStep(context, settings),
        TutorialStep.mcp => [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('通过 MCP 接入 AI 客户端后，它可以在你授权的范围内查看屏幕并代你操作电脑。'),
                    const SizedBox(height: GlassMetrics.space12),
                    NativeGlassGroup(
                      bottomSpacing: GlassMetrics.space8,
                      children: [
                        McpControlModeRow(
                          controlMode: settings.mcpControlMode,
                          onControlModeChanged: (mode) => _session.edit(
                            () => settings.mcpControlMode = mode,
                          ),
                        ),
                      ],
                    ),
                    McpCopyConfigButton(helperPath: _mcpHelperPath),
                  ],
                ),
              ),
              const SizedBox(width: GlassMetrics.space16),
              Expanded(
                flex: 3,
                child: McpPlatformsCard(
                  channel: _session.channel,
                  createService: widget.createMcpService,
                  onHelperPathChanged: (path) =>
                      _updateState(() => _mcpHelperPath = path),
                ),
              ),
            ],
          ),
        ],
      };

  List<Widget> _serviceAndLanguageStep(
    BuildContext context,
    AppSettings settings,
  ) {
    final appleSelected =
        settings.defaultServiceId == ServiceConfig.systemId &&
        _has(PlatformCapability.appleTranslation);
    final globalCard = _languageDirectionCard(
      context,
      title: '全局翻译语言',
      tips: '选中文本，将它翻译为你所选中的语言',
      primaryKey: const ValueKey('tutorial-global-primary'),
      secondaryKey: const ValueKey('tutorial-global-secondary'),
      primary: settings.primaryLanguage,
      secondary: settings.secondaryLanguage,
      onPrimaryChanged: (v) {
        _session.edit(() {
          settings.primaryLanguage = v;
          if (settings.secondaryLanguage != null &&
              LanguageDirection.normalize(settings.secondaryLanguage!) ==
                  LanguageDirection.normalize(v)) {
            settings.secondaryLanguage = null;
          }
        });
      },
      onSecondaryChanged: (v) => _session.edit(
        () => settings.secondaryLanguage = v.isEmpty ? null : v,
      ),
    );
    final inputCard = _languageDirectionCard(
      context,
      title: '输入翻译语言',
      tips: '选中你输入的文字，将它翻译为你选中的语言',
      primaryKey: const ValueKey('tutorial-input-primary'),
      secondaryKey: const ValueKey('tutorial-input-secondary'),
      primary: settings.inputPrimaryLanguage,
      secondary: settings.inputSecondaryLanguage,
      onPrimaryChanged: (v) {
        _sameLangConfirmed = false;
        _session.edit(() {
          settings.inputPrimaryLanguage = v;
          if (settings.inputSecondaryLanguage != null &&
              LanguageDirection.normalize(settings.inputSecondaryLanguage!) ==
                  LanguageDirection.normalize(v)) {
            settings.inputSecondaryLanguage = null;
          }
        });
      },
      onSecondaryChanged: (v) => _session.edit(
        () => settings.inputSecondaryLanguage = v.isEmpty ? null : v,
      ),
    );

    return [
      NativeGlassGroup(
        title: '默认翻译服务',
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
            onChanged: (value) {
              _session.edit(() => settings.defaultServiceId = value);
              if (value == ServiceConfig.systemId &&
                  _has(PlatformCapability.appleTranslation)) {
                unawaited(_session.checkLanguagePacks());
              }
            },
          ),
          if (appleSelected)
            NativeGlassSettingRow(
              key: const ValueKey('tutorial-apple-language-packs'),
              title: offlineTranslationLanguagePacks,
              caption: _session.languagePackStatus ?? '正在检查语言包…',
              leading: const NativeGlassRowIcon(icon: LucideIcons.download),
              child: GlassButton.text(
                onPressed: () => _session.openSystemPane(
                  MethodNames.openTranslationLanguages,
                ),
                child: const Text('安装或管理语言包'),
              ),
            ),
        ],
      ),
      LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth >= 560
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: globalCard),
                  const SizedBox(width: GlassMetrics.space16),
                  Expanded(child: inputCard),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  globalCard,
                  const SizedBox(height: GlassMetrics.space16),
                  inputCard,
                ],
              ),
      ),
    ];
  }

  Widget _languageDirectionCard(
    BuildContext context, {
    required String title,
    required String tips,
    required Key primaryKey,
    required Key secondaryKey,
    required String primary,
    required String? secondary,
    required ValueChanged<String> onPrimaryChanged,
    required ValueChanged<String> onSecondaryChanged,
  }) {
    final accent = NativeGlassTheme.accentOf(context);
    final normalizedPrimary = LanguageDirection.normalize(primary);
    final secondaryItems = {
      '': '不设置',
      for (final entry in AppSettings.languages.entries)
        if (LanguageDirection.normalize(entry.key) != normalizedPrimary)
          entry.key: entry.value,
      if (secondary != null &&
          secondary.isNotEmpty &&
          !AppSettings.languages.containsKey(secondary))
        secondary: secondary,
    };
    final primaryItems = {
      ...AppSettings.languages,
      if (!AppSettings.languages.containsKey(primary)) primary: primary,
    };
    return NativeGlassGroup(
      title: title,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space8),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: GlassMetrics.space12,
                vertical: GlassMetrics.space8,
              ),
              child: Text(
                tips,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: accent),
              ),
            ),
          ),
        ),
        NativeGlassDropdown<String>(
          key: primaryKey,
          label: '主要语言',
          value: primary,
          items: primaryItems,
          onChanged: onPrimaryChanged,
        ),
        NativeGlassDropdown<String>(
          key: secondaryKey,
          label: '次要语言（可选）',
          value: secondary ?? '',
          items: secondaryItems,
          onChanged: onSecondaryChanged,
        ),
      ],
    );
  }

  List<Widget> _inputTranslationStep(
    BuildContext context,
    AppSettings settings,
  ) {
    final sampleText = _inputSampleText();
    final shortcut = settings.inputShortcut;
    final sameLanguage =
        LanguageDirection.normalize(settings.inputPrimaryLanguage) ==
        LanguageDirection.normalize(_session.systemLanguage);

    return [
      NativeGlassGroup(
        title: '配置快捷键',
        children: [
          _shortcutRow(
            context,
            title: '输入翻译快捷键',
            shortcut: shortcut,
            invite: shortcut == null,
            apply: (target, value) => target.inputShortcut = value,
          ),
        ],
      ),
      if (sameLanguage && !_sameLangConfirmed)
        _sameLanguageConflictBubble(context),
      NativeGlassGroup(
        title: '实际体验输入翻译',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(switch (_inputStage) {
                        _SelectionGuideStage.select =>
                          '请选中下方的「$sampleText」（或直接点击）',
                        _SelectionGuideStage.trigger =>
                          '已选中「$sampleText」，请按下快捷键执行输入翻译',
                        _SelectionGuideStage.done => '已完成输入翻译并填充到下方输入框：',
                      }, style: Theme.of(context).textTheme.bodySmall),
                    ),
                    if (_inputStage == _SelectionGuideStage.trigger &&
                        shortcut != null)
                      _shortcutCuePill(context, shortcut),
                  ],
                ),
                const SizedBox(height: GlassMetrics.space12),
                if (_inputStage != _SelectionGuideStage.done)
                  GlassCard(
                    borderColor: Theme.of(context).colorScheme.outlineVariant,
                    borderWidth: 1,
                    padding: const EdgeInsets.symmetric(
                      horizontal: GlassMetrics.space16,
                      vertical: GlassMetrics.space12,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: SimulatedSelectionText(
                          key: const ValueKey('tutorial-input-sample'),
                          text: sampleText,
                          animating:
                              _inputStage == _SelectionGuideStage.select &&
                              shortcut != null,
                          selected: _inputStage == _SelectionGuideStage.trigger,
                          onSelected: () => _updateState(
                            () => _inputStage = _SelectionGuideStage.trigger,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  NativeGlassField(
                    label: '输入框译文预览',
                    child: TextField(
                      key: const ValueKey('tutorial-input-result'),
                      controller: _inputResultController,
                    ),
                  ),
                if (_translatingInput)
                  const Padding(
                    padding: EdgeInsets.only(top: GlassMetrics.space12),
                    child: LinearProgressIndicator(),
                  ),
                if (_stepError != null) ...[
                  const SizedBox(height: GlassMetrics.space12),
                  NativeGlassBanner(
                    message: _stepError!,
                    tone: NativeGlassBannerTone.error,
                  ),
                ],
                if (_inputStage == _SelectionGuideStage.done) ...[
                  const SizedBox(height: GlassMetrics.space12),
                  _effectiveBubble(
                    context,
                    onRetest: () => _updateState(() {
                      _inputStage = _SelectionGuideStage.select;
                      _inputResultController.clear();
                      _stepError = null;
                    }),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ];
  }

  Widget _sameLanguageConflictBubble(BuildContext context) {
    final accent = NativeGlassTheme.accentOf(context);
    return DecoratedBox(
      key: const ValueKey('tutorial-same-language-bubble'),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(GlassMetrics.groupRadius),
        border: Border.all(color: accent, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: GlassMetrics.space16,
          vertical: GlassMetrics.space12,
        ),
        child: Row(
          children: [
            const LineIcon(LucideIcons.triangleAlert, size: GlassMetrics.icon),
            const SizedBox(width: GlassMetrics.space8),
            const Expanded(child: Text('检测到输入翻译主要语言与系统语言一致，请确认。')),
            GlassButton.text(
              onPressed: () => _goToStep(TutorialStep.services),
              child: const Text('修改'),
            ),
            const SizedBox(width: GlassMetrics.space8),
            GlassButton.primary(
              onPressed: () => _updateState(() => _sameLangConfirmed = true),
              child: const Text('确认'),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _selectionTranslationStep(
    BuildContext context,
    AppSettings settings,
  ) {
    const target = '全局翻译快捷键';
    final shortcut = settings.shortcut;
    final prompting = _selectionStage == _SelectionGuideStage.trigger;
    final recording = _session.recordingTarget == target;
    final theme = Theme.of(context).textTheme;
    void apply(AppSettings settings, Shortcut? shortcut) {
      settings.shortcut = shortcut;
      _selectionStage = _SelectionGuideStage.select;
      _stepError = null;
    }

    return [
      NativeGlassGroup(
        dividerIndent: 0,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              vertical: 48 - GlassMetrics.groupPaddingY,
            ),
            child: Column(
              spacing: GlassMetrics.space24,
              children: [
                Text(switch (_selectionStage) {
                  _SelectionGuideStage.select => '选中这句话',
                  _SelectionGuideStage.trigger => '按下快捷键',
                  _SelectionGuideStage.done => '翻译好了',
                }, style: theme.bodySmall),
                SimulatedSelectionText(
                  key: const ValueKey('tutorial-selection-sample'),
                  text: _selectionSampleText(settings),
                  style: theme.titleMedium!.copyWith(
                    fontSize: GlassMetrics.wordFont,
                    height: 34 / GlassMetrics.wordFont,
                  ),
                  animating:
                      _selectionStage == _SelectionGuideStage.select &&
                      shortcut != null &&
                      !recording,
                  selected: _selectionStage != _SelectionGuideStage.select,
                  onSelected: () => _updateState(
                    () => _selectionStage = _SelectionGuideStage.trigger,
                  ),
                ),
                if (shortcut != null)
                  InviteCue(
                    active: prompting,
                    color: NativeGlassTheme.accentOf(context),
                    child: Opacity(
                      opacity: prompting ? 1 : 0.45,
                      child: NativeGlassKeycaps(
                        tokens: shortcutTokens(shortcut),
                        large: true,
                      ),
                    ),
                  ),
                if (_stepError != null)
                  NativeGlassBanner(
                    message: _stepError!,
                    tone: NativeGlassBannerTone.error,
                  ),
                if (_selectionStage == _SelectionGuideStage.done)
                  _effectiveBubble(
                    context,
                    onRetest: () => _updateState(() {
                      _selectionStage = _SelectionGuideStage.select;
                      _stepError = null;
                    }),
                  ),
              ],
            ),
          ),
          if (shortcut == null || recording)
            _shortcutRow(
              context,
              title: target,
              shortcut: shortcut,
              invite: shortcut == null,
              apply: apply,
            )
          else
            NativeGlassSettingRow(
              title: '快捷键不顺手？',
              child: GlassButton.secondary(
                onPressed: () => _session.recordShortcut(target, apply),
                child: const Text('更换'),
              ),
            ),
        ],
      ),
    ];
  }

  List<Widget> _screenshotToolbarStep(
    BuildContext context,
    AppSettings settings,
  ) => [
    NativeGlassGroup(
      title: '配置区域截图快捷键',
      children: [
        _shortcutRow(
          context,
          title: '区域截图快捷键',
          shortcut: settings.screenshotShortcut,
          invite: settings.screenshotShortcut == null,
          apply: (target, value) => target.screenshotShortcut = value,
        ),
      ],
    ),
    NativeGlassGroup(
      title: '自定义截图工具栏',
      dividerIndent: 0,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: GlassMetrics.space8),
          child: Text(
            '拖动工具调整键位。点开「图形」可调整六种模式的顺序与显隐。截图时点 ✕ 取消、点 ✓ 确认。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        ScreenshotToolbarEditor(
          value: settings.screenshotToolbar,
          onChanged: (value) =>
              _session.edit(() => settings.screenshotToolbar = value),
          systemSlots: _session.systemShortcutSlots,
          globalSlots: _session.globalShortcutSlots,
        ),
      ],
    ),
  ];

  List<Widget> _ocrStep(BuildContext context, AppSettings settings) {
    final hidden = settings.screenshotToolbar.hidden;
    final bothHidden =
        hidden.contains(ScreenshotActions.ocrCopy) &&
        hidden.contains(ScreenshotActions.ocrTranslate);
    final shortcut = settings.screenshotShortcut;

    return [
      if (bothHidden)
        NativeGlassBanner(
          message: '您在工具栏中隐藏了「识别文字」与「翻译文字」，请恢复显示后再体验。',
          tone: NativeGlassBannerTone.warning,
          actionLabel: '在工具栏中恢复显示',
          onAction: () => _restoreToolbarActions(settings, const [
            ScreenshotActions.ocrCopy,
            ScreenshotActions.ocrTranslate,
          ]),
        ),
      NativeGlassGroup(
        title: '截图、识图与识图翻译演示',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '按下区域截图快捷键框选下方文本框，在工具栏中找到闪烁提示的「识别文字」或「翻译文字」。',
                      ),
                    ),
                    if (shortcut != null && !_ocrCompleted)
                      _shortcutCuePill(context, shortcut),
                  ],
                ),
                const SizedBox(height: GlassMetrics.space12),
                GlassCard(
                  borderColor: Theme.of(context).colorScheme.outlineVariant,
                  borderWidth: 1,
                  padding: const EdgeInsets.all(GlassMetrics.space16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '点「识别文字」打开翻译卡片。点「翻译文字」在图片上显示译文，按住空格查看原图。',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: GlassMetrics.space8),
                      Text(
                        'Capture any screen region for instant OCR and image translation.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (_ocrCompleted) ...[
                  const SizedBox(height: GlassMetrics.space12),
                  _effectiveBubble(
                    context,
                    onRetest: () => _updateState(() => _ocrCompleted = false),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _recordingStep(BuildContext context, AppSettings settings) {
    final recordHidden = settings.screenshotToolbar.hidden.contains(
      ScreenshotActions.record,
    );
    final shortcut = settings.screenshotShortcut;

    return [
      if (recordHidden)
        NativeGlassBanner(
          message: '您在工具栏中隐藏了「录制」，请恢复显示后再体验。',
          tone: NativeGlassBannerTone.warning,
          actionLabel: '在工具栏中恢复显示',
          onAction: () => _restoreToolbarActions(settings, const [
            ScreenshotActions.record,
          ]),
        ),
      NativeGlassGroup(
        title: '录制与实时翻译演示',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '按下区域截图快捷键框选下方滚动文本框，点击工具栏中闪烁提示的「录制」，再点击子托盘的「实时翻译」与「开始实时翻译」。',
                      ),
                    ),
                    if (shortcut != null && !_liveCompleted)
                      _shortcutCuePill(context, shortcut),
                  ],
                ),
                const SizedBox(height: GlassMetrics.space12),
                GlassCard(
                  borderColor: Theme.of(context).colorScheme.outlineVariant,
                  borderWidth: 1,
                  padding: const EdgeInsets.symmetric(
                    horizontal: GlassMetrics.space16,
                    vertical: GlassMetrics.space8,
                  ),
                  child: const ScrollingLiveSampleBox(),
                ),
                if (_liveCompleted) ...[
                  const SizedBox(height: GlassMetrics.space12),
                  _effectiveBubble(
                    context,
                    onRetest: () => _updateState(() => _liveCompleted = false),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ];
  }

  Widget _shortcutCuePill(BuildContext context, Shortcut shortcut) => InviteCue(
    active: true,
    color: NativeGlassTheme.accentOf(context),
    child: GlassCard(
      padding: const EdgeInsets.symmetric(
        horizontal: GlassMetrics.space8,
        vertical: GlassMetrics.space4,
      ),
      child: NativeGlassKeycaps(tokens: shortcutTokens(shortcut)),
    ),
  );

  Widget _shortcutRow(
    BuildContext context, {
    required String title,
    required Shortcut? shortcut,
    required bool invite,
    required void Function(AppSettings, Shortcut?) apply,
  }) => ShortcutRecordRow(
    title: title,
    shortcut: shortcut,
    isRecording: _session.recordingTarget == title,
    disabled: _session.recordingTarget != null,
    onRecord: () => _session.recordShortcut(title, apply),
    leading: const NativeGlassRowIcon(icon: LucideIcons.keyboard),
    invite: invite,
    recordingLabel: '请按下组合键…',
  );

  Widget _effectiveBubble(
    BuildContext context, {
    required VoidCallback onRetest,
  }) {
    final accent = NativeGlassTheme.accentOf(context);
    return DecoratedBox(
      key: const ValueKey('tutorial-effective-bubble'),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(GlassMetrics.groupRadius),
        border: Border.all(color: accent, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: GlassMetrics.space16,
          vertical: GlassMetrics.space8,
        ),
        child: Row(
          children: [
            const LineIcon(LucideIcons.circleCheck, size: GlassMetrics.icon),
            const SizedBox(width: GlassMetrics.space8),
            const Expanded(child: Text('快捷键是否生效？')),
            GlassButton.text(onPressed: onRetest, child: const Text('重新测试')),
          ],
        ),
      ),
    );
  }
}
