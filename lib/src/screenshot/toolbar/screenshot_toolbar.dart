part of '../screenshot_app.dart';

extension _ScreenshotToolbar on _ScreenshotAppState {
  Widget _buildToolbar(
    BuildContext context,
    Axis axis,
    int perLine,
    ValueChanged<Offset> onToolbarDrag,
  ) {
    var dragHandlePlaced = false;
    final actions = _session.toolbarActions();
    final cross = axis == Axis.horizontal ? Axis.vertical : Axis.horizontal;
    final colors = Theme.of(context).colorScheme;
    final icons = <String, IconData>{
      ...ScreenshotActions.icons,
      ScreenshotActions.close: LucideIcons.x,
      ScreenshotActions.confirm: LucideIcons.check,
      '${ScreenshotActions.shapePrefix}arrow': LucideIcons.arrowUpRight,
      ScreenshotActions.palette: LucideIcons.palette,
      ScreenshotActions.width: LucideIcons.slidersHorizontal,
      ScreenshotActions.sizeDown: LucideIcons.aArrowDown,
      ScreenshotActions.sizeUp: LucideIcons.aArrowUp,
      ScreenshotActions.reveal: LucideIcons.folderOpen,
      '${ScreenshotActions.shapePrefix}rectangle': LucideIcons.square,
      '${ScreenshotActions.shapePrefix}circle': LucideIcons.circle,
      '${ScreenshotActions.brushPrefix}solid': LucideIcons.brush,
      '${ScreenshotActions.brushPrefix}mosaic': LucideIcons.grid,
      '${ScreenshotActions.brushPrefix}highlighter': LucideIcons.highlighter,
    };
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduced = AppMotion.reduced(context);
    Widget button(
      String id, {
      bool compact = false,
      bool raised = false,
      String? keyLabel,
    }) {
      final selected =
          id == _session.activeId ||
          id == _session.group ||
          id == '${ScreenshotActions.shapePrefix}${_session.styleShape.name}' ||
          id ==
              '${ScreenshotActions.brushPrefix}${_session.styleBrushMode.name}';
      final accentFill = NativeGlassTheme.accentFillOf(context);
      final onAccent = NativeGlassTheme.onAccentOf(context);
      final size = compact ? ToolbarGrid.trayButton : ToolbarGrid.buttonSize;
      final radius = compact ? ToolbarGrid.trayButtonRadius : 8.0;
      final line = (dark ? Colors.white : Colors.black).withValues(alpha: 0.10);
      final iconButton = AppTooltip(
        message: [
          ScreenshotActions.labels[id]!,
          ?_session.toolbar.shortcutLabel(id),
          if (_session.returnsToSelection(id)) '· 再点一次返回选择',
        ].join(' '),
        child: Semantics(
          selected: selected,
          child: SizedBox(
            width: size,
            height: size,
            child: IconButton(
              key: Key(id),
              onPressed: actions[id],
              style: ButtonStyle(
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                backgroundColor: const WidgetStatePropertyAll(
                  Colors.transparent,
                ),
                foregroundColor: WidgetStatePropertyAll(switch (id) {
                  ScreenshotActions.close => AppColors.error(dark),
                  ScreenshotActions.confirm => AppColors.success(dark),
                  _ => selected ? onAccent : colors.onSurface,
                }),
                shape: WidgetStatePropertyAll(
                  RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(radius),
                  ),
                ),
              ),
              icon: switch (id) {
                '${ScreenshotActions.shapePrefix}filledRectangle' =>
                  ShapeFillIcon(circle: false, size: compact ? 14 : 16),
                '${ScreenshotActions.shapePrefix}filledCircle' => ShapeFillIcon(
                  circle: true,
                  size: compact ? 14 : 16,
                ),
                '${ScreenshotActions.shapePrefix}step' => ScreenshotActionIcon(
                  id,
                  size: compact ? 14 : 16,
                ),
                _ => LineIcon(
                  icons[id] ?? LucideIcons.circleDot,
                  size: compact ? 14 : 16,
                ),
              },
            ),
          ),
        ),
      );
      final face = AnimatedContainer(
        duration: reduced ? Duration.zero : GlassMetrics.transition,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, raised && !reduced ? -1 : 0, 0),
        foregroundDecoration: raised && !selected
            ? ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(radius),
                  side: BorderSide(color: line, width: 0.5),
                ),
              )
            : null,
        decoration: ShapeDecoration(
          color: selected
              ? accentFill
              : raised
              ? (dark ? AppColors.raisedButtonDark : Colors.white)
              : Colors.transparent,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
          shadows: raised
              ? const [
                  BoxShadow(
                    color: AppColors.raisedButtonShadow,
                    blurRadius: 6,
                    offset: Offset(0, 3),
                  ),
                ]
              : const [],
        ),
        child: Stack(
          children: [
            NativeGlassButtonFeedback(
              radius: radius,
              enabled: actions[id] != null,
              child: iconButton,
            ),
            if (raised && keyLabel != null)
              Positioned(
                top: 2,
                right: 2,
                child: IgnorePointer(
                  child: Text(
                    keyLabel,
                    style: TextStyle(
                      fontSize: GlassMetrics.badgeFont,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: selected ? onAccent : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
      final ring = BusyRing(
        active: _session.busy && id == _session.busyId,
        color: NativeGlassTheme.accentOf(context),
        radius: radius + MotionMetrics.busyRingOutset,
        child: face,
      );
      final highlighted = InviteCue(
        active: _session.highlightedActions.contains(id),
        radius: radius,
        color: NativeGlassTheme.accentOf(context),
        child: ring,
      );
      final anchored = id == ScreenshotActions.sticker
          ? KeyedSubtree(key: _stickerAnchor, child: highlighted)
          : highlighted;
      return KeyedSubtree(
        key: _buttonKeys.putIfAbsent(id, GlobalKey.new),
        child: anchored,
      );
    }

    final blockColor = AppColors.panel(dark);
    final trayColor = AppColors.tray(dark);

    ShapeDecoration panel(Color color, double radius, double lift) =>
        ShapeDecoration(
          color: color,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(radius),
            side: BorderSide(color: AppColors.trayEdge(dark), width: 0.5),
          ),
          shadows: [
            BoxShadow.lerp(
              const BoxShadow(
                color: AppColors.floatingShadow,
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
              const BoxShadow(
                color: AppColors.trayShadow,
                blurRadius: 30,
                offset: Offset(0, 12),
              ),
              lift,
            )!,
          ],
        );
    final liftDuration = reduced
        ? Duration.zero
        : MotionMetrics.iconSwitchDuration;

    Widget lifted(Color color, double radius, Widget child) =>
        TweenAnimationBuilder<double>(
          tween: Tween(end: _session.toolbarLifted ? 1.0 : 0.0),
          duration: liftDuration,
          builder: (context, lift, child) => DecoratedBox(
            decoration: panel(color, radius, lift),
            child: child,
          ),
          child: child,
        );

    Widget block(Widget child) => lifted(
      blockColor,
      ToolbarGrid.blockRadius,
      Padding(
        padding: const EdgeInsets.all(ToolbarGrid.blockPadding),
        child: child,
      ),
    );

    Widget groupOf(
      ToolbarCells group, {
      bool compact = false,
      ToolbarMotionState? motion,
    }) {
      final size = compact ? ToolbarGrid.trayButton : ToolbarGrid.buttonSize;
      final raised =
          group.modifiers != null && group.modifiers == _session.heldModifiers;
      final cells = [
        for (final id in group.cells)
          if (id == ToolbarLayout.busyCell)
            BusyRing(
              key: const Key(ToolbarLayout.busyCell),
              active: true,
              color: NativeGlassTheme.accentOf(context),
              child: SizedBox(width: size, height: size),
            )
          else
            button(
              id,
              compact: compact,
              raised: raised,
              keyLabel: raised
                  ? _session.toolbar.shortcutLabel(id, includeModifiers: false)
                  : null,
            ),
      ];
      final isClosing = group.key.startsWith(ToolbarLayout.closingPrefix);
      final isChildren = group.key.startsWith(ToolbarLayout.childrenPrefix);
      final isAttributes = group.key.startsWith(ToolbarLayout.attributesPrefix);
      final parent = isClosing
          ? _session.closingTray?.parent
          : isChildren
          ? _session.group
          : isAttributes
          ? (_session.group ?? _session.activeId)
          : null;
      if (parent != null) {
        final kind = isClosing
            ? (_session.closingTray?.kind ?? 'children')
            : isChildren
            ? 'children'
            : 'attributes';
        final chunkIndex = group.key.split('-').last;
        return LiquidSplit(
          key: ValueKey('liquid-$parent-$kind-$chunkIndex'),
          flexKey: Key(group.key),
          axis: axis,
          items: cells,
          anchor: _buttonKeys.putIfAbsent(parent, GlobalKey.new),
          color: NativeGlassTheme.accentOf(context),
          collapsing: isClosing,
          onCollapsed: () {
            _session.clearClosingTray();
          },
        );
      }
      final row = Flex(
        key: Key(group.key),
        direction: axis,
        mainAxisSize: MainAxisSize.min,
        spacing: ToolbarGrid.buttonGap,
        children: cells,
      );
      if (group.modifiers == null) {
        return BouncyPresence(
          key: ValueKey('presence-${group.key}'),
          fromScale: 0.90,
          child: block(row),
        );
      }
      final label = ToolbarModifiers.label(group.modifiers!);
      final hint = SizedBox(
        width: axis == Axis.horizontal
            ? ToolbarGrid.hintExtent
            : ToolbarGrid.buttonSize,
        height: axis == Axis.horizontal
            ? ToolbarGrid.buttonSize
            : ToolbarGrid.hintExtent,
        child: label.isEmpty
            ? Center(
                child: DecoratedBox(
                  key: Key('toolbar-hint-${group.key}'),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: colors.onSurfaceVariant,
                      width: ToolbarGrid.tabKeycapBorder,
                    ),
                    borderRadius: BorderRadius.circular(
                      ToolbarGrid.tabKeycapRadius,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2.5,
                      vertical: 2,
                    ),
                    child: Text(
                      'tab',
                      style: TextStyle(
                        fontSize: ToolbarGrid.tabKeycapFont,
                        height: 1,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              )
            : Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    key: Key('toolbar-hint-${group.key}'),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: ToolbarGrid.hintFont,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
      );
      final hintControl = !dragHandlePlaced
          ? ToolbarDragHandle(
              key: ValueKey('toolbar-drag-handle-${_session.capture['id']}'),
              tooltip: ToolbarLayout.grid(_session.toolbar).isEmpty
                  ? '拖动移动工具栏'
                  : _session.toolbarExpanded
                  ? '拖动移动工具栏，双击图标或按 Tab 收起为常用工具栏'
                  : '拖动移动工具栏，双击图标或按 Tab 展开完整工具栏',
              lifted: _session.toolbarLifted,
              extent: axis == Axis.horizontal
                  ? const Size(ToolbarGrid.hintExtent, ToolbarGrid.buttonSize)
                  : const Size(ToolbarGrid.buttonSize, ToolbarGrid.hintExtent),
              duration: liftDuration,
              hint: hint,
              grip: LineIcon(
                LucideIcons.gripVertical,
                size: 14,
                color: colors.onSurfaceVariant,
              ),
              onLift: _session.setToolbarLifted,
              onDrag: onToolbarDrag,
              onDoubleTap: _session.toggleToolbarExpanded,
            )
          : hint;
      dragHandlePlaced = true;
      final framed = block(
        AnimatedOpacity(
          opacity: _session.heldModifiers != 0 && !raised ? 0.4 : 1,
          duration: reduced ? Duration.zero : GlassMetrics.transition,
          child: Flex(
            direction: axis,
            mainAxisSize: MainAxisSize.min,
            spacing: ToolbarGrid.buttonGap,
            children: [hintControl, if (cells.isNotEmpty) row],
          ),
        ),
      );
      if (motion == null) return framed;
      if (group.key == ToolbarLayout.favoritesKey) {
        return motion.favorites(framed);
      }
      return motion.gridBlock(group.key, framed);
    }

    Widget captureButton(
      String label,
      Widget icon,
      VoidCallback? action, {
      bool selected = false,
    }) {
      final accentFill = NativeGlassTheme.accentFillOf(context);
      final onAccent = NativeGlassTheme.onAccentOf(context);
      const radius = ToolbarGrid.trayButtonRadius;
      return DecoratedBox(
        decoration: ShapeDecoration(
          color: selected ? accentFill : Colors.transparent,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
        child: NativeGlassButtonFeedback(
          radius: radius,
          enabled: !_session.busy && action != null,
          child: SizedBox.square(
            dimension: ToolbarGrid.trayButton,
            child: MergeSemantics(
              child: Semantics(
                label: label,
                selected: selected,
                child: AppTooltip(
                  message: label,
                  child: IconButton(
                    onPressed: _session.busy ? null : action,
                    icon: icon,
                    style: ButtonStyle(
                      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                      backgroundColor: const WidgetStatePropertyAll(
                        Colors.transparent,
                      ),
                      foregroundColor: WidgetStatePropertyAll(
                        selected ? onAccent : colors.onSurface,
                      ),
                      shape: WidgetStatePropertyAll(
                        RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(radius),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final stripSpecs = _session.strips;

    Widget captureRow(String key, List<Widget> children) {
      final anchorId = stripSpecs[key]!.anchor;
      return LiquidSplit(
        key: ValueKey('liquid-strip-$anchorId-$key'),
        flexKey: Key(key),
        axis: axis,
        scrollable: true,
        items: children,
        anchor: _buttonKeys.putIfAbsent(anchorId, GlobalKey.new),
        color: NativeGlassTheme.accentOf(context),
      );
    }

    final beautify = _session.beautify;
    final beautifyMenuFlat = ShapeDecoration(
      color: Colors.transparent,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(ToolbarGrid.trayButtonRadius),
      ),
    );
    final beautifyControls = <Widget>[
      if (_session.beautifyExpanded) ...[
        captureButton(
          '背景',
          beautify == null
              ? const LineIcon(LucideIcons.ban, size: 14)
              : Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: beautify.background.gradient == null
                        ? beautify.background.color
                        : null,
                    gradient: switch (beautify.background.gradient) {
                      final gradient? => LinearGradient(
                        colors: [beautify.background.color, gradient.end],
                      ),
                      null => null,
                    },
                  ),
                ),
          _editBeautifyBackground,
          selected: beautify != null,
        ),
        SizedBox(
          width: BeautifyMetrics.paddingMenuWidth,
          height: ToolbarGrid.trayButton,
          child: NativeGlassMenuButton<double>(
            value: beautify?.padding ?? BeautifyMetrics.defaultPadding,
            dense: true,
            flat: beautifyMenuFlat,
            items: {
              for (final value in BeautifyMetrics.paddings)
                value: '内边距 ${value.round()}',
            },
            onChanged: beautify == null ? null : _session.setBeautifyPadding,
          ),
        ),
        SizedBox(
          width: BeautifyMetrics.radiusMenuWidth,
          height: ToolbarGrid.trayButton,
          child: NativeGlassMenuButton<double>(
            value: beautify?.cornerRadius ?? BeautifyMetrics.roundRadius,
            dense: true,
            flat: beautifyMenuFlat,
            items: {
              BeautifyMetrics.squareRadius: '直角',
              BeautifyMetrics.roundRadius: '圆角',
            },
            onChanged: beautify == null
                ? null
                : _session.setBeautifyCornerRadius,
          ),
        ),
      ],
    ];
    final strips = <String, Widget>{
      if (beautifyControls.isNotEmpty)
        'screenshot-beautify-row': captureRow(
          'screenshot-beautify-row',
          beautifyControls,
        ),
      if (_session.expandedRow == ToolbarExpandedRow.ratio)
        'ratio-row': captureRow('ratio-row', [
          for (final preset in CropMetrics.ratios)
            captureButton(
              preset.label == '自由' ? '自由比例' : '比例 ${preset.label}',
              Text(
                preset.label,
                style: const TextStyle(fontSize: CropMetrics.ratioFontSize),
              ),
              () => _session.chooseRatio(preset.ratio),
              selected: _session.cropRatio == preset.ratio,
            ),
        ]),
      if (_session.recordingExpanded && _session.tool == ScreenshotTool.crop)
        'recording-targets-row': captureRow('recording-targets-row', [
          for (final target in const {
            CaptureTarget.region: ('当前选区', LucideIcons.crop),
            CaptureTarget.application: ('窗口', LucideIcons.layoutGrid),
            CaptureTarget.display: ('全屏', LucideIcons.monitor),
          }.entries)
            (() {
              final button = captureButton(
                target.value.$1,
                LineIcon(target.value.$2, size: 14),
                () => _session.selectRecordingTarget(target.key),
                selected: _session.recordingTarget == target.key,
              );
              return target.key == CaptureTarget.application
                  ? KeyedSubtree(
                      key: _buttonKeys.putIfAbsent(
                        'recording-target-application',
                        GlobalKey.new,
                      ),
                      child: button,
                    )
                  : button;
            })(),
          MenuAnchor(
            style: NativeGlassMenuPanel.anchorStyle,
            menuChildren: [
              NativeGlassMenuPanel(
                children: [
                  for (final delay in RecordingOptions.delays)
                    NativeGlassMenuItem(
                      label: delay == 0 ? '不延时' : '延时 $delay 秒',
                      checked: delay == _session.recordingDelay,
                      onPressed: () => _session.saveRecordingOptions(
                        delay: delay,
                        clickEffectEnabled:
                            _session.recordingClickEffectEnabled,
                      ),
                    ),
                  const NativeGlassMenuDivider(),
                  NativeGlassMenuItem(
                    label: '包含点击特效',
                    checked: _session.recordingClickEffectEnabled,
                    onPressed:
                        _session.recordingTarget == CaptureTarget.application
                        ? null
                        : () => _session.saveRecordingOptions(
                            delay: _session.recordingDelay,
                            clickEffectEnabled:
                                !_session.recordingClickEffectEnabled,
                          ),
                  ),
                ],
              ),
            ],
            builder: (context, controller, _) => captureButton(
              _session.recordingDelay == 0
                  ? '录制选项'
                  : '录制选项：延时 ${_session.recordingDelay} 秒',
              const LineIcon(LucideIcons.sliders, size: 14),
              () => controller.isOpen ? controller.close() : controller.open(),
              selected: controller.isOpen,
            ),
          ),
          if (_session.supports(PlatformCapability.liveTranslation))
            InviteCue(
              active:
                  _session.highlightedActions.contains(
                    ScreenshotActions.live,
                  ) &&
                  !_session.liveTranslation,
              radius: ToolbarGrid.trayButtonRadius,
              color: NativeGlassTheme.accentOf(context),
              child: captureButton(
                '实时翻译',
                const LineIcon(LucideIcons.captions, size: 14),
                _session.toggleLiveTranslation,
                selected: _session.liveTranslation,
              ),
            ),
          InviteCue(
            active:
                _session.highlightedActions.contains(ScreenshotActions.live) &&
                _session.liveTranslation,
            radius: ToolbarGrid.trayButtonRadius,
            color: NativeGlassTheme.accentOf(context),
            child: captureButton(
              _session.liveExpanded ? '开始实时翻译' : '开始录制',
              const LineIcon(LucideIcons.circleDot, size: 14),
              _session.canStartRecording ? _session.startRecording : null,
            ),
          ),
          captureButton(
            _session.liveExpanded ? '取消实时翻译' : '取消录制',
            const LineIcon(LucideIcons.x, size: 14),
            _session.cancelRecording,
          ),
        ]),
      if (_session.recordingExpanded &&
          _session.tool == ScreenshotTool.crop &&
          _session.recordingTarget == CaptureTarget.application)
        'recording-applications-row': captureRow('recording-applications-row', [
          if (_session.loadingApplications)
            const SizedBox(
              width: ToolbarGrid.trayButton,
              height: ToolbarGrid.trayButton,
              child: LineIcon(LucideIcons.hourglass, size: 14),
            ),
          for (final app in _session.recordingApplications)
            captureButton(
              app['name'] as String,
              app['icon'] is Uint8List
                  ? Image.memory(
                      app['icon'] as Uint8List,
                      width: 14,
                      height: 14,
                    )
                  : const LineIcon(
                      LucideIcons.layoutGrid,
                      size: 14,
                      semanticLabel: '应用图标不可用',
                    ),
              _session.loadingApplications
                  ? null
                  : () => _session.chooseRecordingApplication(app),
              selected:
                  _session.recordingApplication?['applicationID'] ==
                  app['applicationID'],
            ),
        ]),
    };
    final line = (dark ? Colors.white : Colors.black).withValues(alpha: 0.10);
    Widget separator() => Padding(
      padding: axis == Axis.horizontal
          ? const EdgeInsets.symmetric(horizontal: ToolbarGrid.traySeparatorGap)
          : const EdgeInsets.symmetric(vertical: ToolbarGrid.traySeparatorGap),
      child: Center(
        child: SizedBox(
          width: axis == Axis.horizontal ? 1 : ToolbarGrid.traySeparatorLength,
          height: axis == Axis.horizontal ? ToolbarGrid.traySeparatorLength : 1,
          child: ColoredBox(color: line),
        ),
      ),
    );

    Widget tray(ToolbarLine row) {
      final strip = row.strip != null;
      final children = <Widget>[];
      for (final (index, group) in row.groups.indexed) {
        if (index > 0) children.add(separator());
        children.add(groupOf(group, compact: true));
      }
      final body = lifted(
        trayColor,
        ToolbarGrid.trayRadius,
        Padding(
          padding: const EdgeInsets.all(ToolbarGrid.trayPadding),
          child: strip
              ? strips[row.strip]!
              : Flex(
                  direction: axis,
                  mainAxisSize: MainAxisSize.min,
                  children: children,
                ),
        ),
      );
      final caret = row.caret! - ToolbarGrid.trayCaretWidth / 2;
      final pointer = Positioned(
        left: axis == Axis.horizontal ? caret : -ToolbarGrid.trayCaretHeight,
        top: axis == Axis.horizontal ? -ToolbarGrid.trayCaretHeight : caret,
        child: CustomPaint(
          size: axis == Axis.horizontal
              ? const Size(
                  ToolbarGrid.trayCaretWidth,
                  ToolbarGrid.trayCaretHeight,
                )
              : const Size(
                  ToolbarGrid.trayCaretHeight,
                  ToolbarGrid.trayCaretWidth,
                ),
          painter: ToolbarTrayCaret(color: trayColor, axis: axis),
        ),
      );
      return Flex(
        direction: axis,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: axis == Axis.horizontal ? row.indent : null,
            height: axis == Axis.horizontal ? null : row.indent,
          ),
          Flexible(
            child: Stack(clipBehavior: Clip.none, children: [body, pointer]),
          ),
        ],
      );
    }

    return ToolbarMotion(
      key: _toolbarMotion,
      ghostBuilder: groupOf,
      builder: (context, motion) {
        dragHandlePlaced = false;
        return Flex(
          key: const Key('screenshot-toolbar'),
          direction: cross,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: ToolbarGrid.lineGap,
          children: [
            for (final row in _session.toolbarLines(actions, perLine))
              SizedBox(
                width: axis == Axis.vertical
                    ? ToolbarLayout.lineThickness(row)
                    : null,
                height: axis == Axis.horizontal
                    ? ToolbarLayout.lineThickness(row)
                    : null,
                child: row.strip != null || ToolbarLayout.isTray(row)
                    ? tray(row)
                    : Flex(
                        direction: axis,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: ToolbarGrid.blockGap,
                        children: [
                          if (row.groups.last.key ==
                              ToolbarLayout.confirmKey) ...[
                            Flexible(
                              child: SingleChildScrollView(
                                primary: false,
                                scrollDirection: axis,
                                child: Flex(
                                  direction: axis,
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: ToolbarGrid.blockGap,
                                  children: [
                                    for (final group in row.groups.take(
                                      row.groups.length - 1,
                                    ))
                                      groupOf(group, motion: motion),
                                  ],
                                ),
                              ),
                            ),
                            groupOf(row.groups.last),
                          ] else
                            for (final group in row.groups)
                              groupOf(group, motion: motion),
                        ],
                      ),
              ),
          ],
        );
      },
    );
  }
}
