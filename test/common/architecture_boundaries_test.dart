import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const businessModules = {
    'settings',
    'translation',
    'history',
    'screenshot',
    'capture',
  };
  final directivePattern = RegExp(
    r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );

  String? resolveSrcModule(String filePath, String uriText) {
    if (uriText.startsWith('dart:')) return null;
    if (uriText.startsWith('package:')) {
      const prefix = 'package:transnap/src/';
      if (!uriText.startsWith(prefix)) return null;
      return uriText.substring(prefix.length).split('/').first;
    }
    final normalizedFile = filePath.replaceAll('\\', '/');
    final resolved = Uri.file(normalizedFile).resolve(uriText).toFilePath();
    final normalizedResolved = resolved.replaceAll('\\', '/');
    const marker = '/lib/src/';
    final markerIndex = normalizedResolved.indexOf(marker);
    if (markerIndex == -1) return null;
    return normalizedResolved
        .substring(markerIndex + marker.length)
        .split('/')
        .first;
  }

  test('五个业务模块之间禁止横向直接导入且非 tutorial 模块禁止反向依赖 tutorial', () {
    final srcRoot = Directory('lib/src');
    expect(srcRoot.existsSync(), isTrue);

    final violations = <String>[];
    final files =
        srcRoot
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (final file in files) {
      final normalizedPath = file.absolute.path.replaceAll('\\', '/');
      const marker = '/lib/src/';
      final markerIndex = normalizedPath.indexOf(marker);
      final relativeToSrc = normalizedPath.substring(
        markerIndex + marker.length,
      );
      final ownerModule = relativeToSrc.split('/').first;
      final source = file.readAsStringSync();

      for (final match in directivePattern.allMatches(source)) {
        final uriText = match.group(1)!;
        final targetModule = resolveSrcModule(normalizedPath, uriText);
        if (targetModule == null) continue;

        if (ownerModule != 'tutorial' && targetModule == 'tutorial') {
          violations.add('$relativeToSrc -> $uriText (forbidden tutorial import)');
        }
        if (businessModules.contains(ownerModule) &&
            targetModule != ownerModule &&
            targetModule != 'common' &&
            targetModule != 'platform') {
          violations.add('$relativeToSrc -> $uriText (cross-module $targetModule)');
        }
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
