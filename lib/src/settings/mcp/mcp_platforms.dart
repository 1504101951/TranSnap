import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../common/constants/protocol/mcp_constants.dart';

part 'deepseek_harness_config.dart';

enum McpPlatformKind { command, configFile }

enum McpInstallState {
  missing,
  checking,
  failed,
  notInstalled,
  installed,
  pathChanged;

  String label(McpPlatform platform) => switch (this) {
    missing => '未检测到 ${platform.clientName}',
    checking => '检测中',
    failed => '检测失败',
    notInstalled => '未安装',
    installed => '已安装',
    pathChanged => '路径已变化',
  };
}

sealed class McpPlatform {
  const McpPlatform({required this.id, required this.name});

  final String id;

  final String name;

  String get clientName;

  McpPlatformKind get kind;

  String? get restartHint => null;
}

class CommandMcpPlatform extends McpPlatform {
  const CommandMcpPlatform({
    required super.id,
    required super.name,
    required this.executable,
    required this.detectArgs,
    required this.addArgs,
    required this.removeArgs,
  });

  static const helperToken = '{helper}';

  final String executable;
  final List<String>? detectArgs;
  final List<String> addArgs;
  final List<String> removeArgs;

  @override
  String get clientName => '$executable CLI';

  @override
  McpPlatformKind get kind => McpPlatformKind.command;
}

class ConfigFileMcpPlatform extends McpPlatform {
  const ConfigFileMcpPlatform({
    required super.id,
    required super.name,
    required this.clientName,
    required this.clientDirectory,
    required this.configFile,
    required this.restartHint,
    this.executable,
    this.windowsAppDataDirectory,
    this.allowJsonComments = false,
  });

  @override
  final String clientName;

  final String clientDirectory;
  final String? windowsAppDataDirectory;

  final String configFile;

  final String? executable;

  final bool allowJsonComments;

  @override
  final String restartHint;

  @override
  McpPlatformKind get kind => McpPlatformKind.configFile;
}

class DeepSeekHarnessMcpPlatform extends McpPlatform {
  const DeepSeekHarnessMcpPlatform()
    : super(id: 'deepseek-harness', name: 'DeepSeek Harness');

  @override
  String get clientName => name;

  @override
  McpPlatformKind get kind => McpPlatformKind.configFile;

  @override
  String get restartHint => '重启 DeepSeek Harness 或等待热重载后生效';
}

const mcpPlatforms = <McpPlatform>[
  CommandMcpPlatform(
    id: 'claude-code',
    name: 'Claude Code',
    executable: 'claude',
    detectArgs: null,
    addArgs: [
      'mcp',
      'add',
      '-s',
      'user',
      McpConstants.serverName,
      '--',
      CommandMcpPlatform.helperToken,
    ],
    removeArgs: ['mcp', 'remove', '-s', 'user', McpConstants.serverName],
  ),
  ConfigFileMcpPlatform(
    id: 'claude-desktop',
    name: 'Claude 桌面',
    clientName: 'Claude 桌面',
    clientDirectory: 'Library/Application Support/Claude',
    windowsAppDataDirectory: 'Claude',
    configFile: 'claude_desktop_config.json',
    restartHint: '重启 Claude 后生效',
  ),
  CommandMcpPlatform(
    id: 'codex',
    name: 'Codex（CLI 与桌面 App 共用）',
    executable: 'codex',
    detectArgs: ['mcp', 'get', McpConstants.serverName, '--json'],
    addArgs: [
      'mcp',
      'add',
      McpConstants.serverName,
      '--',
      CommandMcpPlatform.helperToken,
    ],
    removeArgs: ['mcp', 'remove', McpConstants.serverName],
  ),
  CommandMcpPlatform(
    id: 'grok',
    name: 'Grok',
    executable: 'grok',
    detectArgs: ['mcp', 'list', '--json'],
    addArgs: [
      'mcp',
      'add',
      '-s',
      'user',
      McpConstants.serverName,
      CommandMcpPlatform.helperToken,
    ],
    removeArgs: ['mcp', 'remove', '-s', 'user', McpConstants.serverName],
  ),
  ConfigFileMcpPlatform(
    id: 'pi',
    name: 'Pi Agent',
    clientName: 'Pi Agent',
    clientDirectory: '.pi/agent',
    configFile: 'mcp.json',
    restartHint: '重启 Pi 或执行 /mcp 后生效',
    executable: 'pi',
    allowJsonComments: true,
  ),
  DeepSeekHarnessMcpPlatform(),
];

