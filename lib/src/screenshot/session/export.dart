part of 'screenshot_session.dart';

extension ScreenshotSessionExport on ScreenshotSession {
  Future<void> confirm() async {
    if (_dialogOpen || _busy) return;
    if (recordingExpanded) {
      if (_recordingTarget == CaptureTarget.application &&
          _recordingApplication == null) {
        return;
      }
      await startRecording();
      return;
    }
    if (_textInputOpen) {
      commitText();
      return;
    }
    switch (_confirmAction) {
      case ScreenshotConfirmAction.copy:
        await _export('copy', closeAfterCopy: true);
      case ScreenshotConfirmAction.copyAndSave:
        await _export('copySave', closeAfterCopy: true);
    }
  }

  Future<void> _export(String action, {bool closeAfterCopy = false}) async {
    final id = _capture['id'];
    if (id == null || !document.hasImage || _busy) return;
    _busy = true;
    _busyId = switch (action) {
      'copy' => ScreenshotActions.copy,
      'save' => ScreenshotActions.save,
      'pin' => ScreenshotActions.pin,
      _ => null,
    };
    _setFeedback(null);
    _changed();
    String? saved;
    try {
      final render = Stopwatch()..start();
      final bytes = await document.renderPng(
        beautify: action == 'pin' ? null : _beautify,
        unit: pixelRatio,
      );
      unawaited(_perfMark('export-render-png', render));
      if (!_isCurrent(id)) return;
      if (action == 'save' || action == 'copySave') {
        saved = await channel.invokeMethod<String>(MethodNames.saveScreenshot, {
          'id': id,
          'bytes': bytes,
          'copy': action == 'copySave',
          'name': screenshotFilename(
            DateTime.fromMillisecondsSinceEpoch(_capture['capturedAt'] as int),
          ),
        });
        if (saved == null || !_isCurrent(id)) return;
        _savedPath = saved;
        _setFeedback('已保存截图', tone: ToolbarFeedbackTone.success);
        _changed();
        if (action == 'save') return;
      }
      if (action == 'pin') {
        await _pin(id, bytes);
        return;
      }
      if (action == 'copy') {
        await channel.invokeMethod<void>(MethodNames.copyScreenshot, {
          'id': id,
          'bytes': bytes,
        });
        if (!_isCurrent(id)) return;
      }
      _showSuccess('已复制图片');
      if (closeAfterCopy) {
        await channel.invokeMethod<void>(MethodNames.closeScreenshot);
      }
    } on PlatformException catch (error) {
      if (!_isCurrent(id)) return;
      _savedPath = saved ?? _savedPath;
      _showError(error.message);
      _changed();
    } finally {
      if (_isCurrent(id)) {
        _busy = false;
        _changed();
      }
    }
  }

  Future<void> _pin(Object id, Uint8List bytes) async {
    final origin = pinOriginAppKit(
      crop: document.cropRect,
      display: Rect.fromLTWH(
        (_capture['displayX'] as num).toDouble(),
        (_capture['displayY'] as num).toDouble(),
        (_capture['displayWidth'] as num).toDouble(),
        (_capture['displayHeight'] as num).toDouble(),
      ),
      image: document.imageSize,
    );
    final pinId = await channel.invokeMethod<String>(
      MethodNames.pinScreenshot,
      {'id': id, 'bytes': bytes, 'x': origin.dx, 'y': origin.dy},
    );
    if (!_isCurrent(id)) return;
    if (pinId == null) {
      _showError('贴图失败');
      _changed();
      return;
    }
    await channel.invokeMethod<void>(MethodNames.closeScreenshot);
  }

  Future<void> _sourcePixelsReady() {
    final image = document.source;
    if (image == null) return Future.value();
    return _pixelLoad ??= image
        .toByteData(format: ui.ImageByteFormat.rawStraightRgba)
        .then((data) {
          if (_disposed || image != document.source) return;
          _sourcePixels = data;
          _changed();
        });
  }

  Color? colorAt(Offset point) {
    final pixels = _sourcePixels;
    if (pixels == null) return null;
    final x = point.dx.floor().clamp(0, document.width - 1);
    final y = point.dy.floor().clamp(0, document.height - 1);
    final offset = (y * document.width + x) * 4;
    return Color.fromARGB(
      255,
      pixels.getUint8(offset),
      pixels.getUint8(offset + 1),
      pixels.getUint8(offset + 2),
    );
  }

  void hoverPicker(Offset? point) {
    if (point == picker.value) return;
    picker.value = point;
    if (point != null) unawaited(_sourcePixelsReady());
  }

