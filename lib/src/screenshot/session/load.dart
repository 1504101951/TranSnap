part of 'screenshot_session.dart';

extension ScreenshotSessionLoad on ScreenshotSession {
  Future<void> _handleCall(MethodCall call) async {
    switch (call.method) {
      case MethodNames.screenshotToolbarChanged:
        if (_disposed) return;
        final map = Map<Object?, Object?>.from(call.arguments as Map);
        _readToolbarPreferences(map);
        _restoreVisibleShape();
        _changed();
      case MethodNames.screenshotChanged:
        _replace(Map<Object?, Object?>.from(call.arguments as Map));
      case MethodNames.previewCaptureTarget:
        final preview = call.arguments as Map;
        if (_disposed || preview['id'] != _capture['id']) return;
        _otherDisplayPreview = preview['expanded'] == true ? preview : null;
        _changed();
      case MethodNames.publishScreenshotTranslation:
        _publishTranslation(Map<Object?, Object?>.from(call.arguments as Map));
      case MethodNames.screenshotToolbarSlot:
        final args = call.arguments as Map;
        if (!_acceptsKey(args['id'])) return;
        final digit = args['digit'] as int;
        if (digit < 1 || digit > ToolbarGrid.slots) return;
        runToolbarSlot(args['modifiers'] as int, digit);
      case MethodNames.screenshotToolbarTab:
        if (!_acceptsKey((call.arguments as Map)['id'])) return;
        toggleToolbarExpanded();
      case MethodNames.deleteScreenshotSelection:
        if (!_acceptsKey((call.arguments as Map)['id'])) return;
        deleteSelection();
      case MethodNames.nudgeScreenshotCrop:
        final args = call.arguments as Map;
        if (!_acceptsKey(args['id'])) return;
        nudgeCrop(
          Offset(
            (args['dx'] as int).toDouble(),
            (args['dy'] as int).toDouble(),
          ),
          large: args['shift'] as bool,
          resize: args['option'] as bool,
        );
      case MethodNames.confirmScreenshot:
        final id = (call.arguments as Map)['id'];
        if (_capture['id'] == null || _capture['id'] != id) return;
        await confirm();
      case MethodNames.peekScreenshotOriginal:
        final args = call.arguments as Map;
        if (args['id'] == _capture['id']) showOriginal(args['held'] as bool);
      case MethodNames.escapePressed:
        await _nativeEscape();
      case MethodNames.undoPressed:
        if (!_textInputOpen && document.canUndo) document.undo();
      case MethodNames.redoPressed:
        if (!_textInputOpen && document.canRedo) document.redo();
    }
  }

  void _readToolbarPreferences(Map<Object?, Object?> map) {
    _toolbar = ScreenshotToolbarPreferences.fromMap(map);
    if (_toolbarExpanded && ToolbarLayout.grid(_toolbar).isEmpty) {
      _toolbarExpanded = false;
    }
    _highlightedActions = {
      for (final item
          in map[PreferenceKeys.screenshotToolbarHighlighted] as List? ?? [])
        item as String,
    };
    _confirmAction = ScreenshotConfirmAction.parse(
      map[PreferenceKeys.screenshotConfirmAction] as String?,
    );
    _recordingDelay = map[PreferenceKeys.recordingDelay] as int? ?? 0;
    _recordingClickEffectEnabled =
        map[PreferenceKeys.recordingClickEffectEnabled] as bool? ?? true;
    _stickers = [
      for (final entry in map[PreferenceKeys.stickers] as List? ?? [])
        StickerEntry.fromMap(entry as Map),
    ];
    _stickerDirectory = map[PreferenceKeys.stickerDirectory] as String?;
  }

  void _restoreVisibleShape() {
    final shape = _toolbar.availableShape(_drawing.shape);
    if (shape == _drawing.shape) return;
    if (activeId == ScreenshotActions.rect) {
      _tool = shape.tool;
      _shapeSelection = null;
    }
    _drawing = _drawing.copyWith(shape: shape);
    _persistDrawing();
  }

  void _publishTranslation(Map<Object?, Object?> map) {
    if (_disposed || map['id'] != _capture['id']) return;
    final status = map['status'] as String;
    _ocrOverlays = [
      for (final item in map['overlays'] as List)
        OcrOverlay.fromMap(item as Map, _translationOrigin),
    ];
    _setFeedback(
      status == '已完成' && _ocrOverlays.isNotEmpty
          ? '已完成 · 按住空格查看原文'
          : status.isEmpty
          ? null
          : status,
      autoDismiss: map['failed'] != true,
    );
    _changed();
  }

  Future<void> _nativeEscape() async {
    if (collapseExpandedRow()) return;
    if (_dialogOpen) {
      hooks.closeDialog();
      return;
    }
    if (_textInputOpen) {
      commitText();
    } else {
      await requestClose();
    }
  }

