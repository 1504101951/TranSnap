import 'package:flutter/foundation.dart';

import '../constants/protocol/platform_capabilities.dart';
import '../constants/protocol/preference_keys.dart';
import '../constants/protocol/shortcut_keys.dart';
import '../constants/speech.dart';
import 'language_direction.dart';

class SpeechPreferences {
  SpeechPreferences();

  SpeechEngine engine = defaultTargetPlatform == TargetPlatform.windows
      ? SpeechEngine.local
      : SpeechEngine.system;
  String? language;
  String model = SpeechDefaults.model;
  Shortcut? captionShortcut;
  Shortcut? meetingShortcut;
  SoundSource captionSource = SoundSource.system;
  CaptionMode captionMode = CaptionMode.bilingual;
  MeetingSource meetingSource = MeetingSource.both;
  bool autoTranscribe = true;
  bool autoSummary = false;
  String? summaryServiceId;
  String summaryPrompt = SpeechDefaults.summaryPrompt;
  bool identifySpeakers = false;
  bool skipRecordingConsent = false;

  factory SpeechPreferences.fromMap(Map<Object?, Object?> map) {
    final speech = SpeechPreferences();
    T selected<T extends Enum>(String key, List<T> values, T fallback) =>
        values.where((item) => item.name == map[key]).firstOrNull ?? fallback;
    speech.engine = selected(
      PreferenceKeys.speechEngine,
      SpeechEngine.values,
      speech.engine,
    );
    speech.language = map[PreferenceKeys.speechLanguage] as String?;
    speech.model =
        map[PreferenceKeys.transcriptionModel] as String? ?? speech.model;
    speech.captionShortcut = ShortcutKeys.parse(
      map[PreferenceKeys.captionShortcut] as Map?,
    );
    speech.meetingShortcut = ShortcutKeys.parse(
      map[PreferenceKeys.meetingShortcut] as Map?,
    );
    speech.captionSource = selected(
      PreferenceKeys.captionSource,
      SoundSource.values,
      speech.captionSource,
    );
    speech.captionMode = selected(
      PreferenceKeys.captionMode,
      CaptionMode.values,
      speech.captionMode,
    );
    speech.meetingSource = selected(
      PreferenceKeys.meetingSource,
      MeetingSource.values,
      speech.meetingSource,
    );
    speech.autoTranscribe =
        map[PreferenceKeys.autoTranscribe] as bool? ?? speech.autoTranscribe;
    speech.autoSummary =
        map[PreferenceKeys.autoSummary] as bool? ?? speech.autoSummary;
    speech.summaryServiceId = map[PreferenceKeys.summaryServiceId] as String?;
    speech.summaryPrompt =
        map[PreferenceKeys.summaryPrompt] as String? ?? speech.summaryPrompt;
    speech.identifySpeakers =
        map[PreferenceKeys.identifySpeakers] as bool? ??
        speech.identifySpeakers;
    speech.skipRecordingConsent =
        map[PreferenceKeys.skipRecordingConsent] as bool? ??
        speech.skipRecordingConsent;
    return speech;
  }

  Map<String, Object> toMap() => {
    PreferenceKeys.speechEngine: engine.name,
    PreferenceKeys.speechLanguage: ?language,
    PreferenceKeys.transcriptionModel: model,
    if (captionShortcut case final shortcut?)
      PreferenceKeys.captionShortcut: ShortcutKeys.encode(shortcut),
    if (meetingShortcut case final shortcut?)
      PreferenceKeys.meetingShortcut: ShortcutKeys.encode(shortcut),
    PreferenceKeys.captionSource: captionSource.name,
    PreferenceKeys.captionMode: captionMode.name,
    PreferenceKeys.meetingSource: meetingSource.name,
    PreferenceKeys.autoTranscribe: autoTranscribe,
    PreferenceKeys.autoSummary: autoSummary,
    PreferenceKeys.summaryServiceId: ?summaryServiceId,
    PreferenceKeys.summaryPrompt: summaryPrompt,
    PreferenceKeys.identifySpeakers: identifySpeakers,
    PreferenceKeys.skipRecordingConsent: skipRecordingConsent,
  };

  void validate() {
    if (summaryPrompt.trim().isEmpty) {
      throw const FormatException('总结提示词不能为空。');
    }
    if (engine == SpeechEngine.openAI && model.trim().isEmpty) {
      throw const FormatException('请填写转录模型。');
    }
  }
}

class SpeechCapabilities {
  SpeechCapabilities(
    Set<PlatformCapability> capabilities,
    this.systemLanguages, {
    required bool hasOpenAI,
    bool localInstalled = false,
  }) : platform = {
         ...capabilities.where(
           (item) =>
               item != PlatformCapability.localRecognition &&
               item != PlatformCapability.openAITranscription,
         ),
         if (hasOpenAI) PlatformCapability.openAITranscription,
         if (localInstalled) PlatformCapability.localRecognition,
       };

  Set<SpeechEngine> get engines => {
    if (platform.contains(PlatformCapability.localRecognition))
      SpeechEngine.local,
    if (platform.contains(PlatformCapability.systemRecognition) &&
        systemLanguages.isNotEmpty)
      SpeechEngine.system,
    if (platform.contains(PlatformCapability.openAITranscription))
      SpeechEngine.openAI,
  };

  final Set<PlatformCapability> platform;
  final Map<String, String> systemLanguages;

  bool get windows => platform.contains(PlatformCapability.sherpaOnnx);

  String label(SpeechEngine engine) => switch (engine) {
    SpeechEngine.system => '系统语音识别（离线）',
    SpeechEngine.local => '本机语音识别',
    SpeechEngine.openAI => 'OpenAI 转录',
  };

  Iterable<SpeechEngine> get options => [
    windows ? SpeechEngine.local : SpeechEngine.system,
    SpeechEngine.openAI,
  ];

  Map<String, String> languages(SpeechEngine engine) => switch (engine) {
    SpeechEngine.system => systemLanguages,
    SpeechEngine.local => SpeechDefaults.localLanguages,
    SpeechEngine.openAI => LanguageDirection.languages,
  };

  String language(SpeechEngine engine, String preferred) {
    final codes = languages(engine).keys;
    return matchLanguage(preferred, codes) ??
        matchLanguage('en', codes) ??
        'en';
  }

  String? unavailable(SpeechEngine engine) {
    if (engines.contains(engine)) return null;
    return switch (engine) {
      SpeechEngine.local => SpeechDefaults.needsModel,
      SpeechEngine.openAI => SpeechDefaults.noOpenAI,
      SpeechEngine.system => '此设备的系统语音识别不可用。',
    };
  }

  static String? matchLanguage(String preferred, Iterable<String> available) {
    if (available.contains(preferred)) return preferred;
    if (preferred.startsWith('zh-') && available.contains('zh')) return 'zh';
    final desired = LanguageDirection.normalize(preferred);
    return available
        .where((language) => LanguageDirection.normalize(language) == desired)
        .firstOrNull;
  }
}
