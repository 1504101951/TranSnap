import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/protocol/error_codes.dart';
import '../../common/constants/translation/document.dart';
import '../../common/preferences/app_settings.dart';
import '../../common/preferences/service_config.dart';
import '../../common/widgets/recognition/ocr_overlay.dart';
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
          final result = await translator.translateParagraphs(
            List<String>.from(args['texts'] as List),
          );
          return {'texts': result.texts, 'alreadyTarget': result.alreadyTarget};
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

class DocumentLayout {
  const DocumentLayout(this.size, this.blocks, this.indices);

  factory DocumentLayout.fromMap(Map data) {
    final size = Size(
      (data['width'] as num).toDouble(),
      (data['height'] as num).toDouble(),
    );
    if (size.isEmpty || !size.isFinite) throw const FormatException('页面尺寸无效。');
    final bounds = Offset.zero & size;
    final blocks = <OcrOverlay>[];
    final indices = <int>[];
    for (final (index, raw) in (data['blocks'] as List).indexed) {
      final block = OcrOverlay.fromMap(raw as Map, Offset.zero);
      if (!block.rect.isFinite || block.text.trim().isEmpty) continue;
      final rect = block.rect.intersect(bounds);
      if (rect.isEmpty) continue;
      blocks.add(OcrOverlay(text: block.text, rect: rect));
      indices.add(index);
    }
    return DocumentLayout(size, blocks, indices);
  }

  final Size size;
  final List<OcrOverlay> blocks;
  final List<int> indices;
}

class DocumentPage {
  DocumentPage(this.number);

  final int number;
  DocumentLayout? layout;
  ParagraphResult? result;
  String? error;
  late final Map<int, String> changes = {
    for (final (index, text) in result!.texts.indexed)
      if (text != layout!.blocks[index].text) layout!.indices[index]: text,
  };

  bool get pending => result == null && error == null;
}

class DocumentSession extends ChangeNotifier {
  DocumentSession({
    required this.read,
    required this.translate,
    required this.pause,
  });

  final Future<DocumentLayout> Function(int page) read;
  final Future<ParagraphResult> Function(List<String> texts) translate;
  final ValueChanged<bool> pause;
  final pages = <DocumentPage>[];
  var paused = false;
  static const _extractionLimit = 2;
  final _reading = <DocumentPage>{};
  Completer<void>? _waiting;
  var _running = false;
  var _closed = false;
  int _first = 0;
  int _index = 0;

  int get index => _index;
  DocumentPage get current => pages[_index];
  int get completed => pages.where((page) => page.result != null).length;
  bool get incomplete => completed < pages.length;
  bool get hasResults => pages.any((page) => page.result != null);
  bool get hasFailures => pages.any((page) => page.error != null);
  bool get hasPending => pages.any((page) => page.pending);

  Future<void> start(String range, int total) {
    final selected = documentPages(range, total);
    pages.addAll(selected.map(DocumentPage.new));
    notifyListeners();
    return _process();
  }

  void select(int index) {
    if (index < 0 || index >= pages.length || index == _index) return;
    _index = index;
    if (current.pending) {
      _first = index;
      _wake();
    }
    notifyListeners();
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
    if (current.pending) {
      _first = index;
      _wake();
    }
    notifyListeners();
    return _process();
  }

  Iterable<DocumentPage> get _pending sync* {
    for (var offset = 0; offset < pages.length; offset++) {
      final page = pages[(_first + offset) % pages.length];
      if (page.pending) yield page;
    }
  }

  void _wake() {
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete();
  }

  Future<void> _process() async {
    if (_running || _closed) return;
    _running = true;
    try {
      while (!paused && !_closed) {
        final queue = _pending.take(_extractionLimit).toList();
        if (queue.isEmpty) break;
        for (final page in pages) {
          if (page.pending && !queue.contains(page)) page.layout = null;
        }
        final page = queue.first;
        if (page.layout == null) {
          final waiting = _waiting = Completer<void>();
          final ready = queue.where((item) => item.layout != null).length;
          if (_reading.length + ready < _extractionLimit &&
              !_reading.contains(page)) {
            unawaited(_read(page));
          }
          await waiting.future;
          continue;
        }
        if (queue.length > 1 && queue.last.layout == null && _reading.isEmpty) {
          unawaited(_read(queue.last));
        }
        await _translate(page);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _read(DocumentPage page) async {
    _reading.add(page);
    try {
      final layout = await read(page.number);
      if (_closed) return;
      page.layout = layout;
    } on PlatformException catch (error) {
      page.error = error.message ?? error.code;
    } on FormatException catch (error) {
      page.error = error.message;
    } finally {
      _reading.remove(page);
      _wake();
    }
    if (!_closed && (page == current || page.error != null)) notifyListeners();
  }

  Future<void> _translate(DocumentPage page) async {
    final texts = [for (final block in page.layout!.blocks) block.text];
    try {
      final result = texts.isEmpty
          ? (texts: <String>[], alreadyTarget: false)
          : await translate(texts);
      if (_closed) return;
      if (result.texts.length != texts.length) {
        throw const FormatException(paragraphCountMismatchMessage);
      }
      page.result = result;
    } on PlatformException catch (error) {
      page.error = error.message ?? error.code;
    } on FormatException catch (error) {
      page.error = error.message;
    }
    if (!_closed) notifyListeners();
  }

  List<Map<String, Object>> get translatedPages => [
    for (final page in pages)
      if (page.result != null) {'number': page.number, 'texts': page.changes},
  ];

  String export(DocumentExport format) {
    final output = <String>[];
    for (final page in pages) {
      final result = page.result;
      if (result == null) continue;
      if (format != DocumentExport.text) output.add('## 第 ${page.number} 页');
      for (final (index, translation) in result.texts.indexed) {
        if (format == DocumentExport.bilingual) {
          output.add(page.layout!.blocks[index].text);
        }
        output.add(translation);
      }
    }
    return output.join('\n\n');
  }

  @override
  void dispose() {
    _closed = true;
    _wake();
    pages.clear();
    super.dispose();
  }
}
