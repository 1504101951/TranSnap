import 'package:flutter/services.dart';

import '../common/constants/protocol/method_names.dart';
import 'translation/translation_history.dart';

Object? handleHistoryRequest(TranslationHistoryStore history, MethodCall call) {
  switch (call.method) {
    case DartEngineMethodNames.historyPage:
      final map = Map<Object?, Object?>.from(call.arguments as Map? ?? {});
      final cursor = map['before'] as Map?;
      return [
        for (final row in history.page(
          query: map['query'] as String?,
          source: map['source'] as String?,
          from: map['from'] as int?,
          to: map['to'] as int?,
          before: cursor == null
              ? null
              : (
                  completedAt: cursor['completedAt'] as int,
                  id: cursor['id'] as int,
                ),
        ))
          {
            'id': row.id,
            'sourceText': row.sourceText,
            'translatedText': row.translatedText,
            'detectedLanguage': row.detectedLanguage,
            'targetLanguage': row.targetLanguage,
            'providerId': row.providerId,
            'model': row.model,
            'completedAt': row.completedAt,
            'sourceLabel': row.sourceLabel,
          },
      ];
    case DartEngineMethodNames.historySources:
      return history.sources();
    case DartEngineMethodNames.historyRetention:
      final map = Map<Object?, Object?>.from(call.arguments as Map? ?? {});
      return {
        'days': history.retentionDays,
        'confirmed': history.retentionConfirmed,
        'expiredCount': history.expiredCount(
          map['days'] as int? ?? history.retentionDays,
        ),
      };
    case DartEngineMethodNames.setHistoryRetention:
      final map = Map<Object?, Object?>.from(call.arguments as Map);
      history.setRetention(map['days'] as int);
      return null;
    case DartEngineMethodNames.deleteHistory:
      final map = Map<Object?, Object?>.from(call.arguments as Map);
      history.delete(map['id'] as int);
      return null;
    case DartEngineMethodNames.clearHistory:
      history.clear();
      return null;
    case DartEngineMethodNames.historyRecording:
      return history.recordingEnabled;
    case DartEngineMethodNames.setHistoryRecording:
      final map = Map<Object?, Object?>.from(call.arguments as Map);
      history.recordingEnabled = map['enabled'] == true;
      return null;
    default:
      throw MissingPluginException('未知历史操作：${call.method}');
  }
}
