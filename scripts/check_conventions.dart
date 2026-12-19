import 'dart:convert';
import 'dart:io';

typedef _Token = ({String text, int line});
typedef _Definition = ({String path, int line, String value});

const _swiftConstants = 'macos/Runner/Common/Constants.swift';
const _cppConstants = 'windows/runner/protocol.h';
const _dartProtocol = 'lib/src/common/constants/protocol/';
const _dartStyle = 'lib/src/common/constants/style/';
const _generated = {'windows/runner/resource.h'};

class _Lexer {
  _Lexer(this.path, this.source);

  final String path;
  final String source;
  final tokens = <_Token>[];
  final issues = <String>[];
  late final dart = path.endsWith('.dart');
  late final swift = path.endsWith('.swift');
  bool get cpp => !dart && !swift;
  int offset = 0;
  int line = 1;

  static final _word = RegExp(r'[a-zA-Z_0-9]+');
  static final _cppWord = RegExp(
    r"[0-9](?:[a-zA-Z_0-9]|'[0-9A-Fa-f])*|[a-zA-Z_][a-zA-Z_0-9]*",
  );
  static final _space = RegExp(r'\s+');
  static final _swiftOpening = RegExp(r'(#+)("""|")');
  static final _cppOpening = RegExp(r'(?:u8|[LuU])?R"([^\s()\\]{0,16})\(');
  static final _ignore = RegExp(r'^//\s*ignore(?:_for_file)?\s*:');
  static final _swiftSuppression = RegExp(
    r'@preconcurrency\b|nonisolated\s*\(\s*unsafe\s*\)',
  );
  static final _cppSuppression = RegExp(
    r'#[ \t]*pragma[ \t]+(?:warning\b|clang[ \t]+diagnostic[ \t]+ignored\b)',
  );

  void report(int at, String rule, String message) {
    issues.add('$path:$at: $rule: $message');
  }

  void advance(int end) {
    for (; offset < end; offset++) {
      if (source.codeUnitAt(offset) == 10) line++;
    }
  }

  void code({String? closing}) {
    var depth = 1;
    while (offset < source.length) {
      final start = offset;
      final at = line;
      final char = source[offset];
      final whitespace = _space.matchAsPrefix(source, offset);
      if (whitespace != null) {
        advance(whitespace.end);
        continue;
      }
      if (source.startsWith('//', offset) || source.startsWith('/*', offset)) {
        comment();
        continue;
      }
      if (closing != null) {
        if (char == closing && --depth == 0) {
          offset++;
          return;
        }
        if (char == (closing == '}' ? '{' : '(')) depth++;
      }
      final suppression = swift && (char == '@' || char == 'n')
          ? _swiftSuppression.matchAsPrefix(source, offset)
          : cpp && char == '#'
          ? _cppSuppression.matchAsPrefix(source, offset)
          : null;
      if (suppression != null) {
        report(at, '禁止压制警告', suppression[0]!.replaceAll(_space, ' '));
      }
      if (!string()) {
        final word = (cpp ? _cppWord : _word).matchAsPrefix(source, offset);
        advance(word?.end ?? offset + 1);
      }
      tokens.add((text: source.substring(start, offset), line: at));
    }
  }

  void comment() {
    final start = offset;
    final at = line;
    if (source.startsWith('//', offset)) {
      final end = source.indexOf('\n', offset);
      advance(end < 0 ? source.length : end);
      if (dart && _ignore.hasMatch(source.substring(start, offset))) {
        report(at, '禁止压制警告', 'Dart 分析器忽略指令');
        return;
      }
    } else {
      offset += 2;
      var depth = 1;
      while (offset < source.length && depth > 0) {
        if (source.startsWith('*/', offset)) {
          depth--;
          offset += 2;
        } else if (!cpp && source.startsWith('/*', offset)) {
          depth++;
          offset += 2;
        } else {
          advance(offset + 1);
        }
      }
    }
    report(at, '禁止注释', '移除代码注释');
  }

