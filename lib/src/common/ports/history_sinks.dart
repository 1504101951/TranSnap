abstract interface class TranslationHistorySink {
  void insert({
    required String sourceText,
    required String translatedText,
    required String detectedLanguage,
    required String targetLanguage,
    required String providerId,
    String? model,
    required int completedAt,
    String? sourceLabel,
  });
}

abstract interface class VocabularySink {
  void addWord({
    required String word,
    required String translation,
    required String definition,
    required int addedAt,
  });
}
