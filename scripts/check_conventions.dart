import 'dart:convert';
import 'dart:io';

typedef _Token = ({String text, int line});
typedef _Definition = ({String path, int line, String value});

const _swiftConstants = 'macos/Runner/Common/Constants.swift';
const _cppConstants = 'windows/runner/protocol.h';
const _dartProtocol = 'lib/src/common/constants/protocol/';
const _dartStyle = 'lib/src/common/constants/style/';
const _generated = {'windows/runner/resource.h'};
const _approvedDependencies = {
  'flutter',
  'material_ui',
  'cupertino_ui',
  'auto_updater',
  'auto_updater_sparkle',
  'auto_updater_winsparkle',
  'characters',
  'crypto',
  'pinyin',
  'sqlite3',
  'motor',
  'flutter_animate',
  'lucide_icons_flutter',
};
const _approvedShaders = {'shaders/optical_prism.frag'};
const _approvedPackages = {'https://github.com/FluidInference/FluidAudio'};
const _sharedNumbers = {
  'windowFade',
  'glassTint',
  'accentCustomDarkLift',
  'meetingRate',
  'speechRate',
};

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

  String token(int index) =>
      index < 0 || index >= tokens.length ? '' : tokens[index].text;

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
    if (tokens[i].text == 'Colors' &&
        tokens[i + 1].text == '.' &&
        !const {'white', 'black', 'transparent'}.contains(tokens[i + 2].text)) {
      lexer.report(
        tokens[i].line,
        '颜色字面量',
        '从主题读取颜色或移到 $_dartStyle，不使用 Colors.${tokens[i + 2].text}',
      );
    }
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

final _platformMember = RegExp(r'^is[A-Z]');
final _number = RegExp(r'^[0-9]');
final _stateOwner = RegExp(
  r'(?:session|controller|coordinator)\.dart$|/(?:session|engine|preferences)/',
);
const _listeners = {
  'ServerSocket',
  'SecureServerSocket',
  'RawServerSocket',
  'RawSecureServerSocket',
  'RawDatagramSocket',
  'HttpServer',
  'NWListener',
  'AF_INET',
  'AF_INET6',
  'sockaddr_in',
  'WSAStartup',
};
const _viewControllers = {
  'TextEditingController',
  'FocusNode',
  'ScrollController',
  'AnimationController',
};

void _checkListener(_Lexer lexer, int i) {
  final (:text, :line) = lexer.tokens[i];
  if (_listeners.contains(text)) {
    lexer.report(line, '网络监听', '应用不监听网络端口，移除 $text');
  }
}

final _sqlStart = RegExp(
  r'\b(?:SELECT|UPDATE|DELETE|LIMIT)\b|^\s*OFFSET\s+[-+0-9?:@$(]',
  caseSensitive: false,
);
final _offset = RegExp(r'\bOFFSET(?=\s|\(|$)', caseSensitive: false);

bool _platformCheck(_Lexer lexer, int i) {
  final token = lexer.token;
  if (token(i) == 'Platform') {
    return token(i + 1) == '.' &&
        (token(i + 2) == 'operatingSystem' ||
            _platformMember.hasMatch(token(i + 2)));
  }
  if (token(i) != 'defaultTargetPlatform') return false;
  bool comparison(int index) =>
      (token(index) == '=' || token(index) == '!') && token(index + 1) == '=';
  var left = token(i - 1) == '.' ? i - 3 : i - 1;
  var right = i + 1;
  while (token(left) == '(' && token(right) == ')') {
    if (token(left - 1) == 'switch') return true;
    left--;
    right++;
  }
  return comparison(left - 1) || comparison(right) || token(right) == 'case';
}