  bool string() {
    final first = source[offset];
    if (cpp && 'RuUL'.contains(first)) {
      final raw = _cppOpening.matchAsPrefix(source, offset);
      if (raw != null) {
        final closing = ')${raw[1]}"';
        final end = source.indexOf(closing, raw.end);
        advance(end < 0 ? source.length : end + closing.length);
        return true;
      }
    }
    var hashes = '';
    if (swift && first == '#') {
      final raw = _swiftOpening.matchAsPrefix(source, offset);
      if (raw == null) return false;
      hashes = raw[1]!;
      offset += hashes.length;
    }
    final dartRaw =
        dart &&
        first == 'r' &&
        (source.startsWith("r'", offset) || source.startsWith('r"', offset));
    if (dartRaw) offset++;
    final quote = source[offset];
    if (quote != '"' && (quote != "'" || swift)) return false;
    final delimiter = !cpp && source.startsWith(quote * 3, offset)
        ? quote * 3
        : quote;
    final end = '$delimiter$hashes';
    final escape = '\\$hashes';
    offset += delimiter.length;
    while (offset < source.length) {
      if (source.startsWith(end, offset)) {
        offset += end.length;
        break;
      }
      if (!dartRaw && dart && source.startsWith(r'${', offset)) {
        offset += 2;
        code(closing: '}');
      } else if (!dartRaw && source.startsWith(escape, offset)) {
        offset += escape.length;
        if (swift && source.startsWith('(', offset)) {
          offset++;
          code(closing: ')');
        } else if (offset < source.length) {
          advance(offset + 1);
        }
      } else {
        advance(offset + 1);
      }
    }
    return true;
  }
}

const _dependencies = {
  'common': <String>{},
  'platform': {'common'},
  'capture': {'common'},
  'screenshot': {'common'},
  'history': {'common'},
  'translation': {'common', 'platform', 'history'},
  'speech': {'common', 'platform', 'history', 'translation'},
};

void _checkColors(_Lexer lexer) {
  if (!lexer.path.startsWith('lib/') || lexer.path.startsWith(_dartStyle)) {
    return;
  }
  final tokens = lexer.tokens;
  bool number(String text) => RegExp(r'^[0-9]').hasMatch(text);
  for (var i = 0; i + 3 < tokens.length; i++) {
    if (tokens[i].text != 'Color') continue;
    final named =
        tokens[i + 1].text == '.' &&
        const {'fromARGB', 'fromRGBO'}.contains(tokens[i + 2].text);
    var j = named ? i + 3 : i + 1;
    if (tokens[j].text != '(') continue;
    final arguments = <String>[];
    for (j++; j < tokens.length && tokens[j].text != ')'; j++) {
      final text = tokens[j].text;
      if (text != ',' && text != '.') arguments.add(text);
    }
    if (arguments.isNotEmpty && arguments.every(number)) {
      lexer.report(tokens[i].line, '颜色字面量', '颜色值移到 $_dartStyle');
    }
  }
}

String? _literal(String text) {
  final start = text.startsWith('r') ? 1 : 0;
  if (text.length <= start + 1) return null;
  final quote = text[start];
  if (quote != "'" && quote != '"') return null;
  final width = text.startsWith(quote * 3, start) ? 3 : 1;
  return text.substring(start + width, text.length - width);
}