  Future<void> pickColor(Offset point) async {
    picker.value = point;
    await _sourcePixelsReady();
    final color = colorAt(point);
    if (_disposed || color == null) return;
    final hex = colorHex(color);
    await channel.invokeMethod<void>(MethodNames.copyText, {'text': hex});
    if (!_disposed) _showSuccess('已复制 $hex');
  }

  Future<void> command(String method) async {
    _busy = true;
    _busyId = null;
    _setFeedback(null);
    _changed();
    try {
      final value = await channel.invokeMethod<Object?>(method);
      if (_disposed) return;
      if (method == MethodNames.requestScreenAccess && value is Map) {
        _capture['screenAccess'] = value['screenAccess'];
        _changed();
      }
    } on PlatformException catch (error) {
      if (_disposed) return;
      _showError(error.message, autoDismiss: document.hasImage);
      _changed();
    } finally {
      if (!_disposed) {
        _busy = false;
        _changed();
      }
    }
  }

  Future<void> close() => command(MethodNames.closeScreenshot);

  void _revealSaved() =>
      channel.invokeMethod<void>(MethodNames.revealFile, {'path': _savedPath});

  Future<void> _showRecognizedText() async {
    final id = _capture['id'];
    final recognition = await _recognizeOcr();
    if (!_isCurrent(id) || recognition == null) return;
    if (recognition.text.trim().isEmpty && recognition.codes.isEmpty) {
      _showError(
        supports(PlatformCapability.barcode)
            ? '画面中没有可识别的文字、二维码或条码'
            : '画面中没有可识别的文字',
      );
      _changed();
      return;
    }
    _recognition = recognition;
    recognizedOffset.value = Offset.zero;
    _changed();
  }

  Future<void> copyRecognized(String text, String feedback) async {
    final id = _capture['id'];
    try {
      await channel.invokeMethod<void>(MethodNames.copyText, {'text': text});
      if (_isCurrent(id)) _showSuccess(feedback);
    } on PlatformException catch (error) {
      if (!_isCurrent(id)) return;
      _showError(error.message);
      _changed();
    }
  }

  Future<void> openLink(String url) async {
    final id = _capture['id'];
    try {
      final opened = await channel.invokeMethod<bool>(MethodNames.openLink, {
        'id': id,
        'url': url,
      });
      if (!_isCurrent(id)) return;
      if (opened == true) {
        await close();
        return;
      }
      _showError('无法打开链接');
      _changed();
    } on PlatformException catch (error) {
      if (!_isCurrent(id)) return;
      _showError(error.message);
      _changed();
    }
  }

  Future<void> _translateOcr() async {
    final id = _capture['id'];
    if (id == null || !document.hasImage || _busy) return;
    _busy = true;
    _busyId = ScreenshotActions.ocrTranslate;
    _setFeedback(null);
    _changed();
    unawaited(channel.invokeMethod<void>(MethodNames.prewarmTranslation));
    try {
      final origin = document.cropRect.topLeft;
      final bytes = await document.renderPng();
      final blocks = await channel.invokeListMethod<Object?>(
        MethodNames.recognizeBlocks,
        {'id': id, 'bytes': bytes},
      );
      if (!_isCurrent(id)) return;
      _ocrOverlays = [];
      if (blocks!.isEmpty) {
        _showError('画面中没有可识别的文字');
        _changed();
        return;
      }
      _translationOrigin = origin;
      _changed();
      await channel.invokeMethod<void>(MethodNames.translateScreenshotBlocks, {
        'id': id,
        'blocks': blocks,
      });
    } on PlatformException catch (error) {
      if (!_isCurrent(id)) return;
      _showError(error.message);
      _changed();
    } finally {
      if (_isCurrent(id)) {
        _busy = false;
        _changed();
      }
    }
  }

  Future<ScreenshotRecognition?> _recognizeOcr() async {
    final id = _capture['id'];
    if (id == null || !document.hasImage || _busy) return null;
    _busy = true;
    _busyId = ScreenshotActions.ocrCopy;
    _setFeedback(null);
    _changed();
    try {
      final bytes = await document.renderPng();
      final result = (await channel.invokeMapMethod<String, Object?>(
        MethodNames.recognizeText,
        {'id': id, 'bytes': bytes},
      ))!;
      return (
        text: result['text'] as String,
        codes: [
          for (final code in result['codes'] as List)
            (
              symbology: (code as Map)['symbology'] as String,
              payload: code['payload'] as String,
            ),
        ],
      );
    } on PlatformException catch (error) {
      if (!_disposed) {
        _showError(error.message);
        _changed();
      }
      return null;
    } finally {
      if (_isCurrent(id)) {
        _busy = false;
        _changed();
      }
    }
  }
}