void _checkDart(_Lexer lexer, List<_Definition> literals) {
  final path = lexer.path;
  if (!path.startsWith('lib/')) return;
  final widgets = path.startsWith('lib/src/common/widgets/');
  final utils = path.startsWith('lib/src/common/utils/');
  final protocol = path.startsWith(_dartProtocol);
  final constants = path.startsWith('lib/src/common/constants/');
  final stateOwner = _stateOwner.hasMatch(path);
  final history = path.startsWith('lib/src/history/');
  final platform =
      constants ||
      path.startsWith('lib/src/common/preferences/') ||
      path.startsWith('lib/src/platform/');
  final translation =
      path.startsWith('lib/src/translation/') &&
      path != 'lib/src/translation/providers/translation_http.dart';
  final tokens = lexer.tokens;
  var sql = false;
  for (var i = 0; i < tokens.length; i++) {
    final (:text, :line) = tokens[i];
    _checkListener(lexer, i);
    if (text == 'DynamicLibrary') {
      lexer.report(line, '系统接口', '系统能力写在原生宿主，不用 DynamicLibrary 加载');
    }
    if (!constants &&
        text == 'fontSize' &&
        lexer.token(i + 1) == ':' &&
        _number.hasMatch(lexer.token(i + 2))) {
      lexer.report(line, '字号字面量', '使用主题文字样式或 common/constants 中的字号');
    }
    if (stateOwner &&
        _viewControllers.contains(text) &&
        lexer.token(i + 1) == '(') {
      lexer.report(line, '界面控制器', '由界面创建并释放 $text');
    }
    if (history &&
        text == 'Timer' &&
        lexer.token(i + 1) == '.' &&
        lexer.token(i + 2) == 'periodic') {
      lexer.report(line, '历史刷新', '用历史变更通知代替定时轮询');
    }
    if (!platform && _platformCheck(lexer, i)) {
      lexer.report(
        line,
        '平台判断',
        '移到 common/constants、common/preferences 或 platform，按行为命名',
      );
    }
    if (translation &&
        text == 'HttpClient' &&
        (lexer.token(i + 1) == '(' ||
            lexer.token(i + 1) == '.' && lexer.token(i + 2) == 'new')) {
      lexer.report(
        line,
        '翻译网络客户端',
        '通过 providers/translation_http.dart 创建 HttpClient',
      );
    }
    if ((text == 'Icons' || text == 'CupertinoIcons') &&
        i + 1 < tokens.length &&
        tokens[i + 1].text == '.') {
      lexer.report(line, '图标', '使用 LucideIcons 替代 $text');
    }
    if (!widgets && _dialogs.contains(text)) {
      lexer.report(line, '弹窗入口', '$text 只允许在 lib/src/common/widgets/ 使用');
    }
    final value = _literal(text);
    sql = value != null && (sql || _sqlStart.hasMatch(value));
    if (sql && _offset.hasMatch(value)) {
      lexer.report(line, '历史分页', '用游标查询代替 SQL OFFSET');
    }
    if (!utils && _hanRange(text, value)) {
      lexer.report(line, '汉字范围', '汉字码位范围移到 lib/src/common/utils/');
    }
    if (!protocol && value != null) {
      literals.add((path: path, line: line, value: value));
    }
  }
}

void _checkNative(_Lexer lexer) {
  final path = lexer.path;
  if (!path.startsWith('macos/Runner/') &&
      !path.startsWith('macos/TranSnapMCP/') &&
      !path.startsWith('windows/runner/')) {
    return;
  }
  final wheel =
      !path.startsWith('macos/Runner/MCP/') &&
      path != 'windows/runner/mcp_foreground.cpp';
  final token = lexer.token;
  for (var i = 0; i < lexer.tokens.length; i++) {
    final (:text, :line) = lexer.tokens[i];
    _checkListener(lexer, i);
    if (wheel &&
        const {
          'scrollWheelEvent2Source',
          'scrollWheelEventSource',
          'MOUSEEVENTF_WHEEL',
          'MOUSEEVENTF_HWHEEL',
        }.contains(text)) {
      lexer.report(line, '合成滚轮', '只允许 MCP 操控使用，自动滚动用滚动条或方向键');
    }
    if (text != 'catch' || token(i + 2) == 'CancellationError') continue;
    var body = i + 1;
    while (body < lexer.tokens.length && token(body) != '{') {
      body++;
    }
    if (token(body + 1) == '}') lexer.report(line, '空异常处理', '返回或记录错误');
  }
}

