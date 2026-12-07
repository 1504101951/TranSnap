import 'package:flutter/services.dart';

import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/protocol/error_codes.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/preference_keys.dart';
import '../common/constants/translation/text_mode.dart';
import '../common/ports/service_verifier.dart';
import '../platform/settings_platform.dart';
import '../common/preferences/app_settings.dart';
import '../common/preferences/service_config.dart';

class SettingsController {
  SettingsController({
    required AppSettings initial,
    required this.platform,
    required this.capabilities,
    required this.onSaved,
    this.verifier,
  }) : _current = AppSettings.fromMap(initial.toMap());

  final SettingsPlatform platform;
  final Set<PlatformCapability> capabilities;
  final void Function(AppSettings) onSaved;
  final TranslationServiceVerifier? verifier;
  AppSettings _current;
  int _revision = 0;
  Future<void> _queue = Future.value();
  String? error;

  AppSettings get current => AppSettings.fromMap(_current.toMap());

  Future<Map<String, Object>> _snapshot() async => {
    ..._current.toMap(),
    PreferenceKeys.excludedApps: Map<String, String>.of(_current.excludedApps),
    'revision': _revision,
    MethodNames.credentialIds: await platform.credentialIds(
      _current.services.map((service) => service.id).toList(),
    ),
    'error': ?error,
  };

  Future<Map<String, Object>> _save(
    AppSettings candidate,
    Map<String, Map<String, String>?> drafts,
  ) async {
    candidate.validate();
    final credentials = await prepareCredentialChanges(
      previous: _current.services,
      current: candidate.services,
      drafts: drafts,
      readCredentials: platform.readCredentials,
    );
    await platform.applySettings(candidate.toMap(), credentials: credentials);
    onSaved(AppSettings.fromMap(candidate.toMap()));
    _current = candidate;
    error = null;
    _revision += 1;
    return _snapshot();
  }

  Future<Object?> handle(MethodCall call) {
    final operation = _queue.then<Object?>((_) async {
      switch (call.method) {
        case MethodNames.getSettings:
          return _snapshot();
        case MethodNames.saveSettings:
          final map = Map<Object?, Object?>.from(call.arguments as Map);
          if (map['revision'] != _revision) {
            throw PlatformException(
              code: ErrorCodes.settingsConflict,
              message: '设置已在其他入口更新，请重新加载后再保存。',
            );
          }
          final drafts = (map['credentials'] as Map? ?? {}).map(
            (id, value) => MapEntry(
              id as String,
              value == null ? null : Map<String, String>.from(value as Map),
            ),
          );
          try {
            return await _save(AppSettings.fromMap(map), drafts);
          } on FormatException catch (error) {
            throw PlatformException(
              code: ErrorCodes.invalidSettings,
              message: error.message,
            );
          }
        case MethodNames.saveDrawingPreferences:
          return _save(
            AppSettings.fromMap({
              ..._current.toMap(),
              PreferenceKeys.screenshotDrawing: call.arguments,
            }),
            {},
          );
        case MethodNames.saveRecordingOptions:
          final options = call.arguments as Map;
          return _save(
            AppSettings.fromMap({
              ..._current.toMap(),
              PreferenceKeys.recordingDelay:
                  options[PreferenceKeys.recordingDelay],
              PreferenceKeys.recordingClickEffectEnabled:
                  options[PreferenceKeys.recordingClickEffectEnabled],
            }),
            {},
          );
        case MethodNames.selectFontSet:
          return _save(
            AppSettings.fromMap({
              ..._current.toMap(),
              PreferenceKeys.fontSet: call.arguments,
            }),
            {},
          );
        case MethodNames.toggleAutomatic:
          return _save(
            AppSettings.fromMap({
              ..._current.toMap(),
              PreferenceKeys.automatic: !_current.automatic,
            }),
            {},
          );
        case MethodNames.testService:
          return _testService(call.arguments);
        case MethodNames.checkSystemTranslation:
          return _checkSystemTranslation();
        default:
          throw MissingPluginException('未知设置操作：${call.method}');
      }
    });
    _queue = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return operation;
  }

  Future<String> _testService(Object? arguments) async {
    final serviceVerifier = verifier;
    if (serviceVerifier == null) {
      throw MissingPluginException('未配置翻译验证器');
    }
    final map = Map<Object?, Object?>.from(arguments as Map);
    final config = ServiceConfig.fromMap(
      Map<Object?, Object?>.from(map['config'] as Map),
    );
    final credentials = {
      ...await platform.readCredentials(config.id),
      ...Map<String, String>.from(map['credentials'] as Map),
    };
    return serviceVerifier.testService(
      config: config,
      credentials: credentials,
      prompt: _current.prompts[TextMode.translate]!,
      thinking: _current.thinking[TextMode.translate]!,
    );
  }

  Future<String> _checkSystemTranslation() async {
    final serviceVerifier = verifier;
    if (serviceVerifier == null) {
      throw MissingPluginException('未配置翻译验证器');
    }
    return serviceVerifier.checkSystemTranslation(_current.direction);
  }
}
