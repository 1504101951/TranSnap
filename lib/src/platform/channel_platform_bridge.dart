import '../common/constants/history.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/settings_page.dart';
import '../common/utils/language_detection.dart';

import 'package:flutter/services.dart';

import 'platform_event.dart';
import 'settings_platform.dart';

class ChannelPlatformBridge implements SettingsPlatform {
  ChannelPlatformBridge({MethodChannel? methods, EventChannel? events})
    : _methods = methods ?? const MethodChannel(ChannelNames.platform),
      _events = events ?? const EventChannel(ChannelNames.platformEvents);

  final MethodChannel _methods;
  final EventChannel _events;

  Stream<PlatformEvent> get events =>
      _events.receiveBroadcastStream().map((raw) {
        final map = Map<Object?, Object?>.from(raw as Map);
        return PlatformEvent.fromMap(map);
      });

  Future<void> notifyHistoryChanged(HistorySection section) =>
      _methods.invokeMethod<void>(MethodNames.historyChanged, {
        'section': section.name,
      });

  Future<void> publishFontState(Map<String, Object> state) =>
      _methods.invokeMethod<void>(MethodNames.publishFontState, state);

  Future<void> publishLiveRegion(Map<String, Object?> state) =>
      _methods.invokeMethod<void>(MethodNames.publishLiveRegion, state);

  Future<void> publishScreenshotTranslation(Map<String, Object?> state) =>
      _methods.invokeMethod<void>(
        MethodNames.publishScreenshotTranslation,
        state,
      );

  Future<void> showOverlay({
    required String sessionId,
    required double x,
    required double y,
    required double width,
    required double height,
  }) {
    return _methods.invokeMethod<void>(MethodNames.showOverlay, {
      'sessionId': sessionId,
      'x': x,
      'y': y,
      'width': width,
      'height': height,
    });
  }

  Future<bool> openRecognizedLink(String captureId, String url) async =>
      await _methods.invokeMethod<bool>(MethodNames.openLink, {
        'id': captureId,
        'url': url,
      }) ==
      true;

  Future<void> hideOverlay({required String sessionId}) {
    return _methods.invokeMethod<void>(MethodNames.hideOverlay, {
      'sessionId': sessionId,
    });
  }

  Future<void> retainOverlay({required String sessionId}) {
    return _methods.invokeMethod<void>(MethodNames.retainOverlay, {
      'sessionId': sessionId,
    });
  }

  Future<void> setOverlaySize({
    required String sessionId,
    required double width,
    required double height,
  }) {
    return _methods.invokeMethod<void>(MethodNames.setOverlaySize, {
      'sessionId': sessionId,
      'width': width,
      'height': height,
    });
  }

  Future<void> dragOverlay({required String sessionId}) {
    return _methods.invokeMethod<void>(MethodNames.dragOverlay, {
      'sessionId': sessionId,
    });
  }

  Future<void> showOverlayTooltip({
    required String sessionId,
    required String message,
    required double x,
    required double y,
    required double width,
    required double height,
  }) => _methods.invokeMethod<void>(MethodNames.showOverlayTooltip, {
    'sessionId': sessionId,
    'message': message,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  });

  Future<void> hideOverlayTooltip() =>
      _methods.invokeMethod<void>(MethodNames.hideOverlayTooltip);

  Future<String?> readSelectionForTranslation({required String sessionId}) {
    return _methods.invokeMethod<String>(
      MethodNames.readSelectionForTranslation,
      {'sessionId': sessionId},
    );
  }

  Future<String?> replaceSelection({
    required String sessionId,
    required String text,
    bool focusedOnly = false,
  }) => _methods.invokeMethod<String>(MethodNames.replaceSelection, {
    'sessionId': sessionId,
    'text': text,
    'focusedOnly': focusedOnly,
  });

  Future<void> openSettings(SettingsPage page) => _methods.invokeMethod<void>(
    MethodNames.openSettings,
    {'page': page.name},
  );

  Future<void> showInputFailure({
    required String sessionId,
    required String message,
  }) => _methods.invokeMethod<void>(MethodNames.showInputFailure, {
    'sessionId': sessionId,
    'message': message,
  });

  Future<void> speak({required String text, required String language}) =>
      _methods.invokeMethod<void>(MethodNames.speak, {
        'text': text,
        'language': language,
      });

  Future<void> stopSpeech() =>
      _methods.invokeMethod<void>(MethodNames.stopSpeech);

  Future<Map<Object?, Object?>> loadSettings() async => (await _methods
      .invokeMapMethod<Object?, Object?>(MethodNames.loadSettings))!;

  Future<String> applicationSupportPath() async => (await _methods
      .invokeMethod<String>(MethodNames.applicationSupportPath))!;

  Future<Set<PlatformCapability>> capabilities() async =>
      PlatformCapability.parse(
        (await _methods.invokeListMethod<Object?>(MethodNames.capabilities))!,
      );

  @override
  Future<void> applySettings(
    Map<String, Object> settings, {
    Map<String, Map<String, String>?> credentials = const {},
  }) => _methods.invokeMethod<void>(MethodNames.applySettings, {
    'settings': settings,
    'credentials': credentials,
  });

  @override
  Future<Map<String, String>> readCredentials(String id) async =>
      (await _methods.invokeMapMethod<String, String>(
        MethodNames.readCredentials,
        {'id': id},
      ))!;

  @override
  Future<List<String>> credentialIds(List<String> ids) async => (await _methods
      .invokeListMethod<String>(MethodNames.credentialIds, {'ids': ids}))!;

  void handleApplicationRequests(
    Future<Object?> Function(MethodCall) handler,
  ) => _methods.setMethodCallHandler(handler);

  Future<LanguageCandidates> languageCandidates(
    String text,
    Map<String, double> hints,
  ) async {
    final result = (await _methods.invokeMapMethod<String, Object?>(
      MethodNames.languageCandidates,
      {'text': text, 'hints': hints},
    ))!;
    return (
      candidates: [
        for (final candidate in result['candidates'] as List)
          (
            code: (candidate as Map)['code'] as String,
            confidence: (candidate['confidence'] as num?)?.toDouble(),
          ),
      ],
      unchangedScripts: (result['unchangedScripts'] as List)
          .cast<String>()
          .toSet(),
    );
  }

  Future<String?> lookupDefinition(String text) => _methods
      .invokeMethod<String>(MethodNames.lookupDefinition, {'text': text});

  Future<bool> prepareUpdater() async =>
      (await _methods.invokeMethod<bool>(MethodNames.prepareUpdater))!;

  Future<void> appReady() => _methods.invokeMethod<void>(MethodNames.appReady);

  Future<void> perfMark(String stage, Stopwatch watch) =>
      _methods.invokeMethod<void>(MethodNames.perfMark, {
        'stage': stage,
        'ms': watch.elapsedMicroseconds / 1000,
      });

  Future<void> appStartFailed(String message) => _methods.invokeMethod<void>(
    MethodNames.appStartFailed,
    {'message': message},
  );
}