final _address = RegExp(
  r'^(?:[a-z][a-z0-9+.-]*://|x-apple\.systempreferences:)',
);

void _checkSwift(_Lexer lexer) {
  if (!lexer.path.startsWith('macos/Runner/')) return;
  final tokens = lexer.tokens;
  final token = lexer.token;
  final constants = lexer.path == _swiftConstants;
  var type = '';
  for (var i = 0; i < tokens.length; i++) {
    final (:text, :line) = tokens[i];
    if (token(i - 1) == 'class' && token(i - 2) != '.') type = text;
    if (text == 'tintColor' && type != 'NativeGlassView') {
      lexer.report(line, '窗口染色', '系统在窗口失去焦点时忽略 tintColor，改用染色层');
    }
    if (constants) continue;
    final value = _literal(text);
    if (value == null) continue;
    if (_address.hasMatch(value)) {
      lexer.report(line, '网址字面量', '移到 $_swiftConstants');
    }
    final opening = token(i - 1) == ':' ? i - 3 : i - 1;
    if (token(opening) == '(' &&
        token(opening - 1) == 'Name' &&
        token(opening - 3).endsWith('Notification')) {
      lexer.report(line, '通知名称', '移到 $_swiftConstants');
    }
  }
  bool defines(String name) {
    for (var i = 1; i < tokens.length; i++) {
      if (tokens[i].text == name &&
          const {'class', 'struct', 'enum'}.contains(tokens[i - 1].text)) {
        return true;
      }
    }
    return false;
  }

  final preferences = defines('AppPreferences');
  final dock = defines('DockPresence');
  for (var i = 0; i < tokens.length; i++) {
    if (!dock &&
        tokens[i].text == 'setActivationPolicy' &&
        lexer.token(i + 1) == '(') {
      lexer.report(tokens[i].line, 'Dock 显示状态', '通过 DockPresence 设置激活策略');
    }
    if (preferences ||
        tokens[i].text != 'UserDefaults' ||
        i + 2 >= tokens.length) {
      continue;
    }
    if (tokens[i + 1].text == '.' && tokens[i + 2].text == 'standard' ||
        tokens[i + 1].text == '(' &&
            tokens[i + 2].text == 'suiteName' &&
            i + 3 < tokens.length &&
            tokens[i + 3].text == ':') {
      lexer.report(tokens[i].line, '偏好存储', '通过 AppPreferences 访问 UserDefaults');
    }
  }
}

class _NativeReferences {
  final entrypoints = <_Definition>[];
  final functions = <String>{};
  final views = <_Definition>[];
  final constants = <_Definition>[];
  final swiftUses = <String>{};
  final cppUses = <String>{};

  void collectEntrypoints(_Lexer lexer) {
    final token = lexer.token;
    for (var i = 0; i < lexer.tokens.length; i++) {
      if (token(i) != '@' ||
          token(i + 1) != 'pragma' ||
          token(i + 2) != '(' ||
          _literal(token(i + 3)) != 'vm:entry-point' ||
          token(i + 4) != ')') {
        continue;
      }
      for (var j = i + 5; j < lexer.tokens.length; j++) {
        final word = token(j);
        if (const {';', '=', '{', '@'}.contains(word)) break;
        if (word == '(') {
          functions.add(token(j - 1));
          break;
        }
      }
    }
  }

