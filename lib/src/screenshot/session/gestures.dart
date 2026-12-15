part of 'screenshot_session.dart';

extension ScreenshotSessionGestures on ScreenshotSession {
  void startDrag(Offset point) {
    if (_textInputOpen) {
      commitText();
      return;
    }
    if (_tool == ScreenshotTool.cursor && !_busy && _beginStickerDrag(point)) {
      return;
    }
    if (_tool == ScreenshotTool.cursor &&
        !_busy &&
        AnnotationHits.text(document.annotations, point) == null) {
      final shape = AnnotationHits.shape(
        document.annotations,
        point,
        pixelRatio,
      );
      if (shape != null) {
        _selectShape(shape.id);
        _shapeSelecting = true;
        _changed();
        return;
      }
    }
    _selectedShapeId = null;
    if (!document.hasImage || _busy) return;
    if (_tool == ScreenshotTool.ruler) {
      _ruler = (start: point, end: point);
      _changed();
      return;
    }
    if (_tool == ScreenshotTool.eyedropper) return;
    if ((_tool == ScreenshotTool.text || _tool == ScreenshotTool.cursor) &&
        _startTextGesture(point)) {
      return;
    }
    if (_tool == ScreenshotTool.crop || _tool == ScreenshotTool.cursor) {
      _startCropGesture(point);
      return;
    }
    _selectedTextId = null;
    _previewCrop = null;
    _beginDrag(point);
    _strokePoints
      ..clear()
      ..add(point);
    _strokeBounds = Rect.fromPoints(point, point);
    _previewAnnotation = _draft(point, point);
    _changed();
  }

  void _beginDrag(Offset point) {
    _dragStart = point;
    _dragCurrent = point;
  }

  void _selectShape(String id) {
    _selectedShapeId = id;
    _selectedTextId = null;
    _cropSelected = false;
  }

  bool _beginStickerDrag(Offset point) {
    final sticker = AnnotationHits.sticker(
      document.annotations,
      styleSelection,
      point,
      pixelRatio,
    );
    if (sticker == null) return false;
    _selectShape(sticker.annotation.id);
    _stickerDrag = (
      handle: sticker.handle,
      start: BoxFrame(sticker.annotation.bounds, sticker.annotation.rotation),
    );
    _beginDrag(point);
    _previewAnnotation = sticker.annotation;
    _changed();
    return true;
  }

  void _startCropGesture(Offset point) {
    if (_cropSelected || _tool == ScreenshotTool.cursor) {
      final handle = AnnotationHits.handle(
        document.cropRect,
        point,
        pixelRatio,
      );
      if (handle != null) {
        _resizeHandle = handle;
        _beginDrag(point);
        _previewCrop = document.cropRect;
        _cropSelected = true;
        _selectedTextId = null;
        _changed();
        return;
      }
    }
    if (_tool == ScreenshotTool.cursor) {
      _cropSelected = false;
      _changed();
      return;
    }
    _cropSelected = false;
    _resizeHandle = null;
    _beginDrag(point);
    _previewCrop = Rect.fromPoints(point, point);
    _selectedTextId = null;
    _changed();
  }

  bool _startTextGesture(Offset point) {
    final selected = selectedText;
    if (selected != null) {
      final handle = AnnotationHits.handle(
        selected.bounds,
        point,
        pixelRatio,
      )?.widthOnly;
      if (handle != null && handle != BoxHandle.move) {
        _cropSelected = false;
        _resizeHandle = handle;
        _beginDrag(point);
        _previewAnnotation = selected;
        _changed();
        return true;
      }
    }
    final hit = AnnotationHits.text(document.annotations, point);
    if (hit != null) {
      _cropSelected = false;
      _selectedTextId = hit.id;
      _resizeHandle =
          AnnotationHits.handle(hit.bounds, point, pixelRatio)?.widthOnly ??
          BoxHandle.move;
      _beginDrag(point);
      _previewAnnotation = hit;
      _changed();
      return true;
    }
    if (_tool == ScreenshotTool.cursor) {
      _selectedTextId = null;
      _changed();
      return false;
    }
    _selectedTextId = null;
    _cropSelected = false;
    _beginDrag(point);
    _previewAnnotation = EditAnnotation(
      id: 'preview',
      kind: AnnotationKind.text,
      bounds: Rect.fromPoints(point, point),
      style: _textStyle,
      fontSize: _imageFont,
    );
    _changed();
    return true;
  }

