import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/settings/mcp/mcp_platforms.dart';

void main() {
  late Directory temporary;
  late Map<String, String> environment;
  const helper = r'C:\Users\测试 & QA\AppData\Local\TranSnap\transnap-mcp.exe';

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('transnap-mcp-win-');
    final profile = Directory('${temporary.path}/Profile')..createSync();
    environment = {
      'USERPROFILE': profile.path,
      'APPDATA': '${temporary.path}/Roaming',
      'PATH': 'relative;;"${temporary.path}/npm & cli"',
      'PATHEXT': '.EXE;.CMD;.BAT',
      if (Platform.isWindows) 'SystemRoot': Platform.environment['SystemRoot']!,
    };
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  McpPlatform platform(String id) => mcpPlatforms.firstWhere((p) => p.id == id);
  McpPlatformService service([String command = helper]) =>
      McpPlatformService(helperPath: command, windowsEnvironment: environment);

  test('Windows 无 HOME 时按 APPDATA 和 USERPROFILE 分别写入，保留已有配置和备份', () async {
    for (final (id, config) in [
      ('claude-desktop', 'Roaming/Claude/claude_desktop_config.json'),
      ('pi', 'Profile/.pi/agent/mcp.json'),
    ]) {
      final client = platform(id);
      final file = File('${temporary.path}/$config');
      final mcp = service();
      expect(await mcp.detect(client), McpInstallState.missing);
      const original = '{"mcpServers":{"other":{"command":"existing"}}}';
      file.createSync(recursive: true);
      file.writeAsStringSync(id == 'pi' ? '// Pi\n$original' : original);
      final before = file.readAsStringSync();
      await mcp.install(client);
      expect(await mcp.detect(client), McpInstallState.installed);
      expect(
        await service(helper.toLowerCase()).detect(client),
        McpInstallState.installed,
      );
      expect(
        await service(r'D:\Other\transnap-mcp.exe').detect(client),
        McpInstallState.pathChanged,
      );
      expect(File('${file.path}.bak').readAsStringSync(), before);
      final servers = jsonDecode(file.readAsStringSync())['mcpServers'] as Map;
      expect(servers['transnap']['command'], helper);
      await mcp.remove(client);
      expect(jsonDecode(file.readAsStringSync()), jsonDecode(original));
    }
  });

  test('Windows DeepSeek Harness 优先 DSH_HOME，未设置时写入用户目录并能读取带反斜杠的命令', () async {
    for (final path in ['Profile/.dsh', 'Custom dsh']) {
      final folder = Directory('${temporary.path}/$path')..createSync();
      if (path == 'Custom dsh') environment['DSH_HOME'] = folder.path;
      final client = platform('deepseek-harness');
      final mcp = service();
      await mcp.install(client);
      expect(
        File('${folder.path}/cordis.patch.yml').readAsStringSync(),
        contains(helper),
      );
      expect(await mcp.detect(client), McpInstallState.installed);
      await mcp.remove(client);
      expect(await mcp.detect(client), McpInstallState.notInstalled);
    }
  });

  test('Windows 从分号分隔的带引号路径按 PATHEXT 检测 npm 的 pi.cmd', () async {
    File('${temporary.path}/npm & cli/pi.cmd').createSync(recursive: true);
    final client = platform('pi');
    expect(await service().detect(client), McpInstallState.notInstalled);
    environment['PATHEXT'] = '.COM;.EXE';
    expect(await service().detect(client), McpInstallState.missing);
  });

  test('Claude Code 使用 CLAUDE_CONFIG_DIR，用户级登记支持带中文的 Windows 路径', () async {
    File('${temporary.path}/npm & cli/claude.cmd').createSync(recursive: true);
    final dir = environment['CLAUDE_CONFIG_DIR'] =
        '${temporary.path}/claude config';
    final file = File('$dir/.claude.json')..createSync(recursive: true);
    file.writeAsStringSync(
      jsonEncode({
        'mcpServers': {
          'transnap': {'command': helper.toUpperCase().replaceAll(r'\', '/')},
        },
      }),
    );
    expect(
      await service().detect(platform('claude-code')),
      McpInstallState.installed,
    );
    file.writeAsStringSync('{}');
    expect(
      await service().detect(platform('claude-code')),
      McpInstallState.notInstalled,
    );
  });

  test('缺少 APPDATA 时明确失败，不写入相对路径', () async {
    environment.remove('APPDATA');
    await expectLater(
      service().install(platform('claude-desktop')),
      throwsA(isA<McpPlatformException>()),
    );
  });

  test('Windows 客户端返回 UTF-8 中文命令路径时准确识别，带后缀的副本算路径变化', () async {
    File('${temporary.path}/npm & cli/codex.cmd')
      ..createSync(recursive: true)
      ..writeAsStringSync('@echo off\r\ntype registered.json\r\n');
    final mcp = service();
    final client = platform('codex');
    final file = File('${mcp.home}/registered.json');
    for (final (path, state) in [
      (helper, McpInstallState.installed),
      ('$helper.backup', McpInstallState.pathChanged),
    ]) {
      file.writeAsStringSync(
        jsonEncode({
          'name': 'transnap',
          'transport': {'command': path},
        }),
      );
      expect(await mcp.detect(client), state);
    }
  }, skip: !Platform.isWindows);

  test('Windows 三个 npm 命令保留含空格与 & 的路径，并从 JSON 识别已登记路径', () async {
    const command = r'C:\Users\Dev & QA\Local\TranSnap\transnap-mcp.exe';
    for (final (id, name) in [
      ('claude-code', 'claude'),
      ('codex', 'codex'),
      ('grok', 'grok'),
    ]) {
      final cli = File('${temporary.path}/npm & cli/$name.cmd');
      cli.createSync(recursive: true);
      cli.writeAsStringSync(
        r'''@echo off
if "%2"=="remove" (
  if exist registered del registered
  if exist .claude.json del .claude.json
  exit /b 0
)
if "%2"=="add" goto register
if not exist registered exit /b 1
set /p value=<registered
echo {"name":"transnap","command":"%value:\=\\%"}
exit /b 0
:register
if not "%~2"=="" (
  shift /1
  goto register
)
<nul set /p "p=%~1">registered
if /i "%~n0"=="claude" goto claude
exit /b 0
:claude
set "pathValue=%~1"
echo {"mcpServers":{"transnap":{"command":"%pathValue:\=\\%"}}}>.claude.json
exit /b 0
'''
            .replaceAll('\n', '\r\n'),
      );
      final client = platform(id);
      final mcp = service(command);
      expect(await mcp.detect(client), McpInstallState.notInstalled);
      await mcp.install(client);
      expect(File('${mcp.home}/registered').readAsStringSync(), command);
      expect(await mcp.detect(client), McpInstallState.installed);
      await mcp.remove(client);
      expect(await mcp.detect(client), McpInstallState.notInstalled);
    }
  }, skip: !Platform.isWindows);
}