void _checkImports(_Lexer lexer) {
  if (!lexer.path.startsWith('lib/')) return;
  final source = Uri.parse(lexer.path);
  final module = lexer.path.startsWith('lib/src/')
      ? source.pathSegments[2]
      : null;
  final tokens = lexer.tokens;
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i].text != 'import') continue;
    for (i++; i < tokens.length && tokens[i].text != ';'; i++) {
      final previous = tokens[i - 1].text;
      if (previous != 'import' && previous != ')') continue;
      final uri = _literal(tokens[i].text);
      if (uri == null) continue;
      final target = uri.startsWith('package:transnap/')
          ? Uri.parse('lib/').resolve(uri.substring('package:transnap/'.length))
          : source.resolve(uri);
      if (target.hasScheme || !target.path.startsWith('lib/src/')) continue;
      final other = target.pathSegments[2];
      if (other == module) continue;
      if (other == 'tutorial' && lexer.path != 'lib/main.dart') {
        lexer.report(
          tokens[i].line,
          '教程隔离',
          '只有 lib/main.dart 可以从教程目录外导入 $uri',
        );
        continue;
      }
      final allowed = _dependencies[module];
      if (allowed != null && !allowed.contains(other)) {
        lexer.report(tokens[i].line, '依赖方向', '$module 不得导入 $other ($uri)');
      }
    }
  }
}

List<String> _scriptComments(String path, String source) {
  final issues = <String>[];
  final powershell = path.endsWith('.ps1');
  final prefix = path.endsWith('.iss') ? ';' : '#';
  var inBlock = false;
  String? quote;
  String? hereEnd;
  final lines = const LineSplitter().convert(source);
  for (var i = 0; i < lines.length; i++) {
    final text = lines[i].trimLeft();
    if (i == 0 && lines[i].startsWith('#!')) continue;
    if (hereEnd != null) {
      if (lines[i].startsWith(hereEnd)) hereEnd = null;
      continue;
    }
    if (!inBlock && quote == null && text.startsWith(prefix)) {
      if (powershell &&
          RegExp(r'^#requires(?:\s|$)', caseSensitive: false).hasMatch(text)) {
        continue;
      }
      issues.add('$path:${i + 1}: 禁止注释: 移除整行注释');
      continue;
    }
    if (!powershell) continue;
    for (var pos = 0; pos < text.length; pos++) {
      if (inBlock) {
        final end = text.indexOf('#>', pos);
        if (end < 0) break;
        inBlock = false;
        pos = end + 1;
        continue;
      }
      final char = text[pos];
      if (char == '`' && quote != "'") {
        pos++;
      } else if (quote != null) {
        if (char == quote) quote = null;
      } else if (char == '#') {
        break;
      } else if (text.startsWith('<#', pos)) {
        inBlock = true;
        issues.add('$path:${i + 1}: 禁止注释: 移除 PowerShell 块注释');
        pos++;
      } else if (char == '@' &&
          (text.substring(pos).trimRight() == '@"' ||
              text.substring(pos).trimRight() == "@'")) {
        hereEnd = '${text[pos + 1]}@';
        break;
      } else if (char == '"' || char == "'") {
        quote = char;
      }
    }
  }
  return issues;
}

const _dialogs = {
  'showDialog',
  'showCupertinoDialog',
  'showGeneralDialog',
  'AlertDialog',
  'CupertinoAlertDialog',
  'SimpleDialog',
};

final _hanBoundary = RegExp(r'^[一鿿㐀䶿]$|[一㐀]\s*-|-\s*[鿿䶿]');
final _hanEscape = RegExp(
  r'\\u(?:\{([0-9a-f]{1,6})\}|([0-9a-f]{4}))',
  caseSensitive: false,
);

bool _hanCode(int code) =>
    const {0x3400, 0x4dbf, 0x4e00, 0x9fff, 0xf900, 0xfaff}.contains(code) ||
    code >= 0x20000 && code <= 0x2ee5f ||
    code >= 0x2f800 && code <= 0x2fa1f ||
    code >= 0x30000 && code <= 0x3347f;

bool _hanRange(String token, String? value) {
  if (value == null) {
    if (!token.startsWith('0x') && !token.startsWith('0X')) return false;
    final code = int.tryParse(
      token.substring(2).replaceAll('_', ''),
      radix: 16,
    );
    return code != null && _hanCode(code);
  }
  if (_hanBoundary.hasMatch(value)) return true;
  return _hanEscape
      .allMatches(value)
      .any((match) => _hanCode(int.parse(match[1] ?? match[2]!, radix: 16)));
}

