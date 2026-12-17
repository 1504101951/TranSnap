import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/common/preferences/speech_preferences.dart';

void main() {
  ServiceConfig service(String kind) => ServiceConfig(
    kind: kind,
    id: kind,
    name: kind,
    model: 'demo',
    baseUrl: ServiceConfig.endpoints[kind]!,
  );

  test('无模型服务时不能总结或转录，添加其他模型只解锁总结', () {
    final settings = AppSettings(
      primaryLanguage: 'zh-CN',
      services: [service('google')],
    );
    SpeechCapabilities capabilities() => SpeechCapabilities(
      {PlatformCapability.systemRecognition},
      {'en-US': '英语'},
      hasOpenAI: settings.transcriptionService != null,
    );
    settings.speech.autoSummary = true;
    expect(settings.summaryService, isNull);
    expect(settings.autoSummarize, isFalse);
    expect(capabilities().engines, {SpeechEngine.system});
    settings.services.add(service('anthropic'));
    expect(settings.summaryService?.id, 'anthropic');
    expect(capabilities().engines.contains(SpeechEngine.openAI), isFalse);
    expect(settings.autoSummarize, isTrue);
    settings.services.removeLast();
    expect(settings.autoSummarize, isFalse);
    settings.services.add(service('openai'));
    expect(capabilities().engines.contains(SpeechEngine.openAI), isTrue);
  });

  test('总结优先指定模型，其次默认翻译模型，否则取配置中的首个模型', () {
    final settings = AppSettings(
      primaryLanguage: 'zh-CN',
      services: [
        service('google'),
        service('deepseek'),
        service('anthropic'),
        service('openai'),
      ],
    );
    expect(settings.summaryService?.id, 'deepseek');
    settings.defaultServiceId = 'anthropic';
    expect(settings.summaryService?.id, 'anthropic');
    settings.speech.summaryServiceId = 'openai';
    expect(AppSettings.fromMap(settings.toMap()).summaryService?.id, 'openai');
    settings.services.removeLast();
    expect(settings.summaryService?.id, 'anthropic');
    settings.defaultServiceId = 'google';
    expect(settings.summaryService?.id, 'deepseek');
  });

  test('未指定识别语言时随次要语言变化，匹配系统报告的地区而不混用简繁', () {
    final settings = AppSettings(primaryLanguage: 'ja');
    expect(settings.speechLanguage, 'en');
    settings.secondaryLanguage = 'zh-TW';
    expect(
      SpeechCapabilities.matchLanguage(settings.speechLanguage, [
        'zh-Hans-CN',
        'zh-Hant-TW',
      ]),
      'zh-Hant-TW',
    );
    settings.speech.language = 'en-GB';
    expect(AppSettings.fromMap(settings.toMap()).speechLanguage, 'en-GB');
    expect(SpeechCapabilities.matchLanguage('ja', ['de-DE']), isNull);
  });

  test('新增的可选快捷键与截图和彼此均不能冲突，清空时保留另一项', () {
    const key = (key: 'KeyM', label: 'M', modifiers: 1);
    final settings = AppSettings(
      primaryLanguage: 'en',
      screenshotShortcut: key,
    );
    settings.speech.captionShortcut = key;
    expect(settings.validate, throwsFormatException);
    settings.screenshotShortcut = null;
    settings.speech.meetingShortcut = key;
    expect(settings.validate, throwsFormatException);
    settings.speech.captionShortcut = null;
    final restored = AppSettings.fromMap(settings.toMap());
    restored.validate();
    expect(restored.speech.captionShortcut, isNull);
    expect(restored.speech.meetingShortcut, key);
  });
}
