import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/protocol/error_codes.dart';
import '../../common/constants/translation/document.dart';
import '../../common/preferences/app_settings.dart';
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
      return null;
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
            terms: true,
          );
          return {
            'texts': result.texts,
            'alreadyTarget': result.alreadyTarget,
            'terms': result.terms,
          };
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

class DocumentRegion {
  const DocumentRegion(this.bounds, this.source, this.target);

  factory DocumentRegion.fromMap(Map data) {
    Rect rect(Object? value) {
      final [left, top, width, height] = List<double>.from(value! as List);
      return Rect.fromLTWH(left, top, width, height);
    }

    return DocumentRegion(
      rect(data['bounds']),
      [for (final item in data['source'] as List) rect(item)],
      [for (final item in data['target'] as List) rect(item)],
    );
  }

  final Rect bounds;
  final List<Rect> source;
  final List<Rect> target;
}

class DocumentChanges {
  const DocumentChanges(this.texts, [this.terms = const {}]);

  final Map<int, String> texts;
  final Map<int, List<List<int>>> terms;

  Map<String, Object> get arguments => {'texts': texts, 'terms': terms};
}

class DocumentPage {
  DocumentPage(this.number);

  final int number;
  DocumentLayout? layout;
  ParagraphResult? _result;
  String? error;
  DocumentChanges? changes;
  Map<int, DocumentRegion> regions = const {};

  ParagraphResult? get result => _result;
  set result(ParagraphResult? value) {
    _result = value;
    regions = const {};
    final texts = {
      if (value != null)
        for (final (index, text) in value.texts.indexed)
          if (text != layout!.blocks[index].text) layout!.indices[index]: text,
    };
    changes = texts.isEmpty
        ? null
        : DocumentChanges(texts, {
            for (final MapEntry(:key, :value) in value!.terms.entries)
              layout!.indices[key]: value,
          });
  }

  Rect area(int index, {required bool translated}) {
    final region = translated ? regions[layout!.indices[index]] : null;
    return region?.bounds ?? layout!.blocks[index].rect;
  }

  List<Rect> marks({required bool translated}) => [
    for (final region in regions.values)
      if (region.source.isNotEmpty && region.target.isNotEmpty)
        ...translated ? region.target : region.source,
  ];

  bool get pending => result == null && error == null;
}

class DocumentSession extends ChangeNotifier {
  DocumentSession({
    required this.read,
    required this.translate,
    required this.locate,
    required this.pause,
  });

  final Future<DocumentLayout> Function(int page) read;
  final Future<ParagraphResult> Function(List<String> texts) translate;
  final Future<Map<int, DocumentRegion>> Function(DocumentPage page) locate;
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

  Future<void> start(int total) {
    pages.addAll([
      for (var number = 1; number <= total; number++) DocumentPage(number),
    ]);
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

  Future<void> retranslate() {
    current.result = null;
    return retry(current);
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
          ? const ParagraphResult([])
          : await translate(texts);
      if (_closed) return;
      if (result.texts.length != texts.length) {
        throw const FormatException(paragraphCountMismatchMessage);
      }
      page.result = result;
      if (page.changes != null) {
        final regions = await locate(page);
        if (identical(page.result, result)) page.regions = regions;
      }
    } on PlatformException catch (error) {
      page
        ..result = null
        ..error = error.message ?? error.code;
    } on FormatException catch (error) {
      page
        ..result = null
        ..error = error.message;
    }
    if (!_closed) notifyListeners();
  }

  List<Map<String, Object>> get translatedPages => [
    for (final page in pages)
      if (page.result != null)
        {'number': page.number, ...?page.changes?.arguments},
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
