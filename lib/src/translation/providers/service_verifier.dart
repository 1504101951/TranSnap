import 'package:flutter/services.dart';

import '../../common/constants/protocol/error_codes.dart';
import '../../common/constants/translation/system_translation.dart';
import '../../common/ports/service_verifier.dart';
import '../../common/preferences/language_direction.dart';
import '../../common/preferences/service_config.dart';
import '../engine/translation_types.dart';
import 'api_translation_provider.dart';
import 'apple_translation_provider.dart';

class DefaultTranslationServiceVerifier implements TranslationServiceVerifier {
  const DefaultTranslationServiceVerifier();

  @override
  Future<String> testService({
    required ServiceConfig config,
    required Map<String, String> credentials,
    required String prompt,
    required bool thinking,
    required bool semanticPairs,
  }) async {
    final provider = ApiTranslationProvider(
      config: config,
      credentials: () async => credentials,
      prompt: prompt,
      thinking: thinking,
      semanticPairs: semanticPairs,
    );
    final result = StringBuffer();
    var completed = false;
    await for (final event in provider.translate(
      const TranslationRequest(
        sourceText: 'Hello world.',
        detectedLanguage: 'en',
        targetLanguage: 'zh-CN',
      ),
    )) {
      switch (event) {
        case TranslationUpdate(:final addition):
          result.write(addition);
        case TranslationCompleted():
          completed = true;
        case TranslationFailure(:final message):
          throw PlatformException(
            code: ErrorCodes.testFailed,
            message: message,
          );
      }
    }
    if (!completed) {
      throw PlatformException(
        code: ErrorCodes.testFailed,
        message: incompleteTranslationMessage,
      );
    }
    return result.toString();
  }

  @override
  Future<String> checkSystemTranslation(LanguageDirection direction) async {
    final primary = direction.primaryCode;
    final secondary = direction.secondaryCode;
    final pairs = [
      if (secondary != null) ...[(primary, secondary), (secondary, primary)],
      if (secondary == null && primary != 'en') ('en', primary),
    ];
    if (pairs.isEmpty) return '主要语言为英文且未设置次要语言，翻译时按原文语言检查语言包。';
    final statuses = await AppleTranslationProvider().statuses(pairs);
    final labels = [
      for (final (source, target) in pairs)
        AppleTranslationProvider.pairLabel(source, target),
    ];
    final unsupported = [
      for (final (index, status) in statuses.indexed)
        if (status == SystemTranslationStatus.unsupported) labels[index],
    ];
    if (unsupported.isNotEmpty) {
      throw PlatformException(
        code: ErrorCodes.testFailed,
        message: '${ServiceConfig.systemName}不支持：${unsupported.join('、')}。',
      );
    }
    final missing = [
      for (final (index, status) in statuses.indexed)
        if (status == SystemTranslationStatus.supported) labels[index],
    ];
    if (missing.isNotEmpty) {
      throw PlatformException(
        code: ErrorCodes.testFailed,
        message:
            '缺少语言包：${missing.join('、')}。${AppleTranslationProvider.downloadHint}',
      );
    }
    return '语言包已安装：${labels.join('、')}';
  }
}
