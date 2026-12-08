part of 'mcp_platforms.dart';

typedef _PatchField = ({int line, int column, String key, String value});
typedef _PatchItem = ({int start, int end, int indent});
typedef _DeepSeekEntry = ({
  _PatchItem operation,
  _PatchField insert,
  _PatchItem item,
  int column,
  int siblingCount,
  int operationFieldCount,
  _PatchField? nextOperationField,
  String? command,
});

class _DeepSeekHarnessConfig {
  _DeepSeekHarnessConfig(String source)
    : _lines = _linePattern
          .allMatches(source)
          .map((match) => _PatchLine(match[0]!))
          .toList() {
    _markBlockScalars();
    final last = _lines.lastIndexWhere((line) => !line.isTrivia);
    _appendIndex = last >= 0 && _documentEnd.hasMatch(_lines[last].text)
        ? last
        : _lines.length;
    var first = _nextContent(0, _appendIndex);
    if (first != null && _documentStart.hasMatch(_lines[first].text)) {
      first = _nextContent(first + 1, _appendIndex);
    }
    if (first == null) return;
    final firstLine = _lines[first];
    _rootIndent = firstLine.indent;
    if (_emptyArray.hasMatch(firstLine.content) &&
        _nextContent(first + 1, _appendIndex) == null) {
      _emptyArrayLine = first;
      return;
    }
    for (var i = first; i < _appendIndex; i++) {
      final line = _lines[i];
      if (!line.isTrivia &&
          line.indent <= _rootIndent &&
          (line.indent < _rootIndent || line.itemColumn == null)) {
        throw const FormatException('cordis.patch.yml 顶层必须是补丁数组');
      }
    }
    _operations = _items(first, _appendIndex);
    for (final operation in _operations) {
      final match = _findEntry(operation);
      if (match == null) continue;
      if (entry != null) _throwDuplicateEntry();
      entry = match;
    }
  }

  static final _linePattern = RegExp(r'[^\r\n]*(?:\r\n|\n|\r)|[^\r\n]+');
  static final _emptyArray = RegExp(r'^\[[ \t]*\]([ \t]+#.*)?[ \t]*$');
  static final _documentStart = RegExp(r'^---(?:[ \t]+#.*)?[ \t]*$');
  static final _documentEnd = RegExp(r'^\.\.\.(?:[ \t]+#.*)?[ \t]*$');
  static final _blockScalar = RegExp(
    r'^(?:[!&][^ \t]+[ \t]+)*[|>](?:[+-]([1-9])?|([1-9])[+-]?)?$',
  );
  static final _plainComment = RegExp(r'(^|[ \t]+)#.*$');
  static final _singleQuoted = RegExp(r"^'((?:[^']|'')*)'(?:[ \t]+#.*)?$");
  static final _doubleQuoted = RegExp(r'^("(?:[^"\\]|\\.)*")(?:[ \t]+#.*)?$');
  static final _yamlOnlyEscape = RegExp(
    r'\\(\\|[ \t0aveN_LP]|x[0-9a-fA-F]{2}|U[0-9a-fA-F]{8})',
  );
  static const _yamlEscapeCharacters = {
    ' ': 0x20,
    '\t': 0x09,
    '0': 0x00,
    'a': 0x07,
    'v': 0x0b,
    'e': 0x1b,
    'N': 0x85,
    '_': 0xa0,
    'L': 0x2028,
    'P': 0x2029,
  };
  static final _invalidPath = RegExp(
    r'[\x00-\x08\x0a-\x1f\x7f-\x9f\u2028\u2029]',
  );

  final List<_PatchLine> _lines;
  List<_PatchItem> _operations = const [];
  late final int _appendIndex;
  int _rootIndent = 0;
  int? _emptyArrayLine;
  _DeepSeekEntry? entry;

  String get _lineEnding {
    for (final line in _lines) {
      if (line.ending.isNotEmpty) return line.ending;
    }
    return '\n';
  }