  void collect(_Lexer lexer) {
    final path = lexer.path;
    final swift = lexer.swift;
    if (swift ? !path.startsWith('macos/') : !path.startsWith('windows/')) {
      return;
    }
    final declarations = path == _swiftConstants || path == _cppConstants;
    final runner =
        path.startsWith('macos/Runner/') || path.startsWith('windows/runner/');
    final uses = swift ? swiftUses : cppUses;
    final token = lexer.token;
    var depth = 0;
    var cppConstant = false;
    for (var i = 0; i < lexer.tokens.length; i++) {
      final (:text, :line) = lexer.tokens[i];
      if (text == '{') depth++;
      if (text == '}') depth--;
      if (!swift) {
        if (text == 'constexpr' || text == 'const') cppConstant = true;
        if (const {';', '(', '{', '=', '}'}.contains(text)) cppConstant = false;
        if (runner &&
            (text == 'new' || text == 'delete') &&
            !(text == 'delete' && token(i - 1) == '=') &&
            !(token(i - 2) == 'include' && token(i - 1) == '<') &&
            token(i - 1) != 'operator') {
          lexer.report(line, '手动内存管理', '使用自动对象或智能指针');
        }
      }
      if (text.isEmpty || !_identifier.hasMatch(text)) continue;
      final named = text.endsWith('Entrypoint') || text == 'entrypoint';
      final view = swift && text.endsWith('ViewType');
      final typed = swift && token(i + 1) == ':';
      final array = !swift && token(i + 1) == '[' && token(i + 2) == ']';
      final equals = i + (typed || array ? 3 : 1);
      final definition = swift
          ? token(i - 1) == 'let'
          : cppConstant && token(equals) == '=';
      if (!definition) {
        uses.add(text);
        continue;
      }
      if (declarations && (!swift || depth == 0 || token(i - 2) == 'static')) {
        constants.add((path: path, line: line, value: text));
      }
      if (!runner || !(named || view) || token(equals) != '=') continue;
      final value = _literal(token(equals + 1));
      if (value != null) {
        (view ? views : entrypoints).add((
          path: path,
          line: line,
          value: value,
        ));
      }
    }
  }

  static final _identifier = RegExp(r'^[a-zA-Z_]');

  Iterable<String> compare(Set<String> viewTypes) sync* {
    for (final (:path, :line, :value) in entrypoints) {
      if (!functions.contains(value)) {
        yield '$path:$line: 窗口入口: 在 lib/main.dart 为 $value 函数标注 vm:entry-point';
      }
    }
    for (final (:path, :line, :value) in views) {
      if (!viewTypes.contains(value)) {
        yield '$path:$line: 平台视图名: 在 PlatformViewTypes 登记 $value';
      }
    }
    for (final (:path, :line, :value) in constants) {
      final uses = path == _swiftConstants ? swiftUses : cppUses;
      if (!uses.contains(value)) {
        yield '$path:$line: 无用协议常量: 删除 $value 或在本端引用它';
      }
    }
  }
}

class _Protocol {
  final viewTypes = <String>{};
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
        if (scopes.lastOrNull == 'PlatformViewTypes') viewTypes.add(value);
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

class _SharedNumbers {
  final values = <String, _Definition>{};
  final issues = <String>[];

