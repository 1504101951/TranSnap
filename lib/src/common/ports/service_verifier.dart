import '../preferences/language_direction.dart';
import '../preferences/service_config.dart';

abstract interface class TranslationServiceVerifier {
  Future<String> testService({
    required ServiceConfig config,
    required Map<String, String> credentials,
    required String prompt,
    required bool thinking,
    required bool semanticPairs,
  });

  Future<String> checkSystemTranslation(LanguageDirection direction);
}
