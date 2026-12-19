import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../common/constants/project_links.dart';
import '../common/constants/protocol/error_codes.dart';
import '../common/constants/speech.dart';
import '../common/constants/translation/network_limits.dart';
import '../common/utils/verified_download.dart';

class SpeechModels {
  SpeechModels(
    Directory installation,
    this.manifest,
    this.base, {
    required this.publish,
    Directory? resources,
  }) {
    bundled = resources != null && manifest.isNotEmpty && _complete(resources);
    directory = bundled ? resources! : installation;
  }

  static Future<SpeechModels> load(
    Directory directory,
    SpeechModel kind,
    void Function() publish, {
    required bool windows,
  }) async {
    const path = 'assets/speech';
    final models =
        jsonDecode(await rootBundle.loadString('$path/models.json')) as Map;
    final base = Uri.parse(
      '${ProjectLinks.repository}/releases/download/${SpeechDefaults.modelRelease}/',
    );
    if (kind == SpeechModel.local) {
      return SpeechModels.windowsRecognition(
        directory,
        models,
        base,
        publish: publish,
      );
    }
    return SpeechModels(
      directory,
      models[windows ? 'windows' : 'macos'] as Map,
      base,
      publish: publish,
      resources: windows
          ? null
          : Directory(
              '${File(Platform.resolvedExecutable).parent.parent.path}/Resources/FluidAudio',
            ),
    );
  }

  factory SpeechModels.windowsRecognition(
    Directory directory,
    Map models,
    Uri base, {
    required void Function() publish,
  }) {
    Map recognition() {
      if (models['windowsSpeech'] case final bundled?) {
        return _recognition(bundled);
      }
      for (final folder in [directory, _stagingDirectory(directory)]) {
        final saved = File('${folder.path}/models.json');
        if (!saved.existsSync()) continue;
        try {
          return _recognition(jsonDecode(saved.readAsStringSync()));
        } on FormatException {
          continue;
        } on FileSystemException {
          continue;
        }
      }
      return const {};
    }

    return SpeechModels(directory, recognition(), base, publish: publish);
  }

  static Map _recognition(Object? raw) {
    const expected = {
      'asr': 'sensevoice-int8-2025-09-09.zip',
      'vad': 'silero-vad-v5.onnx',
    };
    const invalid = FormatException('语音识别模型清单不完整，请稍后重试。');
    if (raw is! Map ||
        raw['files'] is! List ||
        raw['engine'] != 'sherpa-onnx') {
      throw invalid;
    }
    final files = raw['files'] as List;
    if (files.length != expected.length) throw invalid;
    for (final entry in expected.entries) {
      if (!files.any(
        (file) =>
            file is Map &&
            file['role'] == entry.key &&
            file['file'] == entry.value &&
            file['size'] is int &&
            (file['size'] as int) > 0 &&
            file['sha256'] is String &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(file['sha256'] as String),
      )) {
        throw invalid;
      }
    }
    return raw;
  }

  Future<void> _resolve() async {
    final client = _metadata = HttpClient()
      ..connectionTimeout = NetworkLimits.connectionTimeout;
    try {
      final response = await VerifiedDownload.open(
        client,
        base.resolve('models.json'),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(NetworkLimits.idleTimeout)) {
        if (bytes.length + chunk.length > 65536) {
          throw const FormatException('语音识别模型清单过大。');
        }
        bytes.add(chunk);
      }
      final root = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (root is Map && !root.containsKey('windowsSpeech')) {
        throw const FormatException('发布清单尚未包含 Windows 语音识别模型，请等模型发布后重试。');
      }
      manifest = _recognition(root is Map ? root['windowsSpeech'] : null);
      publish();
    } finally {
      client.close(force: true);
      _metadata = null;
    }
  }

  late final Directory directory;
  late final bool bundled;
  Map manifest;
  HttpClient? _metadata;
  final Uri base;
  final void Function() publish;

  static const _compiled = [
    'Segmentation.mlmodelc',
    'FBank.mlmodelc',
    'Embedding.mlmodelc',
    'PldaRho.mlmodelc',
  ];
  Iterable<Map> get _files =>
      (manifest['files'] as List? ?? const []).cast<Map>();
  int get bytes => _files.fold(0, (sum, item) => sum + (item['size'] as int));
  String get _version =>
      sha256.convert(utf8.encode(jsonEncode(manifest))).toString();
  static Directory _stagingDirectory(Directory directory) =>
      Directory('${directory.path}.part');
  int? _progress;
  VerifiedDownload? _transfer;

  bool _complete(Directory folder) {
    for (final item in _files) {
      final name = item['file'] as String;
      if (item['role'] == 'asr') {
        for (final entry in ['model.int8.onnx', 'tokens.txt']) {
          final file = File('${folder.path}/$entry');
          if (!file.existsSync() || file.lengthSync() == 0) return false;
        }
      } else if (name.endsWith('.zip')) {
        for (final model in _compiled) {
          final dir = Directory('${folder.path}/$model');
          if (!dir.existsSync() || dir.listSync().isEmpty) return false;
        }
        final parameters = File('${folder.path}/plda-parameters.json');
        if (!parameters.existsSync() || parameters.lengthSync() == 0) {
          return false;
        }
      } else {
        final file = File('${folder.path}/$name');
        if (!file.existsSync() || file.lengthSync() != item['size']) {
          return false;
        }
      }
    }
    return true;
  }