  void collect(_Lexer lexer) {
    for (var i = 2; i + 1 < lexer.tokens.length; i++) {
      if (lexer.token(i) != '=') continue;
      final typed = lexer.token(i - 2) == ':';
      final raw = lexer.token(i - (typed ? 3 : 1));
      final name = lexer.cpp && RegExp(r'^k[A-Z]').hasMatch(raw)
          ? raw[1].toLowerCase() + raw.substring(2)
          : raw;
      if (!_sharedNumbers.contains(name)) continue;
      var value = '';
      for (
        var j = i + 1;
        _number.hasMatch(lexer.token(j)) || lexer.token(j) == '.';
        j++
      ) {
        value += lexer.token(j).replaceAll(RegExp("[_'f]"), '');
      }
      final number = double.tryParse(value);
      if (number == null) continue;
      final definition = (
        path: lexer.path,
        line: lexer.tokens[i].line,
        value: '$number',
      );
      final known = values[name] ??= definition;
      if (known.value != definition.value) {
        issues.add(
          '${definition.path}:${definition.line}: 三端取值: '
          '$name 与 ${known.path}:${known.line} 的 ${known.value} 保持一致',
        );
      }
    }
  }
}

Iterable<String> _checkPubspec(String path, String source) sync* {
  var section = '';
  final lines = const LineSplitter().convert(source);
  for (var i = 0; i < lines.length; i++) {
    final heading = RegExp(r'^ {0,2}(\w+):').firstMatch(lines[i]);
    final top = lines[i].startsWith(RegExp(r'\w'));
    if (top) section = heading?[1] ?? '';
    if (section == 'dependencies' &&
        !top &&
        heading != null &&
        !_approvedDependencies.contains(heading[1])) {
      yield '$path:${i + 1}: 新增依赖: ${heading[1]} 须经用户批准后登记';
    }
    final shader = RegExp(r'^\s+-\s+(\S+\.frag)\s*$').firstMatch(lines[i]);
    if (shader != null && !_approvedShaders.contains(shader[1])) {
      yield '$path:${i + 1}: 新增依赖: 着色器 ${shader[1]} 须经用户批准后登记';
    }
  }
}

Iterable<String> _checkPackages(String path, String source) sync* {
  final lines = const LineSplitter().convert(source);
  for (var i = 0; i < lines.length; i++) {
    final package = RegExp(r'repositoryURL = "([^"]+)"')
        .firstMatch(lines[i])?[1];
    if (package != null &&
        !_approvedPackages.contains(
          package.replaceFirst(RegExp(r'\.git$'), ''),
        )) {
      yield '$path:${i + 1}: 新增依赖: $package 须经用户批准后登记';
    }
  }
}

Iterable<String> _checkTestFolders(Iterable<String> paths) sync* {
  final folders = {
    for (final path in paths)
      if (path.startsWith('lib/src/'))
        for (
          var end = path.lastIndexOf('/');
          end > 'lib/src'.length;
          end = path.lastIndexOf('/', end - 1)
        )
          path.substring('lib/src/'.length, end),
  };
  for (final path in paths) {
    final end = path.lastIndexOf('/');
    if (!path.startsWith('test/') || end < 'test/'.length) continue;
    final folder = path.substring('test/'.length, end);
    if (const {'support', 'scripts'}.contains(folder.split('/').first)) {
      continue;
    }
    if (!folders.contains(folder)) {
      yield '$path:1: 测试目录: lib/src/$folder 不存在，测试目录与模块对应';
    }
  }
}

Iterable<String> checkSources(Iterable<(String, String)> files) sync* {
  final sources = files.toList();
  final protocol = _Protocol();
  final references = _NativeReferences();
  final numbers = _SharedNumbers();
  yield* _checkTestFolders(sources.map((file) => file.$1));
  for (final (path, source) in sources) {
    if (path == 'pubspec.yaml') {
      yield* _checkPubspec(path, source);
      continue;
    }
    if (path.endsWith('.pbxproj')) {
      yield* _checkPackages(path, source);
      continue;
    }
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
      if (path == 'lib/main.dart') references.collectEntrypoints(lexer);
    } else {
      _checkNative(lexer);
      if (lexer.swift) _checkSwift(lexer);
      references.collect(lexer);
    }
    if (path == _swiftConstants ||
        path == _cppConstants ||
        path.startsWith(_dartProtocol)) {
      protocol.collect(lexer);
    }
    if (path == _swiftConstants ||
        path == _cppConstants ||
        path.startsWith('lib/src/common/constants/')) {
      numbers.collect(lexer);
    }
    yield* lexer.issues;
  }
  yield* protocol.compare();
  yield* references.compare(protocol.viewTypes);
  yield* numbers.issues;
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
    File('pubspec.yaml'),
    File('macos/Runner.xcodeproj/project.pbxproj'),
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