  bool collapseExpandedRow() {
    if (_expandedRow == null) return false;
    _expandedRow = null;
    _syncPreviews();
    _changed();
    return true;
  }

  void _syncPreviews() {
    unawaited(_syncRecordingPreview());
    unawaited(_syncLivePreview());
  }

  void _replace(Map<Object?, Object?> value) {
    if (_disposed) return;
    final firstFrame = Stopwatch()..start();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_perfMark('screenshot-dart-first-frame', firstFrame)),
    );
    _expandedRow = null;
    _childrenRevealed = false;
    _toolbarExpanded = false;
    hooks.resetToolbarMotion();
    _liveTranslation = false;
    _toolbarLifted = false;
    _beautify = null;
    _cropRatio = null;
    unawaited(_syncLivePreview());
    _recordingTarget = CaptureTarget.region;
    _recordingApplication = null;
    _otherDisplayPreview = null;
    _recordingApplications = [];
    _loadingApplications = false;
    _applicationRequest++;
    if (_dialogOpen) hooks.closeDialog();
    _feedbackTimer?.cancel();
    _sourcePixels = null;
    _pixelLoad = null;
    _ruler = null;
    picker.value = null;
    _capture = value;
    _readToolbarPreferences(value);
    _drawing = DrawingPreferences.fromMap(
      value[PreferenceKeys.screenshotDrawing] as Map?,
    );
    _restoreVisibleShape();
    _textStyle = _drawing.styles[ScreenshotTool.text]!;
    _fontSize = _drawing.fontSize;
    _showError(
      value['error'] as String?,
      autoDismiss: value['pixelToken'] != null || value['pixels'] != null,
    );
    _savedPath = null;
    _exportedAnnotations = const [];
    _busy = false;
    _dragStart = null;
    _dragCurrent = null;
    _previewAnnotation = null;
    _setTextInput(false);
    textController.clear();
    _strokePoints.clear();
    _peekOriginal = false;
    _ocrOverlays = [];
    _tool = isOpenedImage ? ScreenshotTool.cursor : ScreenshotTool.crop;
    _selectedTextId = null;
    _shapeSelection = null;
    _shapeDrag = null;
    _editingTextId = null;
    _resizeHandle = null;
    _cropSelected = false;
    _previewCrop = null;
    document.clear();
    _changed();
    unawaited(_loadSource(value));
  }

  Future<void> _loadSource(Map<Object?, Object?> value) async {
    final token = value['pixelToken'] as int?;
    final pixels = value.remove('pixels') as Uint8List?;
    if (token == null && pixels == null) return;
    final width = (value['width'] as num).toInt();
    final height = (value['height'] as num).toInt();
    final watch = Stopwatch()..start();
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    final ui.Image image;
    try {
      buffer = token == null
          ? await ui.ImmutableBuffer.fromUint8List(pixels!)
          : await readScreenshotPixels(token);
      if (buffer == null || !_isCurrent(value['id'])) return;
      descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: width,
        height: height,
        rowBytes: value['rowBytes'] as int,
        pixelFormat: ui.PixelFormat.bgra8888,
      );
      codec = await descriptor.instantiateCodec();
      image = (await codec.getNextFrame()).image;
    } catch (error, stack) {
      if (_isCurrent(value['id'])) {
        _showError('无法载入这张图片（$width × $height 像素）。', autoDismiss: false);
        _changed();
      }
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'screenshot',
          context: ErrorDescription('载入截图源图'),
        ),
      );
      return;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
    unawaited(_perfMark('screenshot-dart-image', watch));
    if (!_isCurrent(value['id'])) {
      image.dispose();
      return;
    }
    document.loadCapture(image);
    final cropW = (value['cropWidth'] as num?)?.toDouble();
    final cropH = (value['cropHeight'] as num?)?.toDouble();
    if (cropW != null && cropH != null && cropW >= 1 && cropH >= 1) {
      document.setCrop(
        Rect.fromLTWH(
          (value['cropX'] as num?)?.toDouble() ?? 0,
          (value['cropY'] as num?)?.toDouble() ?? 0,
          cropW,
          cropH,
        ),
      );
      _cropSelected = !isOpenedImage && value['cropSelected'] == true;
    }
    _changed();
    if (isOpenedImage && value['recognizeOnOpen'] == true) {
      await _showRecognizedText();
    }
  }

  Future<void> _perfMark(String stage, Stopwatch watch) =>
      channel.invokeMethod<void>(MethodNames.perfMark, {
        'stage': stage,
        'ms': watch.elapsedMicroseconds / 1000,
      });

  Future<void> _load() async {
    try {
      final snapshot = (await channel.invokeMapMethod(
        MethodNames.getScreenshot,
      ))!;
      if (_capture.isEmpty) _replace(snapshot);
    } on PlatformException catch (error) {
      if (_disposed) return;
      _showError(error.message, autoDismiss: document.hasImage);
      _changed();
    }
  }
}
