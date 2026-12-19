import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/error_codes.dart';
import 'package:transnap/src/speech/speech_models.dart';

void main() {
  late Directory directory;
  late HttpServer server;
  late Uri base;
  final payloads = <String, List<int>>{};
  Completer<void>? stall;
  var rangeOnly = false;

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('speech-library-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}/');
    payloads.clear();
    stall = null;
    rangeOnly = false;
    server.listen((request) async {
      final bytes = payloads[request.uri.pathSegments.last]!;
      if (rangeOnly) {
        final start = bytes.length ~/ 2;
        if (request.headers.value('range') != 'bytes=$start-') {
          request.response.statusCode = 416;
        } else {
          request.response.statusCode = 206;
          request.response.headers.set(
            'Content-Range',
            'bytes $start-${bytes.length - 1}/${bytes.length}',
          );
          request.response.add(bytes.sublist(start));
        }
      } else {
        request.response.contentLength = bytes.length;
        request.response.add(bytes.sublist(0, bytes.length ~/ 2));
        await request.response.flush();
        await stall?.future;
        request.response.add(bytes.sublist(bytes.length ~/ 2));
      }
      await request.response.close();
    });
  });
  tearDown(() async {
    if (stall case final gate? when !gate.isCompleted) gate.complete();
    await server.close(force: true);
    directory.deleteSync(recursive: true);
  });

  SpeechModels models({void Function()? publish}) => SpeechModels(
    Directory('${directory.path}/models'),
    {
      'engine': 'test',
      'files': [
        for (final MapEntry(key: name, value: bytes) in payloads.entries)
          {
            'file': name,
            'size': bytes.length,
            'sha256': sha256.convert(bytes).toString(),
          },
      ],
    },
    base,
    publish: publish ?? () {},
  );

  test('同样长度的错误权重不能启用，全部文件校验通过后才可用，卸载清理完整目录', () async {
    payloads['seg.onnx'] = [1, 2, 3, 4];
    payloads['embed.onnx'] = [5, 6, 7, 8];
    payloads['tokens.txt'] = utf8.encode('字典');
    final library = models();
    payloads['embed.onnx']![0] = 9;
    await expectLater(
      library.install(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          ErrorCodes.modelChecksum,
        ),
      ),
    );
    expect(library.installed, isFalse);
    payloads['embed.onnx']![0] = 5;
    expect(await library.install(), isTrue);
    expect(library.installed, isTrue);
    library.uninstall();
    expect(library.installed, isFalse);
    expect(directory.listSync(), isEmpty);
  });

  test('离线导入要求完整且匹配的原始文件，失败和卸载都保留源目录', () async {
    payloads['seg.onnx'] = [1, 2, 3, 4];
    payloads['embed.onnx'] = [5, 6, 7, 8];
    final library = models();
    await server.close(force: true);
    final partial = File('${directory.path}/models.part/seg.onnx.part')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2]);
    final source = directory.createTempSync('source');
    final first = File('${source.path}/seg.onnx')
      ..writeAsBytesSync(payloads['seg.onnx']!);
    final second = File('${source.path}/embed.onnx');
    await expectLater(library.install(source: source), throwsFormatException);
    second.writeAsBytesSync([5, 6]);
    await expectLater(library.install(source: source), throwsFormatException);
    second.writeAsBytesSync([5, 6, 7, 0]);
    await expectLater(
      library.install(source: source),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          ErrorCodes.modelChecksum,
        ),
      ),
    );
    expect(library.installed, isFalse);
    expect(second.readAsBytesSync(), [5, 6, 7, 0]);
    expect(partial.readAsBytesSync(), [1, 2]);
    second.writeAsBytesSync(payloads['embed.onnx']!);
    expect(await library.install(source: source), isTrue);
    expect(library.installed, isTrue);
    expect(
      File('${library.directory.path}/seg.onnx.part').existsSync(),
      isFalse,
    );
    library.uninstall();
    expect(first.readAsBytesSync(), payloads['seg.onnx']);
    expect(second.readAsBytesSync(), payloads['embed.onnx']);
  });

  test('连接断开时提示 TLS 握手失败，续传文件不因握手中断丢失', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(socket.close);
    socket.listen((client) => client.listen((_) => client.destroy()));
    base = Uri.parse('https://127.0.0.1:${socket.port}/');
    payloads['audio.onnx'] = [2, 4, 6, 8];
    final library = models();
    final partial = File('${directory.path}/models.part/audio.onnx.part')
      ..createSync(recursive: true)
      ..writeAsBytesSync([2, 4]);
    await expectLater(
      library.install(),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.message,
          'message',
          contains('TLS 握手失败'),
        ),
      ),
    );
    expect(library.installed, isFalse);
    expect(partial.readAsBytesSync(), [2, 4]);
  });

  test('已保存半份文件时，从缺少的字节继续，并校验合并结果', () async {
    rangeOnly = true;
    payloads['audio.onnx'] = [2, 4, 6, 8];
    final library = models();
    File('${directory.path}/models.part/audio.onnx.part')
      ..createSync(recursive: true)
      ..writeAsBytesSync([2, 4]);
    expect(await library.install(), isTrue);
    expect(File('${library.directory.path}/audio.onnx').readAsBytesSync(), [
      2,
      4,
      6,
      8,
    ]);
  });

  test('主动取消后无半成品且可重新开始', () async {
    payloads['audio.onnx'] = List.filled(65536, 1);
    final half = Completer<void>();
    stall = Completer<void>();
    late SpeechModels library;
    library = models(
      publish: () {
        if ((library.state['progress'] as int? ?? 0) > 0 && !half.isCompleted) {
          half.complete();
        }
      },
    );
    final result = library.install();
    await half.future;
    library.cancel();
    expect(await result, isFalse);
    expect(directory.listSync(), isEmpty);
    stall!.complete();
    expect(await library.install(), isTrue);
  });

  test('发布清单缺少语音模型或文件越界时不能安装，也不影响打开语音设置', () async {
    payloads['models.json'] = utf8.encode('{}');
    final library = SpeechModels.windowsRecognition(
      Directory('${directory.path}/local'),
      {},
      base,
      publish: () {},
    );
    expect(library.state['needsManifest'], isTrue);
    await expectLater(
      library.install(source: directory),
      throwsFormatException,
    );
    await expectLater(
      library.install(),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('尚未包含 Windows 语音识别模型'),
        ),
      ),
    );
    expect(library.installed, isFalse);
    final bad = {
      'engine': 'sherpa-onnx',
      'files': [
        {'role': 'asr', 'file': '../bad.zip', 'size': 42, 'sha256': '0' * 64},
        {
          'role': 'vad',
          'file': 'silero-vad-v5.onnx',
          'size': 30,
          'sha256': 'a' * 64,
        },
      ],
    };
    payloads['models.json'] = utf8.encode(jsonEncode({'windowsSpeech': bad}));
    await expectLater(library.install(), throwsFormatException);
    final entries = bad['files'] as List;
    entries.first['file'] = 'sensevoice-int8-2025-09-09.zip';
    bad['engine'] = 'unknown';
    payloads['models.json'] = utf8.encode(jsonEncode({'windowsSpeech': bad}));
    await expectLater(library.install(), throwsFormatException);
    expect(directory.listSync(), isEmpty);
  });

  const archive = 'sensevoice-int8-2025-09-09.zip';
  const vad = 'silero-vad-v5.onnx';

  Future<File> prepareWindowsModels() async {
    final folder = Directory('${directory.path}/fixture')..createSync();
    File('${folder.path}/model.int8.onnx').writeAsBytesSync([5, 9, 7]);
    File('${folder.path}/tokens.txt').writeAsStringSync('test token');
    final zip = File('${directory.path}/test.zip');
    final result = Platform.isWindows
        ? await Process.run('tar.exe', [
            '-a',
            '-cf',
            zip.path,
            '-C',
            folder.path,
            'model.int8.onnx',
            'tokens.txt',
          ])
        : await Process.run('/usr/bin/ditto', [
            '-c',
            '-k',
            folder.path,
            zip.path,
          ]);
    expect(result.exitCode, 0);
    payloads[archive] = zip.readAsBytesSync();
    payloads[vad] = [8, 7, 6, 5];
    final manifest = {
      'windowsSpeech': {
        'engine': 'sherpa-onnx',
        'files': [
          for (final name in [archive, vad])
            {
              'role': name == vad ? 'vad' : 'asr',
              'file': name,
              'size': payloads[name]!.length,
              'sha256': sha256.convert(payloads[name]!).toString(),
            },
        ],
      },
    };
    payloads['models.json'] = utf8.encode(jsonEncode(manifest));
    return zip;
  }

  test('首次点击下载时按发布清单校验两个假文件，解压后断网重启仍能识别已安装状态', () async {
    final zip = await prepareWindowsModels();
    final local = Directory('${directory.path}/local');
    final library = SpeechModels.windowsRecognition(
      local,
      {},
      base,
      publish: () {},
    );
    payloads[vad] = [0, 0, 0, 0];
    await expectLater(library.install(), throwsA(isA<PlatformException>()));
    expect(library.installed, isFalse);
    final cached = File('${local.path}.part/$archive');
    expect(cached.readAsBytesSync(), zip.readAsBytesSync());
    payloads[archive] = [];
    payloads[vad] = [8, 7, 6, 5];
    expect(await library.install(), isTrue);
    expect(library.bytes, zip.lengthSync() + 4);
    payloads.clear();
    final saved = SpeechModels.windowsRecognition(
      local,
      {},
      base,
      publish: () {},
    );
    expect(saved.installed, isTrue);
    File('${local.path}/tokens.txt').deleteSync();
    expect(saved.installed, isFalse);
    File('${local.path}/models.json').writeAsStringSync('{"files":[');
    final damaged = SpeechModels.windowsRecognition(
      local,
      {},
      base,
      publish: () {},
    );
    expect(damaged.installed, isFalse);
    expect(damaged.state['needsManifest'], isTrue);
  }, skip: !Platform.isMacOS && !Platform.isWindows);

  test('下载中断后断网重启仍能导入原始文件，导入目录中的清单不能改变校验值', () async {
    await prepareWindowsModels();
    final local = Directory('${directory.path}/local');
    SpeechModels open() =>
        SpeechModels.windowsRecognition(local, {}, base, publish: () {});
    final source = Directory('${directory.path}/source')..createSync();
    for (final name in [archive, vad]) {
      File('${source.path}/$name').writeAsBytesSync(payloads[name]!);
    }
    final validVad = payloads[vad]!;
    payloads[vad] = [0, 0, 0, 0];
    await expectLater(open().install(), throwsA(isA<PlatformException>()));
    await server.close(force: true);

    final offline = open();
    expect(offline.state['needsManifest'], isFalse);
    expect(offline.installed, isFalse);
    final wrong = jsonDecode(utf8.decode(payloads['models.json']!));
    wrong['windowsSpeech']['files'][1]['sha256'] = sha256
        .convert(payloads[vad]!)
        .toString();
    File('${source.path}/models.json').writeAsStringSync(jsonEncode(wrong));
    final weights = File('${source.path}/$vad')
      ..writeAsBytesSync(payloads[vad]!);
    await expectLater(
      offline.install(source: source),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          ErrorCodes.modelChecksum,
        ),
      ),
    );
    expect(open().installed, isFalse);
    weights.writeAsBytesSync(validVad);
    expect(await open().install(source: source), isTrue);
    expect(open().installed, isTrue);
    expect(weights.readAsBytesSync(), validVad);
    offline.uninstall();
    expect(open().state['needsManifest'], isTrue);
  }, skip: !Platform.isMacOS && !Platform.isWindows);

  test('macOS 模型包解压和五项文件完整性校验', () async {
    final root = Directory('${directory.path}/fixture')..createSync();
    for (final name in ['FBank', 'Embedding', 'Segmentation', 'PldaRho']) {
      File('${root.path}/$name.mlmodelc/data')
        ..createSync(recursive: true)
        ..writeAsStringSync('test');
    }
    Future<SpeechModels> package(String name) async {
      final zip = File('${directory.path}/$name');
      final result = await Process.run('/usr/bin/ditto', [
        '-c',
        '-k',
        root.path,
        zip.path,
      ]);
      expect(result.exitCode, 0);
      payloads.clear();
      payloads[name] = zip.readAsBytesSync();
      return models();
    }

    SpeechModels bundled(SpeechModels download) => SpeechModels(
      download.directory,
      download.manifest,
      base,
      publish: () {},
      resources: root,
    );

    final incomplete = await package('partial.zip');
    expect(bundled(incomplete).state['bundled'], isFalse);
    await expectLater(
      incomplete.install(),
      throwsA(isA<FileSystemException>()),
    );
    expect(incomplete.installed, isFalse);
    File('${root.path}/plda-parameters.json').writeAsStringSync('{}');
    final complete = await package('model.zip');
    final offline = bundled(complete);
    expect(offline.directory.path, root.path);
    expect(offline.state, containsPair('bundled', true));
    expect(offline.installed, isTrue);
    expect(await offline.install(), isTrue);
    offline.uninstall();
    expect(bundled(complete).installed, isTrue);
    expect(complete.directory.existsSync(), isFalse);
    expect(await complete.install(), isTrue);
    expect(complete.installed, isTrue);
    complete.uninstall();
    await server.close(force: true);
    expect(await complete.install(source: directory), isTrue);
    expect(complete.installed, isTrue);
    expect(File('${directory.path}/model.zip').existsSync(), isTrue);
  }, skip: !Platform.isMacOS);
}