  bool get installed {
    if (bundled) return true;
    final marker = File('${directory.path}/version');
    if (manifest.isEmpty || !marker.existsSync()) return false;
    try {
      return marker.lengthSync() == 64 &&
          marker.readAsStringSync() == _version &&
          _complete(directory);
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  Map<String, Object> get state => {
    'engine': manifest['engine'] as String? ?? 'sherpa-onnx',
    'needsManifest': manifest.isEmpty,
    'installed': installed,
    'bundled': bundled,
    'total': bytes,
    'progress': ?_progress,
  };

  Future<bool> _verified(File file, Map item) async {
    if (!file.existsSync() || file.lengthSync() != item['size']) return false;
    return (await sha256.bind(file.openRead()).first).toString() ==
        item['sha256'];
  }

  Future<bool> install({Directory? source}) async {
    if (installed) return true;
    if (_transfer != null) {
      throw PlatformException(code: ErrorCodes.modelBusy, message: '模型正在下载。');
    }
    final stage = _stagingDirectory(directory);
    if (source != null) {
      if (manifest.isEmpty) throw const FormatException('缺少模型校验信息，请先联网获取。');
      final path = source.resolveSymbolicLinksSync();
      for (final folder in [directory, stage]) {
        if (!folder.existsSync()) continue;
        final root = folder.resolveSymbolicLinksSync();
        if (path == root || path.startsWith('$root${Platform.pathSeparator}')) {
          throw const FormatException('请选择模型安装目录之外的文件夹。');
        }
      }
    }
    final transfer = _transfer = VerifiedDownload(
      downloadError: ErrorCodes.modelDownload,
      checksumError: ErrorCodes.modelChecksum,
    );
    _progress = 0;
    publish();
    try {
      if (manifest.isEmpty) {
        try {
          await _resolve();
        } catch (_) {
          if (transfer.cancelled) return false;
          rethrow;
        }
      }
      if (transfer.cancelled) return false;
      stage.createSync(recursive: true);
      if (_files.any((file) => file['role'] == 'asr')) {
        File('${stage.path}/models.json')
            .writeAsStringSync(jsonEncode(manifest), flush: true);
      }
      var received = 0;
      final total = bytes;
      void advance(int count) {
        received += count;
        final progress = received * 100 ~/ total;
        if (progress == _progress) return;
        _progress = progress;
        publish();
      }

      for (final item in _files) {
        final name = item['file'] as String;
        final file = File('${stage.path}/$name');
        if (source != null) {
          final original = File('${source.path}/$name');
          if (!original.existsSync()) throw FormatException('所选文件夹缺少「$name」。');
          if (original.lengthSync() != item['size']) {
            throw FormatException('「$name」大小不符，请检查文件版本。');
          }
          await original.copy(file.path);
          if (!await _verified(file, item)) {
            file.deleteSync();
            throw PlatformException(
              code: ErrorCodes.modelChecksum,
              message: '「$name」SHA-256 校验失败，请检查文件。',
            );
          }
          advance(item['size'] as int);
        } else if (await _verified(file, item)) {
          advance(item['size'] as int);
        } else {
          final success = await transfer.fetch(
            url: base.resolve(name),
            destination: file,
            bytes: item['size'] as int,
            checksum: item['sha256'] as String,
            resume: true,
            onChunk: advance,
          );
          if (!success) return false;
        }
        if (transfer.cancelled) return false;
      }
      final archives = [
        for (final item in _files)
          if ((item['file'] as String).endsWith('.zip'))
            File('${stage.path}/${item['file']}'),
      ];
      for (final file in archives) {
        final result = Platform.isWindows
            ? await Process.run(
                '${Platform.environment['SystemRoot']}/System32/tar.exe',
                [
                  '-xf',
                  file.path,
                  '-C',
                  stage.path,
                  'model.int8.onnx',
                  'tokens.txt',
                ],
              )
            : await Process.run('/usr/bin/ditto', [
                '-x',
                '-k',
                file.path,
                stage.path,
              ]);
        if (result.exitCode != 0) {
          throw FileSystemException('模型解压失败。${result.stderr}');
        }
      }
      if (transfer.cancelled) return false;
      if (!_complete(stage)) throw const FileSystemException('模型缺少必要文件，请重试。');
      for (final file in archives) {
        file.deleteSync();
      }
      for (final item in _files) {
        final file = File('${stage.path}/${item['file']}');
        final partial = VerifiedDownload.partialFile(file);
        if (partial.existsSync()) partial.deleteSync();
      }
      File('${stage.path}/version').writeAsStringSync(_version, flush: true);
      if (directory.existsSync()) directory.deleteSync(recursive: true);
      stage.renameSync(directory.path);
      return true;
    } finally {
      if (transfer.cancelled && stage.existsSync()) {
        stage.deleteSync(recursive: true);
      }
      _transfer = null;
      _progress = null;
      publish();
    }
  }

  void cancel() {
    _transfer?.cancel();
    _metadata?.close(force: true);
  }

  void uninstall() {
    if (bundled) return;
    if (_transfer != null) {
      throw PlatformException(code: ErrorCodes.modelBusy, message: '请先取消下载。');
    }
    for (final folder in [directory, _stagingDirectory(directory)]) {
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    }
    publish();
  }
}