void _checkDart(_Lexer lexer, List<_Definition> literals) {
  final path = lexer.path;
  if (!path.startsWith('lib/')) return;
  final widgets = path.startsWith('lib/src/common/widgets/');
  final utils = path.startsWith('lib/src/common/utils/');
  final protocol = path.startsWith(_dartProtocol);
  final tokens = lexer.tokens;
  for (var i = 0; i < tokens.length; i++) {
    final (:text, :line) = tokens[i];
    if ((text == 'Icons' || text == 'CupertinoIcons') &&
        i + 1 < tokens.length &&
        tokens[i + 1].text == '.') {
      lexer.report(line, '图标', '使用 LucideIcons 替代 $text');
    }
    if (!widgets && _dialogs.contains(text)) {
      lexer.report(line, '弹窗入口', '$text 只允许在 lib/src/common/widgets/ 使用');
    }
    final value = _literal(text);
    if (!utils && _hanRange(text, value)) {
      lexer.report(line, '汉字范围', '汉字码位范围移到 lib/src/common/utils/');
    }
    if (!protocol && value != null) {
      literals.add((path: path, line: line, value: value));
    }
  }
}

void _checkPreferences(_Lexer lexer) {
  if (!lexer.path.startsWith('macos/Runner/')) return;
  final tokens = lexer.tokens;
  for (var i = 1; i < tokens.length; i++) {
    if (tokens[i].text == 'AppPreferences' &&
        const {'class', 'struct', 'enum'}.contains(tokens[i - 1].text)) {
      return;
    }
  }
  for (var i = 0; i + 2 < tokens.length; i++) {
    if (tokens[i].text != 'UserDefaults') continue;
    if (tokens[i + 1].text == '.' && tokens[i + 2].text == 'standard' ||
        tokens[i + 1].text == '(' &&
            tokens[i + 2].text == 'suiteName' &&
            i + 3 < tokens.length &&
            tokens[i + 3].text == ':') {
      lexer.report(tokens[i].line, '偏好存储', '通过 AppPreferences 访问 UserDefaults');
    }
  }
}

class _Protocol {
  final literals = <_Definition>[];
  final reserved = <String>{};
  final dart = <_Definition>[];
  final requiredNative = <_Definition>[];
  final native = <_Definition>[];