  void updateDrag(Offset point) {
    if (_tool == ScreenshotTool.ruler && _ruler != null) {
      _ruler = (start: _ruler!.start, end: point);
      _changed();
      return;
    }
    if (_shapeSelecting) return;
    final start = _dragStart;
    if (start == null || _textInputOpen) return;
    _dragCurrent = point;
    _previewDrag(start, point);
    _changed();
  }

  void _previewDrag(Offset start, Offset point) {
    final imageArea = CropRules.imageArea(document.imageSize);
    final stickerDrag = _stickerDrag;
    if (stickerDrag != null) {
      final shift = HardwareKeyboard.instance.isShiftPressed;
      final frame = dragBox(
        stickerDrag.start,
        stickerDrag.handle,
        from: start,
        to: point,
        rules: BoxRules(
          area: StickerPlacement.area(
            beautify: _beautify,
            crop: document.cropRect,
            image: document.imageSize,
            pixelRatio: pixelRatio,
          ),
          minSide: CropMetrics.minSide,
          keepRatio: shift,
          snapRotation: shift,
        ),
      );
      _previewAnnotation = _previewAnnotation!.copyWith(
        bounds: frame.rect,
        rotation: frame.rotation,
      );
      return;
    }
    if (_previewCrop != null) {
      _previewCrop = _resizeHandle != null
          ? dragBox(
              BoxFrame(document.cropRect),
              _resizeHandle!,
              from: start,
              to: point,
              rules: BoxRules(
                area: imageArea,
                minSide: CropMetrics.minSide,
                ratio: _cropRatio,
              ),
            ).rect
          : CropRules.selection(
              start,
              point,
              ratio: _cropRatio,
              image: document.imageSize,
            );
      return;
    }
    if (_resizeHandle != null && _selectedTextId != null) {
      final current = selectedText;
      if (current == null) return;
      _previewAnnotation = current.copyWith(
        bounds: TextBoxRules.fitted(
          current,
          dragBox(
            BoxFrame(current.bounds),
            _resizeHandle!,
            from: start,
            to: point,
            rules: BoxRules(area: imageArea, minSide: CropMetrics.minSide),
          ).rect,
          moved: _resizeHandle == BoxHandle.move,
          pixelRatio: pixelRatio,
        ),
      );
      return;
    }
    if (_tool == ScreenshotTool.brush) {
      _strokePoints.add(point);
      _strokeBounds = _strokeBounds.expandToInclude(
        Rect.fromPoints(point, point),
      );
    }
    _previewAnnotation = _draft(start, point);
  }

  void _clearDrag() {
    _dragStart = null;
    _dragCurrent = null;
    _previewAnnotation = null;
    _previewCrop = null;
    _resizeHandle = null;
  }

  void endDrag([bool outside = false]) {
    if (_stickerDrag != null) {
      final preview = _previewAnnotation;
      _stickerDrag = null;
      _clearDrag();
      _changed();
      if (preview != null) document.updateAnnotation(preview);
      return;
    }
    if (_shapeSelecting) {
      _shapeSelecting = false;
      return;
    }
    final start = _dragStart;
    if (start == null) return;
    final end = _dragCurrent ?? start;
    final preview = _previewAnnotation;
    final handle = _resizeHandle;
    final selectedId = _selectedTextId;
    final cropPreview = _previewCrop;
    _clearDrag();
    if (cropPreview != null) {
      if (outside && _capture['limitToDisplay'] == true && handle == null) {
        _showError('请在同一显示器内重新框选。');
        _changed();
        return;
      }
      final next = handle != null
          ? cropPreview
          : CropRules.committedSelection(
              start,
              end,
              ratio: _cropRatio,
              image: document.imageSize,
              pixelRatio: pixelRatio,
            );
      if (next != null) _cropSelected = true;
      _changed();
      if (next != null) document.setCrop(next);
      return;
    }
    _changed();
    if (handle != null && selectedId != null && preview != null) {
      final current = document.annotations
          .where((item) => item.id == selectedId)
          .firstOrNull;
      if (current != null) {
        document.updateAnnotation(current.copyWith(bounds: preview.bounds));
      }
      return;
    }
    _commitDraw(start, end, preview);
  }

