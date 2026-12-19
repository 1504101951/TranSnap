import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../common/constants/translation/document.dart';

class DocumentImageCache {
  DocumentImageCache({this.limit = documentImageBudget});

  final int limit;
  final _items = <(int, bool), ({ui.Image image, int edge})>{};
  int _index = 0;
  int _bytes = 0;

  int get bytes => _bytes;
  ui.Image? get visible =>
      _items[(_index, true)]?.image ?? _items[(_index, false)]?.image;

  int edge(int index, {bool zoomed = false}) =>
      _items[(index, zoomed)]?.edge ?? 0;

  void show(int index, {required bool zoomed}) {
    if (index != _index || !zoomed) _remove((_index, true));
    _index = index;
    final key = (index, false);
    final hit = _items.remove(key);
    if (hit != null) _items[key] = hit;
  }

  bool put(int index, ui.Image image, int edge, {bool zoomed = false}) {
    final key = (index, zoomed);
    final size = image.width * image.height * 4;
    if (size > limit || (zoomed && index != _index)) {
      image.dispose();
      return false;
    }
    final previous = _items[key]?.image;
    final replaced = previous == null
        ? 0
        : previous.width * previous.height * 4;
    while (_bytes - replaced + size > limit) {
      final oldest = _items.keys
          .where((item) => (item.$1 - _index).abs() > 1 && item != key)
          .firstOrNull;
      if (oldest == null) {
        image.dispose();
        return false;
      }
      _remove(oldest);
    }
    _remove(key);
    _items[key] = (image: image, edge: edge);
    _bytes += size;
    return true;
  }

  void _remove((int, bool) key) {
    final image = _items.remove(key)?.image;
    if (image == null) return;
    _bytes -= image.width * image.height * 4;
    image.dispose();
  }

  void dispose() {
    for (final item in _items.values) {
      item.image.dispose();
    }
    _items.clear();
    _bytes = 0;
  }
}

typedef _ImageRequest = ({int index, int number, int edge, bool zoomed});

class DocumentImages extends ChangeNotifier {
  DocumentImages(this.render);

  final Future<Uint8List> Function(int number, int longestEdge) render;
  final _cache = DocumentImageCache();
  final _loading = <_ImageRequest>{};
  String? error;
  ui.Image? get image => _cache.visible;
  List<_ImageRequest> _requests = [];

  void show(List<int> pages, int index, int edge, double zoom) {
    final base = edge.clamp(1, documentMaxEdge);
    final detail = (base * zoom).ceil().clamp(base, documentMaxEdge);
    _cache.show(index, zoomed: detail > base);
    error = null;
    _requests = [
      (index: index, number: pages[index], edge: base, zoomed: false),
      if (detail > base)
        (index: index, number: pages[index], edge: detail, zoomed: true),
      for (final adjacent in [index - 1, index + 1])
        if (adjacent >= 0 && adjacent < pages.length)
          (index: adjacent, number: pages[adjacent], edge: base, zoomed: false),
    ];
    _schedule();
  }

  void _schedule() {
    while (_requests.isNotEmpty) {
      final request = _requests.first;
      if (_cache.edge(request.index, zoomed: request.zoomed) >= request.edge) {
        _requests.removeAt(0);
        continue;
      }
      if (_loading.isNotEmpty && request.index != _cache._index) return;
      if (_loading.length >= 2 || _loading.contains(request)) return;
      _loading.add(request);
      unawaited(_load(request));
      return;
    }
  }

  Future<void> _load(_ImageRequest request) async {
    final index = request.index;
    String? failure;
    try {
      final bytes = await render(request.number, request.edge);
      if (!_requests.contains(request)) return;
      final image = await _decode(bytes);
      if (!_requests.contains(request)) {
        image.dispose();
        return;
      }
      if (!_cache.put(index, image, request.edge, zoomed: request.zoomed)) {
        throw const FormatException('页面图像超出显示上限。');
      }
    } on PlatformException catch (e) {
      failure = e.message ?? e.code;
    } on FormatException catch (e) {
      failure = e.message;
    } finally {
      _loading.remove(request);
      if (_requests.remove(request) && index == _cache._index) {
        error = failure;
        notifyListeners();
      }
      _schedule();
    }
  }

  static Future<ui.Image> _decode(Uint8List data) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(data);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width > documentMaxEdge ||
          descriptor.height > documentMaxEdge) {
        throw const FormatException('页面图像超出显示上限。');
      }
      codec = await descriptor.instantiateCodec();
      return (await codec.getNextFrame()).image;
    } on FormatException {
      rethrow;
    } on Exception {
      throw const FormatException('无法解码文档页面。');
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  @override
  void dispose() {
    _requests.clear();
    _cache.dispose();
    super.dispose();
  }
}
