part of 'screenshot_session.dart';

extension ScreenshotSessionText on ScreenshotSession {
  void _openTextInput(Offset point, {double? width}) {
    _textStyle = _drawing.styles[ScreenshotTool.text]!;
    _fontSize = _drawing.fontSize;
    final box = TextBoxRules.newBox(
      point,
      width: width,
      image: document.imageSize,
      pixelRatio: pixelRatio,
      imageFont: _imageFont,
    );
    _setTextInput(true);
    _cropSelected = false;
    _selectedTextId = null;
    _selectedShapeId = null;
    _shapeSelecting = false;
    _editingTextId = null;
    textController.text = '';
    _dragStart = box.topLeft;
    _previewAnnotation = EditAnnotation(
      id: 'preview',
      kind: AnnotationKind.text,
      bounds: box,
      style: _textStyle,
      fontSize: _imageFont,
    );
    _changed();
    _focusTextAfterFrame();
  }

  void commitText() {
    final composing = textController.value.composing;
    if (!composing.isCollapsed && composing.isValid) return;
    final preview = _previewAnnotation;
    final text = textController.text.trim();
    final editingId = _editingTextId;
    _setTextInput(false);
    _dragStart = null;
    _dragCurrent = null;
    _previewAnnotation = null;
    _editingTextId = null;
    _changed();
    if (preview == null) return;
    if (text.isEmpty) {
      if (editingId != null) document.removeAnnotation(editingId);
      _selectedTextId = null;
      _changed();
      return;
    }
    final bounds = TextBoxRules.withTextHeight(
      preview.bounds,
      text,
      _imageFont,
    );
    if (editingId != null) {
      final current = document.annotations
          .where((item) => item.id == editingId)
          .firstOrNull;
      if (current == null) return;
      document.updateAnnotation(
        current.copyWith(
          text: text,
          bounds: bounds,
          style: _textStyle,
          fontSize: _imageFont,
        ),
      );
      _selectedTextId = editingId;
      _changed();
      return;
    }
    _selectedTextId = document.addAnnotation(
      EditAnnotation(
        id: '',
        kind: AnnotationKind.text,
        bounds: bounds,
        text: text,
        style: _textStyle,
        fontSize: _imageFont,
      ),
    );
    _changed();
  }

  void textTap(Offset point) {
    if (_textInputOpen) {
      commitText();
      return;
    }
    if (!document.hasImage || _busy) return;
    final hit = AnnotationHits.text(document.annotations, point);
    if (_tool == ScreenshotTool.cursor && hit == null) {
      final shape = AnnotationHits.shape(
        document.annotations,
        point,
        pixelRatio,
      );
      if (shape != null) {
        _selectShape(shape.id);
        _changed();
        return;
      }
    }
    _selectedShapeId = null;
    if (_tool == ScreenshotTool.cursor) {
      if (hit == null) {
        cropTap(point);
      } else {
        _selectedTextId = hit.id;
        _cropSelected = false;
        _changed();
      }
      return;
    }
    if (hit == null) {
      _lastTextTapId = null;
      _openTextInput(point);
      return;
    }
    final now = DateTime.now();
    final again =
        _lastTextTapId == hit.id &&
        now.difference(_lastTextTapAt) <= kDoubleTapTimeout;
    _lastTextTapId = hit.id;
    _lastTextTapAt = now;
    if (again) {
      _openExistingText(hit);
      return;
    }
    _selectedTextId = hit.id;
    _cropSelected = false;
    _changed();
  }

  void _setTextInput(bool active) {
    _textInputOpen = active;
    if (active) _peekOriginal = false;
    unawaited(
      channel.invokeMethod<void>(MethodNames.screenshotTextInput, {
        'id': _capture['id'],
        'active': active,
      }),
    );
  }

  void _applyStyleToCurrent() {
    final preview = _previewAnnotation;
    if (_textInputOpen && preview != null) {
      _previewAnnotation = preview.copyWith(
        style: _textStyle,
        fontSize: _imageFont,
        bounds: TextBoxRules.withTextHeight(
          preview.bounds,
          textController.text,
          _imageFont,
        ),
      );
      return;
    }
    final current = selectedText;
    if (current == null || current.kind != AnnotationKind.text) return;
    document.updateAnnotation(
      current.copyWith(
        style: _textStyle,
        fontSize: _imageFont,
        bounds: TextBoxRules.withTextHeight(
          current.bounds,
          current.text,
          _imageFont,
        ),
      ),
    );
  }

  void _nudgeFontSize(int delta) {
    final selected = _textInputOpen ? _previewAnnotation : styleSelection;
    if (selected?.kind == AnnotationKind.text) {
      _textStyle = selected!.style;
      _fontSize = TextBoxRules.nearestVisualFont(
        selected.fontSize / pixelRatio,
      );
    }
    final next = TextBoxRules.steppedFont(_fontSize, delta);
    if (next == null) return;
    _fontSize = next;
    _applyStyleToCurrent();
    _changed();
    if (_selectedTextId == null && _editingTextId == null) {
      _drawing = _drawing.copyWith(fontSize: _fontSize);
      _persistDrawing();
    }
  }
}