  void collect(_Lexer lexer) {
    final path = lexer.path;
    final tokens = lexer.tokens;
    final scopes = <String>[];
    var scope = '';
    var reservedConstant = false;
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final word = token.text;
      if ((word == 'class' || word == 'namespace') && i + 1 < tokens.length) {
        scope = tokens[i + 1].text;
      } else if (word == '{') {
        scopes.add(scope);
        scope = '';
      } else if (word == '}' && scopes.isNotEmpty) {
        scopes.removeLast();
      }
      if (word == 'const' && scopes.length == 1) {
        reservedConstant =
            path.startsWith(_dartProtocol) &&
            const {
              'PreferenceKeys',
              'MethodNames',
              'DartEngineMethodNames',
              'ChannelNames',
              'ErrorCodes',
            }.contains(scopes.single);
      }
      if (word == ';') reservedConstant = false;
      if (reservedConstant) {
        if (_literal(word) case final value?) reserved.add(value);
      }
      if (word != '=' || i < 2 || i + 1 >= tokens.length) continue;
      final value = _literal(tokens[i + 1].text);
      if (value == null) continue;
      final definition = (path: path, line: token.line, value: value);
      if (path.startsWith(_dartProtocol)) {
        final nameIndex = tokens[i - 2].text == 'String' ? i - 3 : i - 2;
        if (nameIndex < 0 || tokens[nameIndex].text != 'const') continue;
        dart.add(definition);
        if (scopes.lastOrNull == 'MethodNames' ||
            scopes.lastOrNull == 'ChannelNames') {
          requiredNative.add(definition);
        }
      } else if (path == _cppConstants) {
        if (scopes.length == 1 && scopes.single == 'protocol') {
          native.add(definition);
        }
      } else {
        final typed = tokens[i - 2].text == ':';
        final name = tokens[i - (typed ? 3 : 1)].text;
        if (name.endsWith('Channel') ||
            name.endsWith('Method') ||
            name.endsWith('Event') ||
            value.startsWith('transnap/') && !name.endsWith('ViewType')) {
          native.add(definition);
        }
      }
    }
  }

  Iterable<String> compare() sync* {
    for (final entry in literals) {
      if (reserved.contains(entry.value)) {
        yield '${entry.path}:${entry.line}: 协议字面量: 引用协议常量 ${entry.value}';
      }
    }
    final dartValues = dart.map((entry) => entry.value).toSet();
    final nativeValues = native.map((entry) => entry.value).toSet();
    for (final entry in native) {
      if (!dartValues.contains(entry.value)) {
        yield '${entry.path}:${entry.line}: 协议常量: Dart 缺少 ${entry.value}';
      }
    }
    for (final entry in requiredNative) {
      if (!nativeValues.contains(entry.value)) {
        yield '${entry.path}:${entry.line}: 协议常量: Swift 和 C++ 均缺少 ${entry.value}';
      }
    }
  }
}

Iterable<String> checkSources(Iterable<(String, String)> sources) sync* {
  final protocol = _Protocol();
  for (final (path, source) in sources) {
    if (!const {'.dart', '.swift', '.h', '.cpp'}.any(path.endsWith)) {
      yield* _scriptComments(path, source);
      continue;
    }
    final lexer = _Lexer(
      path,
      source.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
    )..code();
    if (lexer.dart) {
      _checkImports(lexer);
      _checkColors(lexer);
      _checkDart(lexer, protocol.literals);
    } else if (lexer.swift) {
      _checkPreferences(lexer);
    }
    if (path == _swiftConstants ||
        path == _cppConstants ||
        path.startsWith(_dartProtocol)) {
      protocol.collect(lexer);
    }
    yield* lexer.issues;
  }
  yield* protocol.compare();
}

const _roots = {
  'lib': {'.dart'},
  'test': {'.dart'},
  'scripts': {'.dart', '.sh', '.ps1', '.py', '.iss'},
  'tool': {'.dart', '.sh', '.ps1', '.py', '.iss'},
  'macos/Runner': {'.swift'},
  'macos/RunnerTests': {'.swift'},
  'macos/TranSnapMCP': {'.swift'},
  'windows/runner': {'.h', '.cpp'},
  'windows/test': {'.h', '.cpp'},
};

Iterable<File> _files(Directory directory, Set<String> extensions) sync* {
  for (final entry in directory.listSync(followLinks: false)) {
    final path = entry.path.replaceAll('\\', '/');
    if (entry is Directory) {
      if (const {'ephemeral', 'Pods', 'build'}.contains(path.split('/').last)) {
        continue;
      }
      yield* _files(
        entry,
        path == 'tool/demo' ? {...extensions, '.swift'} : extensions,
      );
    } else if (entry is File &&
        extensions.any(path.endsWith) &&
        !_generated.contains(path)) {
      yield entry;
    }
  }
}

void main() {
  final files = [
    for (final root in _roots.entries)
      ..._files(Directory(root.key), root.value),
  ]..sort((a, b) => a.path.compareTo(b.path));
  final issues = checkSources(
    files.map(
      (file) => (file.path.replaceAll('\\', '/'), file.readAsStringSync()),
    ),
  );
  for (final issue in issues) {
    stderr.writeln(issue);
    exitCode = 1;
  }
}