  String install(String helperPath) {
    if (_invalidPath.hasMatch(helperPath)) {
      throw const McpPlatformException('助手路径包含 YAML 单引号字符串不支持的字符');
    }
    final command = "'${helperPath.replaceAll("'", "''")}'";
    final match = entry;
    if (match != null) {
      final item = match.item;
      return _splice(item.start, item.end, [
        ..._entryLines(item.indent, match.column, command),
        ..._preservedComments(item.start, item.end),
      ]);
    }
    final entryIndent = _rootIndent + 2;
    final newOperation = [
      "${' ' * _rootIndent}- insert:$_lineEnding",
      ..._entryLines(entryIndent, entryIndent + 2, command),
    ];
    final emptyArrayLine = _emptyArrayLine;
    if (emptyArrayLine == null) {
      return _splice(_appendIndex, _appendIndex, newOperation);
    }
    return _splice(emptyArrayLine, emptyArrayLine + 1, [
      ..._preservedComments(emptyArrayLine, emptyArrayLine + 1),
      ...newOperation,
    ]);
  }

  String remove() {
    final match = entry!;
    final item = match.item;
    if (match.siblingCount > 1) {
      return _splice(
        item.start,
        item.end,
        _preservedComments(item.start, item.end),
      );
    }
    final operation = match.operation;
    final insert = match.insert;
    final next = match.nextOperationField;
    if (match.operationFieldCount > 1) {
      final end = next?.line ?? operation.end;
      if (insert.line != operation.start) {
        return _splice(insert.line, end, _preservedComments(insert.line, end));
      }
      final sibling = _lines[next!.line];
      final leading = sibling.text.substring(0, operation.indent);
      final dashPadding = ' ' * (next.column - operation.indent - 1);
      return _splice(insert.line, next.line + 1, [
        ..._preservedComments(insert.line, next.line),
        '$leading-$dashPadding${sibling.text.substring(next.column)}${sibling.ending}',
      ]);
    }
    final comments = _preservedComments(operation.start, operation.end);
    if (_operations.length > 1) {
      return _splice(operation.start, operation.end, comments);
    }
    return _splice(operation.start, _appendIndex, [
      ...comments,
      for (var i = operation.end; i < _appendIndex; i++) _lines[i].raw,
      if (_appendIndex > operation.end &&
          _lines[_appendIndex - 1].ending.isEmpty)
        _lineEnding,
      "${' ' * _rootIndent}[]$_lineEnding",
    ]);
  }

  _DeepSeekEntry? _findEntry(_PatchItem operation) {
    _DeepSeekEntry? result;
    final fields = _itemFields(operation);
    for (var i = 0; i < fields.length; i++) {
      final field = fields[i];
      if (field.key != 'insert' || !_isBlockValue(field.value)) continue;
      final next = i + 1 < fields.length ? fields[i + 1] : null;
      final end = next?.line ?? operation.end;
      final first = _nextContent(field.line + 1, end);
      if (first == null || _lines[first].indent < field.column) continue;
      final children = _items(first, end);
      if (children.isNotEmpty && _nextContent(children.last.end, end) != null) {
        throw const FormatException('无法识别 insert 子列表后的补丁字段');
      }
      for (final item in children) {
        final itemFields = _itemFields(item);
        if (!itemFields.any(
          (field) =>
              field.key == 'id' &&
              _scalar(field.value) == McpConstants.deepSeekPluginId,
        )) {
          continue;
        }
        if (result != null) _throwDuplicateEntry();
        result = (
          operation: operation,
          insert: field,
          item: item,
          column: itemFields.first.column,
          siblingCount: children.length,
          operationFieldCount: fields.length,
          nextOperationField: next,
          command: _readCommand(item, itemFields),
        );
      }
    }
    return result;
  }

  String? _readCommand(_PatchItem item, List<_PatchField> fields) {
    for (var i = 0; i < fields.length; i++) {
      final field = fields[i];
      if (field.key != 'config' || !_isBlockValue(field.value)) continue;
      final end = i + 1 < fields.length ? fields[i + 1].line : item.end;
      final first = _nextContent(field.line + 1, end);
      if (first == null || _lines[first].indent <= field.column) continue;
      for (final child in _fields(first, end, _lines[first].indent)) {
        if (child.key == McpConstants.commandKey) return _scalar(child.value);
      }
    }
    return null;
  }