  void _commitDraw(Offset start, Offset end, EditAnnotation? preview) {
    switch (_tool) {
      case ScreenshotTool.cursor:
        return;
      case ScreenshotTool.text:
        final rect = Rect.fromPoints(start, end);
        if (TextBoxRules.isClickPlacement(rect, pixelRatio)) {
          _openTextInput(start);
        } else {
          _openTextInput(rect.topLeft, width: rect.width);
        }
      case ScreenshotTool.brush:
        if (_strokePoints.length >= 2) {
          document.addAnnotation(
            DraftAnnotations.stroke(
              _strokePoints,
              mode: shapeMode,
              style: _nextStyle,
              pixelRatio: pixelRatio,
            ),
          );
        }
        _strokePoints.clear();
      default:
        if (preview == null || DraftAnnotations.isEmpty(preview)) return;
        document.addAnnotation(DraftAnnotations.committed(preview));
    }
  }

  double get _imageFont => _fontSize * pixelRatio;

  EditAnnotation? _draft(Offset start, Offset end) => DraftAnnotations.draft(
    _tool,
    start,
    end,
    drawing: _drawing,
    style: _nextStyle,
    textStyle: _textStyle,
    imageFont: _imageFont,
    pixelRatio: pixelRatio,
    strokePoints: _strokePoints,
    strokeBounds: _strokeBounds,
  );

  void _openExistingText(EditAnnotation annotation) {
    _selectedTextId = annotation.id;
    _cropSelected = false;
    _editingTextId = annotation.id;
    _setTextInput(true);
    textController.text = annotation.text;
    _textStyle = annotation.style;
    _fontSize = TextBoxRules.nearestVisualFont(
      annotation.fontSize / pixelRatio,
    );
    _dragStart = annotation.bounds.topLeft;
    _previewAnnotation = annotation;
    _changed();
    _focusTextAfterFrame();
  }

  void _focusTextAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) hooks.focusText();
    });
  }

  void doubleTap(Offset point) {
    final hit = _tool == ScreenshotTool.cursor
        ? AnnotationHits.text(document.annotations, point)
        : null;
    if (hit != null) {
      _openExistingText(hit);
    } else {
      unawaited(_export('copy', closeAfterCopy: true));
    }
  }

  void deleteSelection() {
    final id = _selectedShapeId;
    if (id == null) return;
    _selectedShapeId = null;
    _changed();
    document.removeAnnotation(id);
  }

  void chooseRatio(double? ratio) {
    _cropRatio = ratio;
    if (ratio != null) _cropSelected = true;
    _changed();
    if (ratio == null) return;
    document.setCrop(
      CropRules.withRatio(document.cropRect, ratio, document.imageSize),
    );
  }

  bool nudgeCrop(
    Offset direction, {
    required bool large,
    required bool resize,
  }) {
    if (!document.hasImage ||
        _busy ||
        (_tool != ScreenshotTool.crop && _tool != ScreenshotTool.cursor) ||
        _selectedShapeId != null ||
        _selectedTextId != null) {
      return false;
    }
    final next = CropRules.nudge(
      document.cropRect,
      direction,
      large: large,
      resize: resize,
      ratio: _cropRatio,
      image: document.imageSize,
    );
    _cropSelected = true;
    _changed();
    document.setCrop(next);
    return true;
  }

  void cropTap(Offset point) {
    _selectedTextId = null;
    _cropSelected = CropRules.tapSelects(document.cropRect, point, pixelRatio);
    _changed();
  }

  void placeStep(Offset point) {
    if (!document.hasImage || _busy) return;
    final draft = _draft(point, point)!;
    document.addAnnotation(
      EditAnnotation(
        id: '',
        kind: draft.kind,
        style: draft.style,
        bounds: draft.bounds,
      ),
    );
  }
}
