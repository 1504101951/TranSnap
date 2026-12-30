part of 'screenshot_session.dart';

extension ScreenshotSessionStyle on ScreenshotSession {
  DrawingStyleEdit beginStyleEdit() {
    final editingText = _textInputOpen;
    final selected = editingText ? _previewAnnotation : styleSelection;
    final tool = styleTool;
    final edit = (
      captureId: _capture['id'],
      editingText: editingText,
      selected: selected,
      tool: tool,
      initialFill:
          selected?.style.fill ??
          (tool == ScreenshotTool.rect && styleShape.filled
              ? _drawing.styleFor(ScreenshotTool.rect).fill
              : tool == ScreenshotTool.text
              ? _textStyle.fill
              : _nextStyle.fill),
      initialWidth: selected == null
          ? _nextStyle.strokeWidth
          : selected.strokeWidth / pixelRatio,
    );
    _dialogOpen = true;
    _setTextInput(true);
    return edit;
  }

  void finishStyleEdit(DrawingStyleEdit edit, Object? result) {
    _dialogOpen = false;
    if (!_isCurrent(edit.captureId)) return;
    _setTextInput(edit.editingText);
    if (edit.editingText) {
      hooks.focusText();
    } else {
      hooks.focusEditor();
    }
    if (result == null) return;
    final updateDefaults =
        edit.selected == null ||
        edit.editingText ||
        _shapeSelection == (id: edit.selected!.id, automatic: true);
    _applyStyleResult(edit, result, updateDefaults);
    _changed();
    if (updateDefaults && _editingTextId == null) {
      _persistDrawing();
    }
  }

  void _applyStyleResult(
    DrawingStyleEdit edit,
    Object result,
    bool updateDefaults,
  ) {
    if (edit.editingText && result is ColorFill) {
      _textStyle = _textStyle.copyWith(fill: result);
      _previewAnnotation = _previewAnnotation?.copyWith(
        style: _previewAnnotation!.style.copyWith(fill: result),
      );
      if (_editingTextId == null) {
        _drawing = _drawing.copyWith(
          tool: ScreenshotTool.text,
          style: _drawing.styles[ScreenshotTool.text]!.copyWith(fill: result),
        );
      }
      return;
    }
    final selected = edit.selected;
    if (selected != null) {
      final current = document.annotations
          .where((a) => a.id == selected.id)
          .firstOrNull;
      if (current == null) return;
      final style = current.style.copyWith(
        fill: result is ColorFill ? result : null,
        strokeWidth: result is double ? result * pixelRatio : null,
      );
      if (style.color != current.color ||
          style.gradient != current.style.gradient ||
          style.strokeWidth != current.strokeWidth) {
        document.updateAnnotation(current.copyWith(style: style));
      }
      if (!updateDefaults) return;
    }
    if (result is double) {
      _nextStyle = _nextStyle.copyWith(strokeWidth: result);
      return;
    }
    if (result is! ColorFill) return;
    if (edit.tool == ScreenshotTool.rect && styleShape.filled) {
      _drawing = _drawing.copyWith(
        tool: ScreenshotTool.rect,
        style: _drawing.styleFor(ScreenshotTool.rect).copyWith(fill: result),
      );
      return;
    }
    _nextStyle = _nextStyle.copyWith(fill: result);
    if (edit.tool == ScreenshotTool.text) {
      _textStyle = _textStyle.copyWith(fill: result);
    }
  }

  BeautifyEdit beginBeautifyEdit() {
    final current = _beautify;
    final preset = DrawingMetrics.gradients.first;
    _dialogOpen = true;
    _setTextInput(true);
    return (
      captureId: _capture['id'],
      current: current,
      initial:
          current?.background ??
          (color: preset.from, gradient: FillGradient(end: preset.to)),
      shadow: current?.shadow ?? true,
    );
  }

  void finishBeautifyEdit(BeautifyEdit edit, Object? result, bool shadow) {
    _dialogOpen = false;
    if (!_isCurrent(edit.captureId)) return;
    _setTextInput(false);
    hooks.focusEditor();
    if (result == false) {
      _beautify = null;
    } else if (result is ColorFill) {
      _beautify = (edit.current ?? BeautifyStyle(background: result)).copyWith(
        background: result,
        shadow: shadow,
      );
    }
    _changed();
  }

  void setBeautifyPadding(double value) {
    _beautify = _beautify?.copyWith(padding: value);
    _changed();
  }