class McpPlatformException implements Exception {
  const McpPlatformException(this.message);

  final String message;

  @override
  String toString() => message;
}

class McpPlatformService {
  McpPlatformService({
    required this.helperPath,
    String? home,
    String? dshHome,
    Future<String> Function()? searchPath,
    Map<String, String>? windowsEnvironment,
  }) : _windows =
           windowsEnvironment ??
           (Platform.isWindows ? Platform.environment : null) {
    final windows = _windows;
    final environment = windows ?? Platform.environment;
    final profile =
        home ?? environment[windows == null ? 'HOME' : 'USERPROFILE'];
    if (profile == null || profile.isEmpty) {
      throw const McpPlatformException('无法确定当前用户目录');
    }
    this.home = profile;
    _searchPath =
        searchPath ??
        (windows == null ? loginShellPath : () async => windows['PATH'] ?? '');
    final claudeDir = home ?? environment['CLAUDE_CONFIG_DIR'];
    _claudeConfig = File(
      '${claudeDir == null || claudeDir.isEmpty ? profile : claudeDir}/.claude.json',
    );
    final environmentHome = environment['DSH_HOME'];
    _dshHome =
        dshHome ??
        (environmentHome == null || environmentHome.isEmpty
            ? '${this.home}/.dsh'
            : environmentHome);
  }

  final String helperPath;
  late final String home;
  final Map<String, String>? _windows;
  late final String _dshHome;
  late final File _claudeConfig;
  late final Future<String> Function() _searchPath;
  Future<String>? _path;

  static const _detectionLimit = Duration(seconds: 5);

