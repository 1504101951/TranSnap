import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/protocol/error_codes.dart';
import '../../common/constants/translation/document.dart';
import '../../common/preferences/app_settings.dart';
import '../../common/preferences/service_config.dart';
import '../../common/widgets/recognition/markdown_view.dart';
import '../engine/translation_types.dart';
import '../live/live_region_session.dart';

class DocumentTranslator {
  DocumentTranslator(this.translator);

  final LiveRegionSession translator;
  String? _id;
  int _generation = 0;

  Future<Object?> handle(MethodCall call, AppSettings settings) async {
    final args = call.arguments as Map;
    final id = args['id'] as String;
    if (call.method == DartEngineMethodNames.prepareDocument) {
      _id = id;
      translator.start(
        AppSettings.fromMap(settings.toMap())..secondaryLanguage = null,
        ++_generation,
      );
      final service = settings.services
          .where((item) => item.id == settings.defaultServiceId)
          .firstOrNull;
      return {
        'service':
            service?.displayName ??
            (settings.defaultServiceId == ServiceConfig.systemId
                ? ServiceConfig.systemName
                : ServiceConfig.builtinName),
        'target':
            AppSettings.languages[settings.primaryLanguage] ??
            settings.primaryLanguage,
        'billable': service != null,
      };
    }
    if (_id != id) return null;
    switch (call.method) {
      case MethodNames.cancelDocument:
        _id = null;
        translator.discard(++_generation);
      case DartEngineMethodNames.pauseDocument:
        if (args['paused'] as bool) {
          translator.pause(++_generation);
        } else {
          translator.resume(++_generation);
        }
      case DartEngineMethodNames.translateDocumentPage:
        try {
          return await translator.translateParagraphs(
            List<String>.from(args['texts'] as List),
          );
        } on TranslationFailure catch (failure) {
          throw PlatformException(
            code: ErrorCodes.translateFailed,
            message: failure.message,
          );
        }
    }
    return null;
  }
}

const documentPageLimit = 500;
const pageLimitMessage = '一次最多翻译 $documentPageLimit 页，请填写页范围。';

List<int> documentPages(String input, int total) {
  const tooMany = FormatException(pageLimitMessage);
  final range = RegExp(r'^(\d+)(?:\s*-\s*(\d+))?$');
  final numbers = <int>{};
  final value = input.trim();
  if (value.isEmpty && total > documentPageLimit) throw tooMany;
  for (final part in (value.isEmpty ? '1-$total' : value).split(
    RegExp('[,，]'),
  )) {
    final match = range.firstMatch(part.trim());
    if (match == null) throw const FormatException('请输入页码或页范围，如 1-5, 8。');
    final from = int.tryParse(match[1]!);
    final to = int.tryParse(match[2] ?? match[1]!);
    if (from == null || to == null || from < 1 || to < from || to > total) {
      throw FormatException('页码应在 1 到 $total 之间，起始页不能大于结束页。');
    }
    if (to - from >= documentPageLimit) throw tooMany;
    for (var number = from; number <= to; number++) {
      numbers.add(number);
      if (numbers.length > documentPageLimit) throw tooMany;
    }
  }
  return numbers.toList()..sort();
}

List<String> documentParagraphs(String text) => [
  for (final block in parseMarkdownBlocks(text))
    ...switch (block) {
      MarkdownHeading(:final text) || MarkdownParagraph(:final text) => [text],
      MarkdownList(:final items) => items,
      MarkdownTable(:final rows) => [
        for (final row in rows) row.join('\t').trim(),
      ],
    },
].where((p) => p.trim().isNotEmpty).toList();

class DocumentPage {
  DocumentPage(this.number);
  final int number;
  String? error;
  List<TranslationPair>? pairs;
  bool get pending => pairs == null && error == null;
}

class DocumentSession extends ChangeNotifier {
  DocumentSession({
    required this.read,
    required this.translate,
    required this.pause,
  });

  final Future<String> Function(int page) read;
  final Future<List<String>> Function(List<String> texts) translate;
  final ValueChanged<bool> pause;
  final pages = <DocumentPage>[];
  var paused = false;
  var _running = false;
  var _closed = false;
  DocumentPage? current;
  bool get incomplete => pages.any((page) => page.pairs == null);
  bool get hasResults => pages.any((page) => page.pairs != null);
  bool get hasFailures => pages.any((page) => page.error != null);
  bool get hasPending => pages.any((page) => page.pending);

  Future<void> start(String range, int total) {
    final selected = documentPages(range, total);
    pages.addAll(selected.map(DocumentPage.new));
    return _process();
  }

  void togglePause() {
    paused = !paused;
    pause(paused);
    notifyListeners();
    if (!paused) unawaited(_process());
  }

  Future<void> retry([DocumentPage? selected]) {
    for (final page in pages) {
      if (selected == null || identical(selected, page)) page.error = null;
    }
    notifyListeners();
    return _process();
  }

  Future<void> _process() async {
    if (_running || _closed) return;
    _running = true;
    try {
      while (!paused && !_closed) {
        final page = pages.where((page) => page.pending).firstOrNull;
        if (page == null) break;
        current = page;
        notifyListeners();
        try {
          final raw = await read(page.number);
          if (_closed || paused) return;
          final texts = documentParagraphs(raw);
          final translated = texts.isEmpty
              ? <String>[]
              : await translate(texts);
          if (_closed) return;
          if (translated.length != texts.length) {
            throw const FormatException(paragraphCountMismatchMessage);
          }
          page.pairs = [
            for (final (index, source) in texts.indexed)
              TranslationPair(source, translated[index]),
          ];
        } on PlatformException catch (error) {
          page.error = error.message ?? error.code;
        } on FormatException catch (error) {
          page.error = error.message;
        }
        if (!_closed) notifyListeners();
      }
    } finally {
      _running = false;
    }
  }

  String export(DocumentExport format) {
    final output = <String>[];
    for (final page in pages) {
      final pairs = page.pairs;
      if (pairs == null) continue;
      if (format != DocumentExport.text) output.add('## 第 ${page.number} 页');
      for (final pair in pairs) {
        if (format == DocumentExport.bilingual) output.add(pair.source);
        output.add(pair.translation);
      }
    }
    return output.join('\n\n');
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