  void setBeautifyCornerRadius(double value) {
    _beautify = _beautify?.copyWith(cornerRadius: value);
    _changed();
  }

  Object? beginStickerPanel() {
    _dialogOpen = true;
    _notifyTextInput(true);
    return _capture['id'];
  }

  Future<void> finishStickerPanel(
    Object? captureId,
    StickerChoice? choice,
  ) async {
    _dialogOpen = false;
    if (!_isCurrent(captureId)) return;
    _notifyTextInput(_textInputOpen);
    switch (choice) {
      case PickedSticker(:final entry):
        await _placeSticker(
          Size(entry.width, entry.height),
          stickerId: entry.id,
        );
      case PickedEmoji(:final emoji):
        await _placeSticker(
          const Size.square(StickerMetrics.emojiDefaultSize),
          text: emoji,
        );
      case ManageStickers():
        if (hasUnexportedAnnotations) {
          beginStickerPanel();
          final discards = await hooks.confirmDiscard();
          _dialogOpen = false;
          if (!_isCurrent(captureId)) return;
          _notifyTextInput(_textInputOpen);
          if (!discards) return;
        }
        unawaited(channel.invokeMethod<void>(MethodNames.openStickerSettings));
      case null:
        break;
    }
  }

  Future<void> _placeSticker(
    Size size, {
    String? stickerId,
    String text = '',
  }) async {
    final captureId = _capture['id'];
    if (stickerId != null && !document.stickerImages.containsKey(stickerId)) {
      final directory = _stickerDirectory;
      if (directory == null) return;
      ui.Codec? codec;
      try {
        final bytes = await File('$directory/$stickerId.png').readAsBytes();
        codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        if (!_isCurrent(captureId)) {
          frame.image.dispose();
          return;
        }
        document.stickerImages[stickerId] = frame.image;
      } catch (_) {
        if (_isCurrent(captureId)) {
          _showError('无法加载贴纸');
          _changed();
        }
        return;
      } finally {
        codec?.dispose();
      }
    }
    if (!_isCurrent(captureId)) return;
    final annotationId = document.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.sticker,
        bounds: StickerPlacement.bounds(document.cropRect, size, pixelRatio),
        stickerId: stickerId,
        text: text,
      ),
    );
    _tool = ScreenshotTool.cursor;
    _selectShape(annotationId);
    _changed();
  }

  void _chooseShape(ShapeVariant value) {
    final selected = styleSelection;
    if (selected?.kind == AnnotationKind.rectangle &&
        value.tool == ScreenshotTool.rect) {
      final bounds = value.circular && !selected!.shape.circular
          ? DraftAnnotations.circleBounds(selected.bounds)
          : selected!.bounds;
      if (_shapeSelection?.automatic == true) {
        _drawing = _drawing.copyWith(shape: value);
        _persistDrawing();
      }
      document.updateAnnotation(
        selected.copyWith(shape: value, bounds: bounds),
      );
      return;
    }
    _selectedTextId = null;
    _shapeSelection = null;
    _tool = value.tool;
    _drawing = _drawing.copyWith(shape: value);
    _changed();
    _persistDrawing();
  }

  void _chooseBrush(ShapeMode value) {
    final selected = styleSelection;
    if (selected?.kind == AnnotationKind.stroke) {
      document.updateAnnotation(selected!.copyWith(shapeMode: value));
      return;
    }
    _drawing = _drawing.copyWith(brushMode: value);
    _changed();
    _persistDrawing();
  }

  void chooseBrushTool({required bool mosaic}) {
    if (_textInputOpen) commitText();
    _tool = ScreenshotTool.brush;
    final wanted = mosaic ? ShapeMode.mosaic : ShapeMode.solid;
    final switching = mosaic
        ? shapeMode != ShapeMode.mosaic
        : shapeMode == ShapeMode.mosaic;
    if (switching) {
      _drawing = _drawing.copyWith(brushMode: wanted);
      _persistDrawing();
    }
    _shapeSelection = null;
    _selectedTextId = null;
    _changed();
  }

  void _persistDrawing() {
    final snapshot = _drawing.toMap();
    _drawingSave = _drawingSave.then((_) async {
      try {
        await channel.invokeMethod(
          MethodNames.saveDrawingPreferences,
          snapshot,
        );
      } on PlatformException catch (error) {
        if (_disposed) return;
        _showError(error.message);
        _changed();
      }
    });
  }
}
