import 'package:characters/characters.dart';

import '../common/constants/speech.dart';
import '../common/constants/translation/text_limits.dart';
import '../common/constants/translation/text_mode.dart';
import '../common/preferences/app_settings.dart';
import '../translation/engine/translation_types.dart';
import '../translation/providers/api_translation_provider.dart';

List<String> summarySections(
  String text, {
  int limit = TextLimits.translationInput,
}) {
  final sections = <String>[];
  var offset = 0;
  var nextLine = text.indexOf('\n');
  while (text.length - offset > limit) {
    final boundary = offset + limit;
    final int end;
    if (nextLine >= 0 && nextLine < boundary) {
      end = text.lastIndexOf('\n', boundary - 1) + 1;
      nextLine = text.indexOf('\n', end);
    } else {
      end = CharacterRange.at(text, boundary).stringBeforeLength;
      if (end == offset) throw const FormatException('单个字符超出总结长度限制。');
    }
    sections.add(text.substring(offset, end));
    offset = end;
  }
  if (offset < text.length) sections.add(text.substring(offset));
  return sections;
}

Future<String> summarizeMeeting(
  String transcript,
  Future<String> Function(String text, bool merge) generate, {
  int limit = TextLimits.translationInput,
}) async {
  var text = transcript.trim();
  if (text.isEmpty) throw const FormatException('没有可总结的转写文字。');
  var merge = false;
  while (text.length > limit) {
    final summaries = <String>[];
    for (final section in summarySections(text, limit: limit)) {
      if (section.trim().isNotEmpty) {
        summaries.add(await generate(section, merge));
      }
    }
    final shorter = summaries.join('\n\n');
    if (shorter.length >= text.length) {
      throw const FormatException('分段总结过长，请缩短总结提示词要求后重试。');
    }
    text = shorter;
    merge = true;
  }
  return generate(text, merge);
}

Future<String> generateMeetingSummary(
  String transcript,
  AppSettings settings,
  Future<Map<String, String>> Function(String id) credentials,
  bool Function() active,
) {
  final service = settings.summaryService;
  if (service == null) throw const FormatException(SpeechDefaults.noModel);
  return summarizeMeeting(transcript, (text, merge) async {
    if (!active()) throw StateError('录音已关闭。');
    final provider = ApiTranslationProvider(
      config: service,
      credentials: () => credentials(service.id),
      mode: TextMode.explain,
      prompt:
          '${settings.speech.summaryPrompt}\n使用 target_language 指定的语言。'
          '${merge ? '合并各段会议总结，消除重复，保留不同的决定、负责人和待办。' : ''}',
      thinking: false,
      semanticPairs: false,
    );
    final buffer = StringBuffer();
    await for (final event in provider.translate(
      TranslationRequest(
        sourceText: text,
        targetLanguage: settings.primaryLanguage,
      ),
    )) {
      if (!active()) throw StateError('录音已关闭。');
      switch (event) {
        case TranslationUpdate(:final addition):
          buffer.write(addition);
        case TranslationFailure(:final message):
          throw FormatException(message);
        case TranslationCompleted():
          return buffer.toString().trim();
      }
    }
    throw const FormatException('服务未返回完整总结。');
  });
}