  List<_PatchItem> _items(int first, int end) {
    final indent = _lines[first].indent;
    if (_lines[first].itemColumn == null) return [];
    final items = <_PatchItem>[];
    var start = first;
    var last = first;
    for (var i = first + 1; i < end; i++) {
      final line = _lines[i];
      if (line.isTrivia) continue;
      if (!line.isBlockContent && line.indent <= indent) {
        if (line.indent < indent || line.itemColumn == null) break;
        items.add((start: start, end: last + 1, indent: indent));
        start = i;
      }
      last = i;
    }
    items.add((start: start, end: last + 1, indent: indent));
    return items;
  }

  List<_PatchField> _itemFields(_PatchItem item) {
    var first = item.start;
    var column = _lines[first].itemColumn!;
    if (_isBlockValue(_lines[first].text.substring(column))) {
      final next = _nextContent(first + 1, item.end);
      if (next == null || _lines[next].indent <= item.indent) return [];
      first = next;
      column = _lines[first].indent;
    }
    if (_lines[first].field(first, column) == null) return [];
    return _fields(first, item.end, column).toList();
  }

  Iterable<_PatchField> _fields(int start, int end, int column) sync* {
    for (var i = start; i < end; i++) {
      if (i != start && _lines[i].indent != column) continue;
      final field = _lines[i].field(i, column);
      if (field != null) yield field;
    }
  }

  int? _nextContent(int start, int end) {
    for (var i = start; i < end; i++) {
      if (!_lines[i].isTrivia) return i;
    }
    return null;
  }

  Iterable<String> _entryLines(int indent, int column, String command) {
    final item = "${' ' * indent}-${' ' * (column - indent - 1)}";
    final field = ' ' * column;
    final option = ' ' * (column + 2);
    final ending = _lineEnding;
    return [
      '${item}id: ${McpConstants.deepSeekPluginId}$ending',
      "${field}name: '${McpConstants.deepSeekPluginName}'$ending",
      '${field}config:$ending',
      '${option}serverName: ${McpConstants.serverName}$ending',
      '${option}transport: stdio$ending',
      '$option${McpConstants.commandKey}: $command$ending',
      '$option${McpConstants.argsKey}: []$ending',
    ];
  }

  void _markBlockScalars() {
    int? headerColumn;
    int? bodyColumn;
    for (var i = 0; i < _lines.length; i++) {
      final line = _lines[i];
      if (line.isBlank) continue;
      if (headerColumn != null &&
          line.indent >= (bodyColumn ?? headerColumn + 1)) {
        bodyColumn ??= line.indent;
        line.isBlockContent = true;
        continue;
      }
      headerColumn = null;
      bodyColumn = null;
      if (line.isTrivia) continue;
      final source = line.text.substring(0, line.commentColumn).trimRight();
      final column = line.itemColumn ?? line.indent;
      if (source.length <= column) continue;
      final field = line.field(i, column);
      final value = field == null
          ? source.substring(column)
          : field.value.replaceFirst(_plainComment, '').trimRight();
      final block = _blockScalar.firstMatch(value);
      if (block == null) continue;
      headerColumn = field?.column ?? line.indent;
      final amount = block[1] ?? block[2];
      if (amount != null) bodyColumn = headerColumn + int.parse(amount);
    }
  }

  Iterable<String> _preservedComments(int start, int end) sync* {
    for (var i = start; i < end; i++) {
      final line = _lines[i];
      if (line.isBlockContent) continue;
      if (line.isTrivia) {
        yield line.raw;
        continue;
      }
      final comment = line.commentColumn;
      if (comment != null) {
        final ending = line.ending.isEmpty ? _lineEnding : line.ending;
        yield "${' ' * line.indent}${line.text.substring(comment)}$ending";
      }
    }
  }

