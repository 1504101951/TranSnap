import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../common/preferences/service_config.dart';
import '../engine/translation_types.dart';
import '../engine/numbered_batch.dart';
import '../engine/paragraph_translation.dart';

class UnofficialGoogleProvider implements BatchTranslationProvider {
  UnofficialGoogleProvider({
    this.endpoint = ServiceConfig.builtinEndpoint,
    this.requestTimeout = const Duration(seconds: 30),
  });

  @override
  final String id = ServiceConfig.builtinId;
  @override
  bool get usesSlidingContext => false;

  @override
  bool get allowsParallelBatches => true;
  final String endpoint;
  final Duration requestTimeout;

  @override
  Stream<TranslationEvent> translate(TranslationRequest request) {
    return translateParagraphBatches(
      this,
      request,
      maxItems: batchItemLimit,
      maxChars: batchCharLimit,
    );
  }

  @override
  Stream<BatchTranslationEvent> translateBatch(
    BatchTranslationRequest request, {
    required HttpClient client,
  }) {
    final events = StreamController<BatchTranslationEvent>();
    var active = true;
    HttpClientRequest? pending;
    StreamIterator<String>? responseBody;

    Future<void> stop() async {
      if (!active) return;
      active = false;
      pending?.abort();
      await responseBody?.cancel();
    }

    void emit(BatchTranslationEvent event) {
      if (active && !events.isClosed) events.add(event);
    }

    Future<void> run() async {
      final connection = await _open(
        client,
        q: [for (final text in request.texts) singleLineParagraph(text)]
            .join('\n'),
        detected: request.detectedLanguage,
        target: request.targetLanguage,
      );
      if (!active) {
        connection.abort();
        return;
      }
      pending = connection;
      final response = await connection.close();
      if (!active) {
        await response.listen(null).cancel();
        return;
      }
      final chunks = StreamIterator(utf8.decoder.bind(response));
      responseBody = chunks;
      final body = StringBuffer();
      while (await chunks.moveNext()) {
        body.write(chunks.current);
      }
      if (!active) return;
      final status = response.statusCode;
      if (status < 200 || status >= 300) {
        final location =
            response.headers.value(HttpHeaders.locationHeader) ?? '';
        emit(
          BatchFailure(
            _statusMessage(status, location),
            status == 429
                ? TranslationFailureKind.rateLimited
                : status >= 500
                ? TranslationFailureKind.transient
                : TranslationFailureKind.service,
            retryAfter: parseRetryAfter(response.headers.value('retry-after')),
          ),
        );
        return;
      }
      final text = parseTranslatedText(body.toString());
      final translations = request.texts.length == 1
          ? [text]
          : text.split('\n');
      if (translations.length == request.texts.length) {
        for (final (index, item) in translations.indexed) {
          emit(BatchItemUpdate(index, item));
        }
      }
      emit(const BatchCompleted());
    }

    events.onListen = () async {
      try {
        await run().timeout(requestTimeout);
      } on TimeoutException {
        emit(
          const BatchFailure(
            translationTimeoutMessage,
            TranslationFailureKind.transient,
          ),
        );
      } on SocketException {
        emit(
          const BatchFailure(
            '谷歌翻译无法连接，请检查网络。',
            TranslationFailureKind.transient,
          ),
        );
      } on FormatException {
        emit(
          const BatchFailure(
            '谷歌翻译返回了无法解析的响应。',
            TranslationFailureKind.transient,
          ),
        );
      } catch (_) {
        emit(const BatchFailure('谷歌翻译请求失败。', TranslationFailureKind.transient));
      } finally {
        await stop();
        await events.close();
      }
    };
    events.onCancel = stop;
    return events.stream;
  }

  Future<HttpClientRequest> _open(
    HttpClient client, {
    required String q,
    required String? detected,
    required String target,
  }) async {
    final connection = await client.postUrl(Uri.parse(endpoint));
    connection.followRedirects = false;
    connection.headers.set(
      'Content-Type',
      'application/x-www-form-urlencoded;charset=UTF-8',
    );
    connection.headers.set('User-Agent', 'Mozilla/5.0');
    connection.write(
      Uri(
        queryParameters: {
          'client': 'gtx',
          'sl': detected ?? 'auto',
          'tl': target,
          'dt': 't',
          'q': q,
        },
      ).query,
    );
    return connection;
  }

  static String _statusMessage(int status, String location) {
    if (status >= 300 && status < 400) {
      if (location.toLowerCase().contains('/sorry')) {
        return '谷歌翻译触发风控验证（HTTP $status），请切换网络节点或改用其他翻译服务。';
      }
      return '谷歌翻译被重定向拦截（HTTP $status），可能触发了风控验证或网络跳转，请切换网络节点或改用其他翻译服务。';
    }
    if (status == 429) {
      return '谷歌翻译请求过于频繁（HTTP 429），请稍后重试或改用其他翻译服务。';
    }
    return '谷歌翻译请求失败（HTTP $status）。';
  }

  static String parseTranslatedText(String raw) {
    var payload = raw.trim();
    if (payload.startsWith(")]}'")) {
      payload = payload.substring(4);
    }
    final decoded = jsonDecode(payload);
    if (decoded is! List || decoded.isEmpty || decoded.first is! List) {
      throw const FormatException('unreadable');
    }
    final sentences = decoded.first as List;
    final buffer = StringBuffer();
    for (final sentence in sentences) {
      if (sentence is List && sentence.isNotEmpty && sentence.first is String) {
        buffer.write(sentence.first);
      }
    }
    final text = buffer.toString();
    if (text.trim().isEmpty) {
      throw const FormatException('empty');
    }
    return text;
  }
}
