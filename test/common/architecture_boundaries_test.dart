import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const allowedTargets = {
    'common': <String>{},
    'platform': {'common'},
    'capture': {'common'},
    'screenshot': {'common'},
    'history': {'common'},
    'translation': {'common', 'platform', 'history'},
    'speech': {'common', 'platform', 'history', 'translation'},
    'settings': {
      'common',
      'platform',
      'capture',
      'screenshot',
      'history',
      'translation',
    },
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

  test('各模块只引用允许的模块，非 tutorial 模块不引用 tutorial，lib/src 下没有未登记的模块', () {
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
      if (ownerModule != 'tutorial' &&
          !allowedTargets.containsKey(ownerModule)) {
        violations.add('$relativeToSrc (unregistered module $ownerModule)');
      }
      final source = file.readAsStringSync();

      for (final match in directivePattern.allMatches(source)) {
        final uriText = match.group(1)!;
        final targetModule = resolveSrcModule(normalizedPath, uriText);
        if (targetModule == null) continue;

        if (ownerModule != 'tutorial' && targetModule == 'tutorial') {
          violations.add(
            '$relativeToSrc -> $uriText (forbidden tutorial import)',
          );
        }
        final allowed = allowedTargets[ownerModule];
        if (allowed != null &&
            targetModule != ownerModule &&
            targetModule != 'tutorial' &&
            !allowed.contains(targetModule)) {
          violations.add(
            '$relativeToSrc -> $uriText (forbidden $targetModule)',
          );
        }
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