  String _splice(int start, int end, Iterable<String> replacement) => [
    for (var i = 0; i < start; i++) _lines[i].raw,
    if (start > 0 && _lines[start - 1].ending.isEmpty && replacement.isNotEmpty)
      _lineEnding,
    ...replacement,
    for (var i = end; i < _lines.length; i++) _lines[i].raw,
  ].join();

  static bool _isBlockValue(String value) =>
      value.isEmpty || value.startsWith('#');

  static String? _scalar(String value) {
    value = value.trimRight();
    if (value.startsWith("'")) {
      return _singleQuoted.firstMatch(value)?[1]?.replaceAll("''", "'");
    }
    if (value.startsWith('"')) {
      final quoted = _doubleQuoted.firstMatch(value)?[1];
      if (quoted == null) return null;
      try {
        final normalized = quoted.replaceAllMapped(_yamlOnlyEscape, (match) {
          final escape = match[1]!;
          if (escape == r'\') return match[0]!;
          final codePoint =
              _yamlEscapeCharacters[escape] ??
              int.parse(escape.substring(1), radix: 16);
          if (codePoint > 0x10ffff ||
              (codePoint >= 0xd800 && codePoint <= 0xdfff)) {
            throw const FormatException('无效的 YAML Unicode 转义');
          }
          final encoded = jsonEncode(String.fromCharCode(codePoint));
          return encoded.substring(1, encoded.length - 1);
        });
        return jsonDecode(normalized) as String;
      } on FormatException {
        return null;
      }
    }
    return value.replaceFirst(_plainComment, '').trimRight();
  }

  static Never _throwDuplicateEntry() =>
      throw const FormatException('存在多个 ${McpConstants.deepSeekPluginId} 条目');
}

class _PatchLine {
  _PatchLine(this.raw) : text = raw.replaceFirst(_ending, '');

  static final _ending = RegExp(r'(?:\r\n|\n|\r)$');
  static final _leadingSpaces = RegExp(r'^ *');
  static final _item = RegExp(r'^-(?:[ \t]+|$)');
  static final _field = RegExp(
    r'''^("(?:[^"\\]|\\.)*"|'(?:[^']|'')*'|'''
    r'''(?![-?:](?:[ \t]|$))[^"'#\[\]{}, \t](?:(?![ \t]#).)*?):(?:[ \t]+|$)''',
  );

  final String raw;
  final String text;
  bool isBlockContent = false;

  late final int indent = _leadingSpaces.firstMatch(text)!.end;
  late final String content = text.substring(indent);
  String get ending => raw.substring(text.length);
  bool get isBlank => content.trim().isEmpty;
  bool get isTrivia =>
      !isBlockContent && (isBlank || content.trimLeft().startsWith('#'));

  int? get itemColumn {
    if (isBlockContent) return null;
    final dash = _item.firstMatch(content);
    return dash == null ? null : indent + dash.end;
  }

  late final int? commentColumn = _findCommentColumn();

  int? _findCommentColumn() {
    String? quote;
    var atTokenStart = true;
    for (var i = indent; i < text.length; i++) {
      final char = text[i];
      final next = i + 1 < text.length ? text[i + 1] : '';
      if (quote != null) {
        if ((quote == '"' && char == r'\') ||
            (quote == "'" && char == "'" && next == "'")) {
          i++;
        } else if (quote == char) {
          quote = null;
        }
        continue;
      }
      if (char == ' ' || char == '\t') continue;
      if (char == '#' &&
          (i == indent || text[i - 1] == ' ' || text[i - 1] == '\t')) {
        return i;
      }
      if (atTokenStart && (char == '"' || char == "'")) quote = char;
      atTokenStart =
          '[{,'.contains(char) ||
          ((char == ':' || char == '-') && (next == ' ' || next == '\t'));
    }
    return null;
  }

  _PatchField? field(int index, int column) {
    if (isBlockContent) return null;
    final match = _field.firstMatch(text.substring(column));
    if (match == null) return null;
    final key = _DeepSeekHarnessConfig._scalar(match[1]!);
    if (key == null) return null;
    return (
      line: index,
      column: column,
      key: key,
      value: text.substring(column + match.end),
    );
  }
}
