part of '../screenshot_app.dart';

extension _OpenedImageControls on _ScreenshotAppState {
  Widget _buildOpenedImageBar(
    BuildContext context,
    Map<String, VoidCallback?> actions,
  ) {
    final brushMode = _session.styleBrushMode;
    final isMosaic =
        _session.tool == ScreenshotTool.brush && brushMode == ShapeMode.mosaic;
    return ResultWindowBar(
      leading: [
        ResultIconButton(
          buttonKey: const Key(ScreenshotActions.rect),
          icon: LucideIcons.square,
          tooltip: '图形',
          selected: _session.tool == ScreenshotTool.rect,
          onPressed: actions[ScreenshotActions.rect],
        ),
        ResultIconButton(
          buttonKey: const Key(ScreenshotActions.arrow),
          icon: LucideIcons.arrowUpRight,
          tooltip: '箭头',
          selected: _session.tool == ScreenshotTool.arrow,
          onPressed: actions[ScreenshotActions.arrow],
        ),
        ResultIconButton(
          buttonKey: const Key(ScreenshotActions.text),
          icon: LucideIcons.type,
          tooltip: '文字',
          selected: _session.tool == ScreenshotTool.text,
          onPressed: actions[ScreenshotActions.text],
        ),
        ResultIconButton(
          buttonKey: const Key(ScreenshotActions.brush),
          icon: LucideIcons.brush,
          tooltip: '画笔',
          selected: _session.tool == ScreenshotTool.brush && !isMosaic,
          onPressed: _session.busy
              ? null
              : () => _session.chooseBrushTool(mosaic: false),
        ),
        ResultIconButton(
          buttonKey: const Key('${ScreenshotActions.brushPrefix}mosaic-tool'),
          icon: LucideIcons.grid,
          tooltip: '马赛克',
          selected: isMosaic,
          onPressed: _session.busy
              ? null
              : () => _session.chooseBrushTool(mosaic: true),
        ),
        const ResultBarDivider(),
        ResultIconButton(
          buttonKey: const Key('screenshot-undo'),
          icon: LucideIcons.undo2,
          tooltip: '撤销',
          onPressed: !_session.busy && _session.document.canUndo
              ? _session.document.undo
              : null,
        ),
        ResultIconButton(
          buttonKey: const Key('screenshot-redo'),
          icon: LucideIcons.redo2,
          tooltip: '重做',
          onPressed: !_session.busy && _session.document.canRedo
              ? _session.document.redo
              : null,
        ),
      ],
      trailing: [
        ResultTextButton(
          buttonKey: const Key(ScreenshotActions.ocrCopy),
          label: '识别文字',
          icon: LucideIcons.scanText,
          onPressed: actions[ScreenshotActions.ocrCopy],
          busy: _session.busy && _session.busyId == ScreenshotActions.ocrCopy,
        ),
        ResultTextButton(
          buttonKey: const Key(ScreenshotActions.ocrTranslate),
          label: '翻译',
          icon: LucideIcons.languages,
          onPressed: actions[ScreenshotActions.ocrTranslate],
          busy:
              _session.busy &&
              _session.busyId == ScreenshotActions.ocrTranslate,
        ),
        ResultTextButton(
          buttonKey: const Key(ScreenshotActions.pin),
          label: '贴图',
          icon: LucideIcons.pin,
          onPressed: actions[ScreenshotActions.pin],
          busy: _session.busy && _session.busyId == ScreenshotActions.pin,
        ),
        const ResultBarDivider(),
        ResultTextButton(
          buttonKey: const Key(ScreenshotActions.copy),
          label: '复制',
          icon: LucideIcons.copy,
          onPressed: actions[ScreenshotActions.copy],
          busy: _session.busy && _session.busyId == ScreenshotActions.copy,
        ),
        ResultTextButton(
          buttonKey: const Key(ScreenshotActions.save),
          label: '保存',
          icon: LucideIcons.save,
          primary: true,
          onPressed: actions[ScreenshotActions.save],
          busy: _session.busy && _session.busyId == ScreenshotActions.save,
        ),
      ],
    );
  }