  static Future<ProcessResult> _execute(
    String executable,
    List<String> args, {
    required bool detecting,
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    try {
      final process = await Process.start(
        executable,
        args,
        workingDirectory: workingDirectory,
        environment: environment,
      );
      await process.stdin.close();
      Future<String> read(Stream<List<int>> stream) async {
        final buffer = BytesBuilder(copy: false);
        await stream.forEach(buffer.add);
        final bytes = buffer.takeBytes();
        try {
          return utf8.decode(bytes);
        } on FormatException {
          return systemEncoding.decode(bytes);
        }
      }

      final output = (
        process.exitCode,
        read(process.stdout),
        read(process.stderr),
      ).wait;
      final (status, stdout, stderr) = detecting
          ? await output.timeout(
              _detectionLimit,
              onTimeout: () {
                process.kill(ProcessSignal.sigkill);
                throw const McpPlatformException('接入平台检测超时，请重试。');
              },
            )
          : await output;
      return ProcessResult(process.pid, status, stdout, stderr);
    } on ParallelWaitError {
      throw const McpPlatformException('无法读取客户端命令的输出。');
    } on ProcessException catch (error) {
      throw McpPlatformException(error.message);
    }
  }

  static Future<String> loginShellPath() async {
    const marker = '__TRANSNAP_PATH__';
    final shell = Platform.environment['SHELL'] ?? '/bin/zsh';
    final result = await _execute(shell, [
      '-ilc',
      'printf "$marker%s" "\$PATH"',
    ], detecting: true);
    final output = result.stdout as String;
    final start = output.lastIndexOf(marker);
    if (result.exitCode != 0 || start < 0) {
      throw const McpPlatformException('无法读取登录 shell 的 PATH。');
    }
    return output.substring(start + marker.length).trim();
  }

  Future<McpInstallState> detect(McpPlatform platform) async {
    switch (platform) {
      case CommandMcpPlatform():
        final executable = await _locate(platform.executable);
        if (executable == null) return McpInstallState.missing;
        final args = platform.detectArgs;
        if (args == null) return _detectJson(_claudeConfig);
        final result = await _run(executable, args, detecting: true);
        final output = result.stdout as String;
        if (result.exitCode != 0) {
          final message = '${result.stderr}$output'.trim();
          if (result.exitCode == 1 &&
              (message.isEmpty || message.contains('No MCP server named'))) {
            return McpInstallState.notInstalled;
          }
          throw McpPlatformException(
            '${platform.name} 检测失败（退出码 ${result.exitCode}）。',
          );
        }
        if (_windows == null
            ? output.contains(helperPath)
            : _hasWindowsCommand(output)) {
          return McpInstallState.installed;
        }
        return output.contains(McpConstants.serverName)
            ? McpInstallState.pathChanged
            : McpInstallState.notInstalled;
      case ConfigFileMcpPlatform():
        final file = _jsonConfigFile(platform);
        if (!await _hasClient(file.parent, platform.executable)) {
          return McpInstallState.missing;
        }
        return _detectJson(file, allowComments: platform.allowJsonComments);
      case DeepSeekHarnessMcpPlatform():
        final file = _deepSeekConfigFile;
        if (!await _hasClient(file.parent, 'dsh')) {
          return McpInstallState.missing;
        }
        final entry = (await _readDeepSeekConfig(file)).entry;
        if (entry == null) return McpInstallState.notInstalled;
        return _sameHelper(entry.command)
            ? McpInstallState.installed
            : McpInstallState.pathChanged;
    }
  }

  Future<McpInstallState> _detectJson(
    File file, {
    bool allowComments = false,
  }) async {
    final config = await _readJsonConfig(file, allowComments: allowComments);
    final entry = _servers(file, config)[McpConstants.serverName];
    if (entry == null) return McpInstallState.notInstalled;
    return entry is Map && _sameHelper(entry[McpConstants.commandKey])
        ? McpInstallState.installed
        : McpInstallState.pathChanged;
  }

  Future<void> install(McpPlatform platform) async {
    if (_windows == null) await _clearQuarantine();
    switch (platform) {
      case CommandMcpPlatform():
        final executable = await _requireExecutable(platform);
        await _run(executable, platform.removeArgs);
        await _checked(executable, [
          for (final arg in platform.addArgs)
            arg == CommandMcpPlatform.helperToken ? helperPath : arg,
        ]);
      case ConfigFileMcpPlatform():
        final file = _jsonConfigFile(platform);
        final config = await _readJsonConfig(
          file,
          allowComments: platform.allowJsonComments,
        );
        final servers = _servers(file, config);
        servers[McpConstants.serverName] = {
          McpConstants.commandKey: helperPath,
          McpConstants.argsKey: <String>[],
        };
        config[McpConstants.serversKey] = servers;
        await _writeConfig(
          file,
          '${const JsonEncoder.withIndent('  ').convert(config)}\n',
          createParent: platform.executable != null,
        );
      case DeepSeekHarnessMcpPlatform():
        final file = _deepSeekConfigFile;
        final config = await _readDeepSeekConfig(file);
        await _writeConfig(
          file,
          config.install(helperPath),
          createParent: true,
        );
    }
  }

  Future<void> remove(McpPlatform platform) async {
    switch (platform) {
      case CommandMcpPlatform():
        await _checked(await _requireExecutable(platform), platform.removeArgs);
      case ConfigFileMcpPlatform():
        final file = _jsonConfigFile(platform);
        final config = await _readJsonConfig(
          file,
          allowComments: platform.allowJsonComments,
        );
        final servers = _servers(file, config);
        if (platform.executable != null &&
            !servers.containsKey(McpConstants.serverName)) {
          return;
        }
        servers.remove(McpConstants.serverName);
        await _writeConfig(
          file,
          '${const JsonEncoder.withIndent('  ').convert(config)}\n',
        );
      case DeepSeekHarnessMcpPlatform():
        final file = _deepSeekConfigFile;
        final config = await _readDeepSeekConfig(file);
        if (config.entry == null) return;
        await _writeConfig(file, config.remove());
    }
  }

  Future<bool> _hasClient(Directory directory, String? executable) async =>
      await directory.exists() ||
      (executable != null && await _locate(executable) != null);

  static String _windowsPath(String value) =>
      value.replaceAll(r'\\', r'\').replaceAll('/', r'\').toLowerCase();

  bool _hasWindowsCommand(String output) {
    final command = RegExp.escape(_windowsPath(helperPath));
    return RegExp(r'''(?:^|[\s"'=:])''' + command + r'''(?=$|[\s"'])''')
        .hasMatch(_windowsPath(output));
  }

  bool _sameHelper(Object? command) =>
      command is String &&
      (_windows == null
          ? command == helperPath
          : _windowsPath(command) == _windowsPath(helperPath));

  Future<String?> _locate(String name) async {
    final lookup = _path ??= _searchPath();
    final String path;
    try {
      path = await lookup;
    } on McpPlatformException {
      if (identical(_path, lookup)) _path = null;
      rethrow;
    }
    final windows = _windows;
    final extensions = windows == null
        ? ['']
        : (windows['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD')
              .split(';')
              .map((value) => value.trim().toLowerCase())
              .where(const {'.exe', '.com', '.cmd', '.bat'}.contains);
    for (final entry in path.split(windows == null ? ':' : ';')) {
      final directory = windows == null
          ? entry
          : entry.trim().replaceAll('"', '');
      if (directory.isEmpty) continue;
      if (windows != null && !Directory(directory).isAbsolute) continue;
      for (final extension in extensions) {
        final candidate = File('$directory/$name$extension');
        if (await candidate.exists()) return candidate.absolute.path;
      }
    }
    return null;
  }

  Future<String> _requireExecutable(CommandMcpPlatform platform) async {
    final executable = await _locate(platform.executable);
    if (executable == null) {
      throw McpPlatformException('未检测到 ${platform.clientName}');
    }
    return executable;
  }

  Future<ProcessResult> _run(
    String executable,
    List<String> args, {
    bool detecting = false,
  }) async {
    final environment = {'PATH': await (_path ??= _searchPath())};
    final windows = _windows;
    if (windows != null &&
        RegExp(r'\.(cmd|bat)$', caseSensitive: false).hasMatch(executable)) {
      final root = windows['SystemRoot'];
      if (root == null || root.isEmpty) {
        throw const McpPlatformException('无法确定 Windows 系统目录');
      }
      environment['TRANSNAP_CLI'] = '"$executable"';
      environment['TRANSNAP_HELPER'] = '"$helperPath"';
      final command = [
        '%TRANSNAP_CLI%',
        for (final arg in args) arg == helperPath ? '%TRANSNAP_HELPER%' : arg,
      ].join(' ');
      executable = '$root\\System32\\cmd.exe';
      args = ['/d', '/v:off', '/s', '/c', command];
    }
    return _execute(
      executable,
      args,
      detecting: detecting,
      workingDirectory: home,
      environment: environment,
    );
  }

  Future<void> _checked(String executable, List<String> args) async {
    final result = await _run(executable, args);
    if (result.exitCode == 0) return;
    final message = '${result.stderr}'.trim().isNotEmpty
        ? '${result.stderr}'.trim()
        : '${result.stdout}'.trim();
    throw McpPlatformException(message);
  }

  Future<void> _clearQuarantine() async {
    final result = await Process.run('/usr/bin/xattr', [
      '-d',
      'com.apple.quarantine',
      helperPath,
    ]);
    final error = '${result.stderr}'.trim();
    if (result.exitCode == 0 || error.contains('No such xattr')) return;
    throw McpPlatformException(error);
  }

  File _jsonConfigFile(ConfigFileMcpPlatform platform) {
    final folder = platform.windowsAppDataDirectory;
    if (_windows != null && folder != null) {
      final appData = _windows['APPDATA'];
      if (appData == null || appData.isEmpty) {
        throw const McpPlatformException('无法确定 Windows 应用数据目录');
      }
      return File('$appData/$folder/${platform.configFile}');
    }
    return File('$home/${platform.clientDirectory}/${platform.configFile}');
  }

  File get _deepSeekConfigFile => File('$_dshHome/cordis.patch.yml');

  Future<Map<String, Object?>> _readJsonConfig(
    File file, {
    required bool allowComments,
  }) async {
    final source = await _readConfig(file);
    if (source == null) return {};
    try {
      final decoded = jsonDecode(
        allowComments ? _stripJsonComments(source) : source,
      );
      if (decoded is Map<String, Object?>) return decoded;
    } on FormatException catch (error) {
      throw McpPlatformException('${file.path} 不是有效的 JSON：${error.message}');
    }
    throw McpPlatformException('${file.path} 顶层不是 JSON 对象');
  }

  Map<String, Object?> _servers(File file, Map<String, Object?> config) {
    final servers = config[McpConstants.serversKey];
    if (servers is Map<String, Object?>) return servers;
    if (config.containsKey(McpConstants.serversKey)) {
      throw McpPlatformException(
        '${file.path} 的 ${McpConstants.serversKey} 不是 JSON 对象',
      );
    }
    return {};
  }

  Future<_DeepSeekHarnessConfig> _readDeepSeekConfig(File file) async {
    final source = await _readConfig(file) ?? '';
    try {
      return _DeepSeekHarnessConfig(source);
    } on FormatException catch (error) {
      throw McpPlatformException('${file.path}：${error.message}');
    }
  }

  Future<String?> _readConfig(File file) async {
    try {
      if (!await file.exists()) return null;
      return await file.readAsString();
    } on FileSystemException catch (error) {
      throw McpPlatformException('${error.message}：${error.path}');
    }
  }

  Future<void> _writeConfig(
    File file,
    String content, {
    bool createParent = false,
  }) async {
    final temporary = File('${file.path}.tmp');
    try {
      if (createParent) await file.parent.create(recursive: true);
      await temporary.create(exclusive: true);
      var renamed = false;
      try {
        if (await file.exists()) await file.copy('${file.path}.bak');
        await temporary.writeAsString(content, flush: true);
        await temporary.rename(file.path);
        renamed = true;
      } finally {
        if (!renamed && await temporary.exists()) await temporary.delete();
      }
    } on FileSystemException catch (error) {
      throw McpPlatformException('${error.message}：${error.path}');
    }
  }
}

enum _JsonCommentState { text, string, escape, line, block }

String _stripJsonComments(String source) {
  final result = StringBuffer();
  var state = _JsonCommentState.text;
  for (var i = 0; i < source.length; i++) {
    final char = source[i];
    switch (state) {
      case _JsonCommentState.text:
        final next = i + 1 < source.length ? source[i + 1] : '';
        if (char == '/' && (next == '/' || next == '*')) {
          result.write(' ');
          state = next == '/'
              ? _JsonCommentState.line
              : _JsonCommentState.block;
          i++;
          continue;
        }
        result.write(char);
        if (char == '"') state = _JsonCommentState.string;
      case _JsonCommentState.string:
        result.write(char);
        if (char == '"') state = _JsonCommentState.text;
        if (char == r'\') state = _JsonCommentState.escape;
      case _JsonCommentState.escape:
        result.write(char);
        state = _JsonCommentState.string;
      case _JsonCommentState.line:
        if (char == '\n' || char == '\r') {
          result.write(char);
          state = _JsonCommentState.text;
        }
      case _JsonCommentState.block:
        if (char == '\n' || char == '\r') result.write(char);
        if (char == '*' && i + 1 < source.length && source[i + 1] == '/') {
          state = _JsonCommentState.text;
          i++;
        }
    }
  }
  if (state == _JsonCommentState.block) {
    throw const FormatException('块注释未结束');
  }
  return result.toString();
}
