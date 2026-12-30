part of 'screenshot_session.dart';

extension ScreenshotSessionToolbar on ScreenshotSession {
  List<ToolbarLine> toolbarLines(
    Map<String, VoidCallback?> actions,
    int perLine,
  ) => ToolbarLayout.lines(
    toolbar: _toolbar,
    expanded: _toolbarExpanded,
    children: _visibleChildren,
    attributes: ToolbarRules.attributeIds(actions.keys),
    anchor: group ?? activeId,
    closing: _trays.closing,
    reveal: actions.containsKey(ScreenshotActions.reveal),
    busy: _busy,
    busyId: _busyId,
    strips: strips,
    perLine: perLine,
  );

  ToolbarExtent lineLengths(Map<String, VoidCallback?> actions, int perLine) =>
      ToolbarLayout.extent(toolbarLines(actions, perLine), strips);

  void syncTrays({
    required bool reduced,
    required Map<String, VoidCallback?> actions,
  }) {
    _trays = ToolbarRules.syncTrays(
      _trays,
      reduced: reduced,
      active: activeId,
      group: group,
      children: _visibleChildren,
      attributes: ToolbarRules.attributeIds(actions.keys),
      hasStrips: strips.isNotEmpty,
      toolbar: _toolbar,
    );
  }

  void clearClosingTray() {
    _trays = (
      closing: null,
      open: _trays.open,
      lastActiveId: _trays.lastActiveId,
    );
    _changed();
  }

  void _setFeedback(
    String? message, {
    ToolbarFeedbackTone tone = ToolbarFeedbackTone.neutral,
    bool autoDismiss = true,
    bool awaitsRepeat = false,
  }) {
    _feedback = ToolbarFeedbackRules.show(
      _feedback,
      message,
      tone: tone,
      autoDismiss: autoDismiss,
      awaitsRepeat: awaitsRepeat,
    );
    _scheduleFeedbackDismiss();
  }

  void _showError(String? message, {bool autoDismiss = true}) => _setFeedback(
    message,
    tone: ToolbarFeedbackTone.error,
    autoDismiss: autoDismiss,
  );

  void _scheduleFeedbackDismiss() {
    _feedbackTimer?.cancel();
    final after = ToolbarFeedbackRules.dismissAfter(_feedback);
    if (after == null) return;
    _feedbackTimer = Timer(after, () {
      if (_disposed) return;
      _feedback = ToolbarFeedbackState.hidden;
      _changed();
    });
  }

  void hoverFeedback(bool hovered) {
    if (_feedback.hovered == hovered) return;
    _feedback = ToolbarFeedbackRules.hover(_feedback, hovered);
    if (!_feedback.failed) return;
    if (hovered) {
      _feedbackTimer?.cancel();
    } else {
      _scheduleFeedbackDismiss();
    }
  }

  void dismissFeedback() {
    if (_feedback.message == null) return;
    _setFeedback(null);
    _changed();
  }

  void _showSuccess(String message) {
    _setFeedback(message, tone: ToolbarFeedbackTone.success);
    _changed();
  }

  void setToolbarLifted(bool lifted) {
    _toolbarLifted = lifted;
    _changed();
  }

  void toggleToolbarExpanded() => _setToolbarExpanded(!_toolbarExpanded);

  void _setToolbarExpanded(bool expand) {
    if (expand == _toolbarExpanded || isOpenedImage) return;
    if (expand && ToolbarLayout.grid(_toolbar).isEmpty) return;
    hooks.prepareToolbarMotion(expand);
    _toolbarExpanded = expand;
    _changed();
  }

  bool runToolbarSlot(int modifiers, int digit) {
    final action = _toolbar.actionAt(modifiers, digit);
    if (action == null) return false;
    if (modifiers != 0 && !_toolbarExpanded) _setToolbarExpanded(true);
    toolbarActions()[action]?.call();
    return true;
  }

  void _toggleRow(ToolbarExpandedRow row, {required bool crop}) {
    if (crop) _tool = ScreenshotTool.crop;
    _expandedRow = _expandedRow == row ? null : row;
    if (crop) {
      _shapeSelection = null;
      _selectedTextId = null;
    }
    _changed();
    _syncPreviews();
  }

