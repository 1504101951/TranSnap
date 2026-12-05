import 'dart:async';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/error_codes.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/preferences/app_settings.dart';
import '../common/widgets/glass/native_glass.dart';
import '../platform/settings_platform.dart';
import '../translation/engine/translation_types.dart';
import '../translation/providers/provider_selection.dart';
import 'tutorial_constants.dart';

abstract final class TutorialHost {
  static List<NativeGlassSidebarFooter> settingsFooters(
    Set<PlatformCapability> capabilities, {
    MethodChannel channel = const MethodChannel(ChannelNames.settings),
  }) {
    if (!capabilities.contains(PlatformCapability.permissions)) {
      return const [];
    }
    return [
      (
        label: '使用教程',
        icon: LucideIcons.bookOpen,
        onPressed: () {
          unawaited(channel.invokeMethod<void>(TutorialMethods.openTutorial));
        },
      ),
    ];
  }

  static Future<({bool handled, Object? result})> tryHandle(
    MethodCall call, {
    required AppSettings Function() currentSettings,
    required SettingsPlatform platform,
    required Future<String?> Function(String text) detectLanguage,
  }) async {
    if (call.method != TutorialMethods.tutorialTranslate) {
      return (handled: false, result: null);
    }
    final args = Map<Object?, Object?>.from(call.arguments as Map);
    final text = args['text'] as String;
    final current = currentSettings();
    final detected = await detectLanguage(text);
    final resolved = current.inputDirection.resolve(detected);
    final provider = providerForInput(current, platform);
    final buffer = StringBuffer();
    var pairs = const <TranslationPair>[];
    await for (final event in provider.translate(
      TranslationRequest(
        sourceText: text,
        detectedLanguage: resolved.detectedLanguage,
        targetLanguage: resolved.targetLanguage,
      ),
    )) {
      switch (event) {
        case TranslationUpdate(:final addition):
          buffer.write(addition);
        case TranslationCompleted(pairs: final completed):
          pairs = completed;
        case TranslationFailure(:final message):
          throw PlatformException(
            code: ErrorCodes.translateFailed,
            message: message,
          );
      }
    }
    final translatedText = buffer.isNotEmpty
        ? buffer.toString()
        : pairs.map((pair) => pair.translation).join('\n\n');
    return (
      handled: true,
      result: {
        'translatedText': translatedText,
        'targetLanguage': resolved.targetLanguage,
        'detectedLanguage': resolved.detectedLanguage,
      },
    );
  }
}
