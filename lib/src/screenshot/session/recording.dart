part of 'screenshot_session.dart';

extension ScreenshotSessionRecording on ScreenshotSession {
  Future<void> _syncLivePreview() async {
    if (_capture['canCaptureMedia'] != true ||
        !supports(PlatformCapability.liveTranslation)) {
      return;
    }
    final id = _capture['id'];
    try {
      await channel.invokeMethod<void>(
        liveExpanded
            ? MethodNames.previewLiveRegion
            : MethodNames.cancelLivePreview,
        {'id': id},
      );
    } on PlatformException catch (error) {
      if (!_isCurrent(id) || !liveExpanded) return;
      _showError(error.message);
      _changed();
    }
  }

  Future<void> _syncRecordingPreview() async {
    if (_capture['canCaptureMedia'] != true) return;
    final id = _capture['id'];
    try {
      await channel.invokeMethod<void>(MethodNames.previewCaptureTarget, {
        'id': id,
        'expanded': recordingExpanded,
        'kind':
            (recordingExpanded ? _recordingTarget : CaptureTarget.region).name,
        'applicationID': _recordingApplication?['applicationID'],
        if (_capture['limitToDisplay'] == true)
          'windows': _recordingApplication?['windows'],
      });
    } on PlatformException catch (error) {
      if (!_isCurrent(id)) return;
      _showError(error.message);
      _changed();
    }
  }

  Future<void> selectRecordingTarget(CaptureTarget target) async {
    final id = _capture['id'];
    final request = ++_applicationRequest;
    _recordingTarget = target;
    _recordingApplication = null;
    _recordingApplications = [];
    _loadingApplications = target == CaptureTarget.application;
    _setFeedback(null);
    _changed();
    await _syncRecordingPreview();
    if (target != CaptureTarget.application) return;
    bool stillWanted() =>
        _isCurrent(id) &&
        _recordingTarget == target &&
        request == _applicationRequest;
    try {
      final sources = await channel.invokeListMethod<Object?>(
        MethodNames.captureSources,
        {'id': id},
      );
      if (!stillWanted()) return;
      _recordingApplications = RecordingRules.applications(sources!);
      if (_recordingApplications.isEmpty) _showError('没有可录制的应用。');
      _changed();
    } on PlatformException catch (error) {
      if (!stillWanted()) return;
      _showError(error.message);
      _changed();
    } finally {
      if (stillWanted()) {
        _loadingApplications = false;
        _changed();
      }
    }
  }

  void chooseRecordingApplication(RecordingApplication application) {
    _recordingApplication = application;
    _changed();
    unawaited(_syncRecordingPreview());
  }

  void toggleLiveTranslation() {
    _liveTranslation = !_liveTranslation;
    _changed();
    unawaited(_syncLivePreview());
  }

  void cancelRecording() {
    _expandedRow = null;
    _syncPreviews();
    _recordingApplication = null;
    _changed();
  }

  Future<void> startRecording() =>
      _prepareCapture(_recordingTarget, live: liveExpanded);

  Future<void> _prepareCapture(
    CaptureTarget kind, {
    bool scrolling = false,
    bool live = false,
  }) async {
    if (_busy || _capture['canCaptureMedia'] != true) return;
    final id = _capture['id'];
    _busy = true;
    _busyId = RecordingRules.busyAction(scrolling: scrolling);
    _changed();
    try {
      await channel.invokeMethod<void>(
        MethodNames.prepareCapture,
        RecordingRules.prepareArguments(
          id: id,
          kind: kind,
          scrolling: scrolling,
          live: live,
          delay: _recordingDelay,
          application: _recordingApplication,
          crop: document.cropRect,
        ),
      );
      if (!_isCurrent(id)) return;
      _setFeedback(null);
      _changed();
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

  Future<void> saveRecordingOptions({
    required int delay,
    required bool clickEffectEnabled,
  }) async {
    if (_busy) return;
    _busy = true;
    _busyId = null;
    _changed();
    try {
      await channel.invokeMethod<void>(MethodNames.saveRecordingOptions, {
        PreferenceKeys.recordingDelay: delay,
        PreferenceKeys.recordingClickEffectEnabled: clickEffectEnabled,
      });
      if (_disposed) return;
      _recordingDelay = delay;
      _recordingClickEffectEnabled = clickEffectEnabled;
      _changed();
    } on PlatformException catch (error) {
      if (_disposed) return;
      _showError(error.message);
      _changed();
    } finally {
      if (!_disposed) {
        _busy = false;
        _changed();
      }
    }
  }
}