  List<Widget> _buildOpenedImageTray(
    BuildContext context,
    Map<String, VoidCallback?> actions,
  ) {
    final styleTool = _session.styleTool;
    final brushMode = _session.styleBrushMode;
    final items = <Widget>[];
    var anchorIndex = -1;

    void addItem(
      String id,
      IconData? icon, {
      bool selected = false,
      Widget? glyph,
    }) {
      if (items.isNotEmpty) {
        items.add(const SizedBox(width: ToolbarGrid.buttonGap));
      }
      items.add(
        ResultIconButton(
          buttonKey: Key(id),
          icon: icon,
          glyph: glyph,
          tooltip: ScreenshotActions.labels[id] ?? id,
          compact: true,
          selected: selected,
          onPressed: actions[id],
        ),
      );
    }

    void addDivider() {
      if (items.isEmpty) return;
      final dark = Theme.of(context).brightness == Brightness.dark;
      items.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: SizedBox(
            width: 1,
            height: 16,
            child: ColoredBox(color: AppColors.hairline(dark)),
          ),
        ),
      );
    }

    switch (styleTool) {
      case ScreenshotTool.rect:
        anchorIndex = 1;
        addItem(
          '${ScreenshotActions.shapePrefix}rectangle',
          LucideIcons.square,
          selected: _session.styleShape == ShapeVariant.rectangle,
        );
        addItem(
          '${ScreenshotActions.shapePrefix}circle',
          LucideIcons.circle,
          selected: _session.styleShape == ShapeVariant.circle,
        );
        addItem(
          '${ScreenshotActions.shapePrefix}filledRectangle',
          null,
          glyph: const ShapeFillIcon(circle: false),
          selected: _session.styleShape == ShapeVariant.filledRectangle,
        );
        addItem(
          '${ScreenshotActions.shapePrefix}filledCircle',
          null,
          glyph: const ShapeFillIcon(circle: true),
          selected: _session.styleShape == ShapeVariant.filledCircle,
        );
        addDivider();
        addItem(ScreenshotActions.palette, LucideIcons.palette);
        if (!_session.styleShape.filled) {
          addItem(ScreenshotActions.width, LucideIcons.slidersHorizontal);
        }
      case ScreenshotTool.arrow:
        anchorIndex = 2;
        addItem(ScreenshotActions.palette, LucideIcons.palette);
        addItem(ScreenshotActions.width, LucideIcons.slidersHorizontal);
      case ScreenshotTool.text:
        anchorIndex = 3;
        addItem(ScreenshotActions.palette, LucideIcons.palette);
        if (actions.containsKey(ScreenshotActions.sizeDown)) {
          addItem(ScreenshotActions.sizeDown, LucideIcons.aArrowDown);
        }
        if (actions.containsKey(ScreenshotActions.sizeUp)) {
          addItem(ScreenshotActions.sizeUp, LucideIcons.aArrowUp);
        }
      case ScreenshotTool.brush:
        if (brushMode == ShapeMode.mosaic) {
          anchorIndex = 5;
          addItem(ScreenshotActions.width, LucideIcons.slidersHorizontal);
        } else {
          anchorIndex = 4;
          addItem(
            '${ScreenshotActions.brushPrefix}solid',
            LucideIcons.brush,
            selected: brushMode == ShapeMode.solid,
          );
          addItem(
            '${ScreenshotActions.brushPrefix}highlighter',
            LucideIcons.highlighter,
            selected: brushMode == ShapeMode.highlighter,
          );
          addDivider();
          addItem(ScreenshotActions.palette, LucideIcons.palette);
          addItem(ScreenshotActions.width, LucideIcons.slidersHorizontal);
        }
      default:
        return const [];
    }
    if (items.isEmpty || anchorIndex < 0) return const [];
    const step = ToolbarGrid.buttonSize + ToolbarGrid.buttonGap;
    final anchorCenterX =
        GlassMetrics.space12 + anchorIndex * step + GlassMetrics.hitSize / 2;
    const trayLeft = GlassMetrics.space12;
    return [
      Positioned(
        key: const Key('opened-image-upward-tray'),
        left: trayLeft,
        bottom: GlassMetrics.resultBarHeight + GlassMetrics.space8,
        child: ResultUpwardTray(
          anchorCenterX: anchorCenterX - trayLeft,
          children: items,
        ),
      ),
    ];
  }
}
