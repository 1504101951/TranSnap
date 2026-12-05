part of 'tutorial_app.dart';

extension _TutorialSteps on _TutorialPageState {
  List<Widget> _buildCurrentStep(BuildContext context, AppSettings settings) =>
      switch (_step) {
        0 => buildPersonalizationGroups(context, settings, _session),
        1 => _serviceAndLanguageStep(context, settings),
        2 => _inputTranslationStep(context, settings),
        3 => _selectionTranslationStep(context, settings),
        4 => _screenshotToolbarStep(context, settings),
        5 => _ocrStep(context, settings),
        _ => _recordingStep(context, settings),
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
              title: 'Apple 离线翻译语言包',
              caption: _session.languagePackStatus ?? '正在检查语言包…',
              leading: const NativeGlassRowIcon(icon: LucideIcons.download),
              child: NativeGlassSurface(
                material: true,
                child: TextButton(
                  onPressed: () => _session.openSystemPane(
                    MethodNames.openTranslationLanguages,
                  ),
                  child: const Text('安装或管理语言包'),
                ),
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
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: accent),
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
                      child: Text(
                        switch (_inputStage) {
                          _SelectionGuideStage.select =>
                            '请选中下方的「$sampleText」（或直接点击）',
                          _SelectionGuideStage.trigger =>
                            '已选中「$sampleText」，请按下快捷键执行输入翻译',
                          _SelectionGuideStage.done => '已完成输入翻译并填充到下方输入框：',
                        },
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    if (_inputStage == _SelectionGuideStage.trigger &&
                        shortcut != null)
                      _shortcutCuePill(context, shortcut),
                  ],
                ),
                const SizedBox(height: GlassMetrics.space12),
                if (_inputStage != _SelectionGuideStage.done)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.face(
                        Theme.of(context).brightness == Brightness.dark,
                      ),
                      borderRadius: BorderRadius.circular(
                        GlassMetrics.controlRadius,
                      ),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: GlassMetrics.space16,
                        vertical: GlassMetrics.space12,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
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
            NativeGlassSurface(
              material: true,
              child: TextButton(
                onPressed: () => _goToStep(1),
                child: const Text('修改'),
              ),
            ),
            const SizedBox(width: GlassMetrics.space8),
            NativeGlassSurface(
              material: true,
              child: FilledButton(
                onPressed: () => _updateState(() => _sameLangConfirmed = true),
                child: const Text('确认'),
              ),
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
    final sampleText = _selectionSampleText(settings);
    final shortcut = settings.shortcut;

    return [
      NativeGlassGroup(
        title: '配置快捷键',
        children: [
          _shortcutRow(
            context,
            title: '全局翻译快捷键',
            shortcut: shortcut,
            invite: shortcut == null,
            apply: (target, value) => target.shortcut = value,
          ),
        ],
      ),
      NativeGlassGroup(
        title: '实际体验划词翻译',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        switch (_selectionStage) {
                          _SelectionGuideStage.select =>
                            '请选中下方的「$sampleText」（或直接点击）',
                          _SelectionGuideStage.trigger =>
                            '已选中「$sampleText」，请按下全局翻译快捷键弹出翻译卡片',
                          _SelectionGuideStage.done => '已触发划词翻译并弹出真实翻译卡片',
                        },
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    if (_selectionStage == _SelectionGuideStage.trigger &&
                        shortcut != null)
                      _shortcutCuePill(context, shortcut),
                  ],
                ),
                const SizedBox(height: GlassMetrics.space12),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.face(
                      Theme.of(context).brightness == Brightness.dark,
                    ),
                    borderRadius: BorderRadius.circular(
                      GlassMetrics.controlRadius,
                    ),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: GlassMetrics.space16,
                      vertical: GlassMetrics.space12,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SimulatedSelectionText(
                        key: const ValueKey('tutorial-selection-sample'),
                        text: sampleText,
                        animating:
                            _selectionStage == _SelectionGuideStage.select &&
                            shortcut != null,
                        selected:
                            _selectionStage != _SelectionGuideStage.select,
                        onSelected: () => _updateState(
                          () => _selectionStage = _SelectionGuideStage.trigger,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_stepError != null) ...[
                  const SizedBox(height: GlassMetrics.space12),
                  NativeGlassBanner(
                    message: _stepError!,
                    tone: NativeGlassBannerTone.error,
                  ),
                ],
                if (_selectionStage == _SelectionGuideStage.done) ...[
                  const SizedBox(height: GlassMetrics.space12),
                  _effectiveBubble(
                    context,
                    onRetest: () => _updateState(() {
                      _selectionStage = _SelectionGuideStage.select;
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
            '拖拽调整工具顺序与显隐，后续第 6、7 步将直接按照您配置的工具栏进行演示。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        ScreenshotToolbarEditor(
          value: settings.screenshotToolbar,
          onChanged: (value) =>
              _session.edit(() => settings.screenshotToolbar = value),
          systemSlots: _session.systemShortcutSlots,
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
                      child: Text('按下区域截图快捷键框选下方文本框，在工具栏中找到闪烁提示的「识别文字」或「翻译文字」。'),
                    ),
                    if (shortcut != null && !_ocrCompleted)
                      _shortcutCuePill(context, shortcut),
                  ],
                ),
                const SizedBox(height: GlassMetrics.space12),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.face(
                      Theme.of(context).brightness == Brightness.dark,
                    ),
                    borderRadius: BorderRadius.circular(
                      GlassMetrics.controlRadius,
                    ),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(GlassMetrics.space16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '提示：框选屏幕任意区域后，点击截图工具栏中的「识别文字」或「翻译文字」即可直接识图与识图翻译。',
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
          onAction: () =>
              _restoreToolbarActions(settings, const [ScreenshotActions.record]),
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
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.face(
                      Theme.of(context).brightness == Brightness.dark,
                    ),
                    borderRadius: BorderRadius.circular(
                      GlassMetrics.controlRadius,
                    ),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: GlassMetrics.space16,
                      vertical: GlassMetrics.space8,
                    ),
                    child: ScrollingLiveSampleBox(),
                  ),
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

  Widget _shortcutCuePill(BuildContext context, Shortcut shortcut) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return InviteCue(
      active: true,
      color: NativeGlassTheme.accentOf(context),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: AppColors.face(dark),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(GlassMetrics.controlRadius),
            side: BorderSide(
              color: AppColors.hairline(dark),
              width: GlassMetrics.groupBorderWidth,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: GlassMetrics.space8,
            vertical: GlassMetrics.space4,
          ),
          child: NativeGlassKeycaps(tokens: shortcutTokens(shortcut)),
        ),
      ),
    );
  }

  Widget _shortcutRow(
    BuildContext context, {
    required String title,
    required Shortcut? shortcut,
    required bool invite,
    required void Function(AppSettings, Shortcut?) apply,
  }) {
    final isThisRecording = _session.recordingTarget == title;
    return NativeGlassSettingRow(
      title: title,
      leading: const NativeGlassRowIcon(icon: LucideIcons.keyboard),
      child: InviteCue(
        active: invite && !isThisRecording,
        color: NativeGlassTheme.accentOf(context),
        child: NativeGlassSurface(
          material: true,
          busy: isThisRecording,
          child: OutlinedButton(
            key: ValueKey(title),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(
                GlassMetrics.shortcutButtonMinWidth,
                GlassMetrics.buttonHeight,
              ),
            ),
            onPressed: _session.recordingTarget != null
                ? null
                : () => _session.recordShortcut(title, apply),
            child: NativeGlassIconLabel(
              icon: LucideIcons.keyboard,
              label: isThisRecording
                  ? const Text('请按下组合键…')
                  : shortcut == null
                  ? Text(
                      '未设置',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  : NativeGlassKeycaps(tokens: shortcutTokens(shortcut)),
            ),
          ),
        ),
      ),
    );
  }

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
            NativeGlassSurface(
              material: true,
              child: TextButton(
                onPressed: onRetest,
                child: const Text('重新测试'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
