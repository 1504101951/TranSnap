import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../scripts/generate_appcasts.dart';

void main() {
  final signature = base64Encode(List.generate(64, (index) => index));

  test('两个清单都以构建号比较、三段版本展示，下载地址固定到发布标签，只有 Windows 静默安装', () {
    for (final windows in [false, true]) {
      final xml = appcast(
        version: '1.0.9+29',
        windows: windows,
        length: 1025,
        signature: signature,
      );
      final file = windows ? 'TranSnap-Setup.exe' : 'TranSnap.zip';
      expect(xml, contains('<sparkle:version>29</sparkle:version>'));
      expect(
        xml,
        contains(
          '<sparkle:shortVersionString>1.0.9</sparkle:shortVersionString>',
        ),
      );
      expect(
        xml,
        contains(
          'url="https://github.com/1504101951/TranSnap/releases/download/v1.0.9/$file"',
        ),
      );
      expect(xml, contains('length="1025"'));
      expect(xml, contains('sparkle:edSignature="$signature"'));
      if (windows) {
        expect(
          xml,
          contains(
            'sparkle:installerArguments="/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-"',
          ),
        );
      } else {
        expect(xml, isNot(contains('installerArguments')));
      }
    }
  });

  test('拒绝缺失或非正构建号、XML 注入、空包以及误传的 32 字节密钥', () {
    for (final version in ['1.0.9', '1.0.9+0', '1.0.9+29<item>']) {
      expect(
        () => appcast(
          version: version,
          windows: false,
          length: 1,
          signature: signature,
        ),
        throwsFormatException,
      );
    }
    expect(
      () => appcast(
        version: '1.0.9+29',
        windows: false,
        length: 0,
        signature: signature,
      ),
      throwsFormatException,
    );
    expect(
      () => appcast(
        version: '1.0.9+29',
        windows: true,
        length: 1,
        signature: base64Encode(List.filled(32, 0)),
      ),
      throwsFormatException,
    );
  });
}