  void _chooseTool(String id, ScreenshotTool value) {
    if (_textInputOpen) commitText();
    _tool = activeId == id
        ? ScreenshotTool.cursor
        : value == ScreenshotTool.rect
        ? _drawing.shape.tool
        : value;
    _expandedRow = null;
    _ruler = null;
    picker.value = null;
    _syncPreviews();
    _recordingApplication = null;
    _shapeSelection = null;
    _selectedTextId = null;
    _changed();
  }

  Map<String, VoidCallback?> toolbarActions() {
    final showDrawingAttributes = !beautifyExpanded;
    final selected = selectedText;
    final textControls =
        showDrawingAttributes &&
        (_tool == ScreenshotTool.text ||
            (selected != null && selected.kind == AnnotationKind.text));
    final styleTool = this.styleTool;
    final media = _capture['canCaptureMedia'] == true;
    final hasImage = document.hasImage;
    final actions = <String, VoidCallback?>{
      ScreenshotActions.record: media
          ? () => _toggleRow(ToolbarExpandedRow.recording, crop: true)
          : null,
      ScreenshotActions.scrolling: media
          ? () => _prepareCapture(CaptureTarget.region, scrolling: true)
          : null,
      if (showDrawingAttributes &&
          (styleTool == ScreenshotTool.rect ||
              styleTool == ScreenshotTool.step ||
              styleTool == ScreenshotTool.arrow))
        for (final shape in _toolbar.visibleShapes)
          '${ScreenshotActions.shapePrefix}${shape.name}': () =>
              _chooseShape(shape),
      if (showDrawingAttributes && styleTool == ScreenshotTool.brush)
        for (final mode in ShapeMode.values)
          '${ScreenshotActions.brushPrefix}${mode.name}': () =>
              _chooseBrush(mode),
      if (showDrawingAttributes &&
          supportsDrawingColor(styleTool, styleBrushMode))
        ScreenshotActions.palette: () => hooks.editDrawingStyle(true),
      if (showDrawingAttributes &&
          supportsStrokeWidth(styleTool) &&
          !(styleTool == ScreenshotTool.rect && styleShape.filled))
        ScreenshotActions.width: () => hooks.editDrawingStyle(false),
      for (final entry in ToolbarRules.toolIds.entries)
        if (entry.value != ScreenshotTool.cursor)
          entry.key: () => _chooseTool(entry.key, entry.value),
      ScreenshotActions.beautify: hasImage
          ? () => _toggleRow(ToolbarExpandedRow.beautify, crop: false)
          : null,
      ScreenshotActions.ratio: hasImage
          ? () => _toggleRow(ToolbarExpandedRow.ratio, crop: true)
          : null,
      ScreenshotActions.pin: hasImage ? () => _export('pin') : null,
      ScreenshotActions.save: hasImage ? () => _export('save') : null,
      ScreenshotActions.copy: hasImage ? () => _export('copy') : null,
      ScreenshotActions.sticker: hasImage ? hooks.openStickerPanel : null,
      ScreenshotActions.ocrCopy: hasImage ? _showRecognizedText : null,
      ScreenshotActions.ocrTranslate: hasImage ? _translateOcr : null,
      ScreenshotActions.close: _nativeEscape,
      ScreenshotActions.confirm: hasImage ? confirm : null,
      if (textControls) ...{
        ScreenshotActions.sizeDown: () => _nudgeFontSize(-1),
        ScreenshotActions.sizeUp: () => _nudgeFontSize(1),
      },
      if (_savedPath != null) ScreenshotActions.reveal: _revealSaved,
    };
    if (_busy) {
      return actions.map(
        (id, action) =>
            MapEntry(id, id == ScreenshotActions.close ? action : null),
      );
    }
    if (_childrenRevealed) return actions;
    return actions.map(
      (id, action) => MapEntry(
        id,
        action == null ||
                id == ScreenshotActions.close ||
                id == ScreenshotActions.confirm
            ? action
            : () {
                final revealOnly =
                    activeId == id &&
                    ToolbarRules.visibleChildrenOf(_toolbar, id).isNotEmpty;
                _childrenRevealed = true;
                _changed();
                if (!revealOnly) action();
              },
      ),
    );
  }
}
