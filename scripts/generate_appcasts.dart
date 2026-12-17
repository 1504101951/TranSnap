import 'dart:convert';
import 'dart:io';

import 'package:transnap/src/common/constants/project_links.dart';

String appcast({
  required String version,
  required bool windows,
  required int length,
  required String signature,
}) {
  final release = RegExp(r'^(\d+\.\d+\.\d+)\+([1-9]\d*)$').firstMatch(version);
  if (release == null) throw const FormatException('发布版本须为 主.次.修订+正整数构建号');
  if (length <= 0 ||
      !RegExp(r'^[A-Za-z0-9+/]{86}==$').hasMatch(signature) ||
      base64Encode(base64Decode(signature)) != signature) {
    throw const FormatException('更新包为空或 Ed25519 签名格式错误');
  }
  final name = release[1];
  final file = _archiveName(windows);
  final url = '${ProjectLinks.repository}/releases/download/v$name/$file';
  const silent =
      ' sparkle:installerArguments="/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-"';
  return '''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>TranSnap</title>
    <item>
      <title>TranSnap $name</title>
      <sparkle:version>${release[2]}</sparkle:version>
      <sparkle:shortVersionString>$name</sparkle:shortVersionString>
      <enclosure url="$url" length="$length" type="application/octet-stream" sparkle:edSignature="$signature"${windows ? silent : ''}/>
    </item>
  </channel>
</rss>
''';
}

String _archiveName(bool windows) =>
    windows ? 'TranSnap-Setup.exe' : 'TranSnap.zip';

void main(List<String> arguments) {
  final [platform, version, signature] = arguments;
  final windows = switch (platform) {
    'macos' => false,
    'windows' => true,
    _ => throw ArgumentError.value(platform, 'platform'),
  };
  final feed = windows
      ? ProjectLinks.windowsAppcast
      : ProjectLinks.macOSAppcast;
  final archive = File('dist/${_archiveName(windows)}');
  File('dist/$feed').writeAsStringSync(
    appcast(
      version: version,
      windows: windows,
      length: archive.lengthSync(),
      signature: signature,
    ),
  );
}
