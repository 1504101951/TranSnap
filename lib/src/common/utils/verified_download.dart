import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../constants/translation/network_limits.dart';

class VerifiedDownload {
  VerifiedDownload({required this.downloadError, required this.checksumError});

  final String downloadError;
  final String checksumError;
  HttpClient? _client;
  bool _cancelled = false;
  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  static File partialFile(File destination) => File('${destination.path}.part');

  static Future<HttpClientResponse> open(
    HttpClient client,
    Uri url, {
    int offset = 0,
  }) async {
    Future<HttpClientResponse> send() async {
      final request = await client.getUrl(url);
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      return request.close().timeout(NetworkLimits.idleTimeout);
    }

    try {
      return await send();
    } on HandshakeException catch (error) {
      if (error.osError != null) rethrow;
      return send();
    }
  }

  Future<bool> fetch({
    required Uri url,
    required File destination,
    required int bytes,
    required String checksum,
    required void Function(int bytes) onChunk,
    bool resume = false,
  }) async {
    if (_cancelled) return false;
    final part = partialFile(destination);
    final name = destination.uri.pathSegments.last;
    final client = _client = HttpClient()
      ..connectionTimeout = NetworkLimits.connectionTimeout;
    final digests = <Digest>[];
    final hasher = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback(digests.addAll),
    );
    var count = 0;
    try {
      if (resume && part.existsSync() && part.lengthSync() < bytes) {
        count = part.lengthSync();
      }
      final response = await open(client, url, offset: count);
      if (response.statusCode == HttpStatus.ok) {
        count = 0;
      } else if (count > 0 &&
          response.statusCode == HttpStatus.partialContent &&
          response.headers.value(HttpHeaders.contentRangeHeader) ==
              'bytes $count-${bytes - 1}/$bytes') {
        await for (final chunk in part.openRead()) {
          hasher.add(chunk);
        }
        onChunk(count);
      } else {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final sink = await part.open(
        mode: count > 0 ? FileMode.append : FileMode.write,
      );
      try {
        await for (final chunk in response.timeout(NetworkLimits.idleTimeout)) {
          count += chunk.length;
          if (_cancelled || count > bytes) break;
          await sink.writeFrom(chunk);
          hasher.add(chunk);
          onChunk(chunk.length);
        }
      } finally {
        await sink.close();
      }
      if (_cancelled) return false;
      hasher.close();
      if (count != bytes || digests.single.toString() != checksum) {
        part.deleteSync();
        throw PlatformException(
          code: checksumError,
          message: '「$name」校验失败，已删除下载内容，可重试。',
        );
      }
      part.renameSync(destination.path);
      return true;
    } on TimeoutException {
      if (_cancelled) return false;
      throw PlatformException(code: downloadError, message: '「$name」下载超时，可重试。');
    } on IOException catch (error) {
      if (_cancelled) return false;
      final reason = switch (error) {
        HandshakeException() => 'TLS 握手失败，请检查网络或代理设置',
        SocketException() => '无法连接到下载服务器，请检查网络',
        HttpException(:final message) => message,
        _ => error.toString(),
      };
      throw PlatformException(
        code: downloadError,
        message: '「$name」下载失败（$reason），可重试。',
      );
    } finally {
      client.close(force: true);
      _client = null;
      if ((!resume || _cancelled) && part.existsSync()) part.deleteSync();
    }
  }
}
