@TestOn('mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/settings/mcp/mcp_platforms.dart';

void main() {
  late Directory root;
  late Directory bin;
  late Directory home;
  late String helper;

  const fakeCli = r'''#!/bin/bash
cli=$(basename "$0"); store="$(dirname "$0")/$cli.registered"
args=(); skip=0
for a in "$@"; do
  if [ $skip = 1 ]; then skip=0; continue; fi
  case "$a" in -s) skip=1 ;; --json|--) ;; *) args+=("$a") ;; esac
done
case "${args[1]}" in
  get) [ -f "$store" ] || { echo "No MCP server named \"${args[2]}\"" >&2; exit 1; }
       echo "${args[2]}: command $(cat "$store")" ;;
  list) if [ -f "$store" ]; then echo "[{\"name\":\"transnap\",\"command\":\"$(cat "$store")\"}]"; else echo "[]"; fi ;;
  add) if [ "$cli" = claude ] && [ -f "$store" ]; then echo "MCP server ${args[2]} already exists" >&2; exit 1; fi
       if [ "$cli" = claude ]; then printf '{"mcpServers":{"transnap":{"command":"%s"}}}' "${args[3]}" > .claude.json; fi
       printf '%s' "${args[3]}" > "$store" ;;
  remove) [ -f "$store" ] || { echo "No MCP server named \"${args[2]}\"" >&2; exit 1; }
          if [ "$cli" = claude ]; then printf '{}' > .claude.json; fi
          rm "$store" ;;
esac
''';

  setUp(() {
    root = Directory.systemTemp.createTempSync('mcp-platforms-');
    bin = Directory('${root.path}/bin')..createSync();
    home = Directory('${root.path}/home')..createSync();
    helper = '${root.path}/TranSnap.app/Contents/MacOS/transnap-mcp';
    File(helper).createSync(recursive: true);
  });

  tearDown(() => root.deleteSync(recursive: true));

  void installCli(String name) {
    final file = File('${bin.path}/$name')..writeAsStringSync(fakeCli);
    Process.runSync('/bin/chmod', ['+x', file.path]);
  }

  McpPlatformService service({String? helperPath, String? dshHome}) =>
      McpPlatformService(
        helperPath: helperPath ?? helper,
        home: home.path,
        dshHome: dshHome,
        searchPath: () async => '${bin.path}:/usr/bin:/bin',
      );

  McpPlatform platform(String id) => mcpPlatforms.firstWhere((p) => p.id == id);

  test('平台注册表按顺序包含六个平台', () {
    expect(mcpPlatforms.map((p) => p.id), [
      'claude-code',
      'claude-desktop',
      'codex',
      'grok',
      'pi',
      'deepseek-harness',
    ]);
    expect(
      mcpPlatforms
          .where((p) => p.kind == McpPlatformKind.configFile)
          .map((p) => p.id),
      ['claude-desktop', 'pi', 'deepseek-harness'],
    );
  });

  for (final (id, cli) in [
    ('claude-code', 'claude'),
    ('codex', 'codex'),
    ('grok', 'grok'),
  ]) {
    test('$id：未检测到、安装、重复安装、路径变化与删除', () async {
      final mcp = service();
      final target = platform(id);
      expect(await mcp.detect(target), McpInstallState.missing);

      installCli(cli);
      expect(await mcp.detect(target), McpInstallState.notInstalled);
      await mcp.install(target);
      expect(await mcp.detect(target), McpInstallState.installed);
      expect(File('${bin.path}/$cli.registered').readAsStringSync(), helper);

      await mcp.install(target);
      expect(await mcp.detect(target), McpInstallState.installed);

      const moved = '/Old/TranSnap.app/Contents/MacOS/transnap-mcp';
      if (id == 'claude-code') {
        File(
          '${home.path}/.claude.json',
        ).writeAsStringSync('{"mcpServers":{"transnap":{"command":"$moved"}}}');
      } else {
        File('${bin.path}/$cli.registered').writeAsStringSync(moved);
      }
      expect(await mcp.detect(target), McpInstallState.pathChanged);

      await mcp.remove(target);
      expect(await mcp.detect(target), McpInstallState.notInstalled);
      await expectLater(
        mcp.remove(target),
        throwsA(
          isA<McpPlatformException>().having(
            (e) => e.message,
            'message',
            contains('No MCP server'),
          ),
        ),
      );
    });
  }

  test('Claude Code 只识别用户范围的命令，项目配置和同名前缀不会冒充本机登记', () async {
    installCli('claude');
    final mcp = service();
    final client = platform('claude-code');
    final file = File('${home.path}/.claude.json');
    file.writeAsStringSync(
      '{"projects":{"dir":{"mcpServers":{"transnap":{"command":"$helper"}}}}}',
    );
    expect(await mcp.detect(client), McpInstallState.notInstalled);
    file.writeAsStringSync(
      '{"mcpServers":{"transnap":{"command":"$helper.old"}}}',
    );
    expect(await mcp.detect(client), McpInstallState.pathChanged);
    file.writeAsStringSync('{"mcpServers":[]}');
    await expectLater(mcp.detect(client), throwsA(isA<McpPlatformException>()));
    expect(file.readAsStringSync(), '{"mcpServers":[]}');
  });

  test('客户端命令异常退出显示检测失败，修复后可重新读取登记状态', () async {
    installCli('codex');
    final cli = File('${bin.path}/codex');
    final mcp = service();
    final client = platform('codex');
    cli.writeAsStringSync('#!/bin/sh\nexit 2\n');
    await expectLater(mcp.detect(client), throwsA(isA<McpPlatformException>()));
    cli.writeAsStringSync(fakeCli);
    expect(await mcp.detect(client), McpInstallState.notInstalled);
  });

  test('命令式平台找不到 CLI 时安装报未检测到', () async {
    await expectLater(
      service().install(platform('codex')),
      throwsA(
        isA<McpPlatformException>().having(
          (e) => e.message,
          'message',
          '未检测到 codex CLI',
        ),
      ),
    );
  });

  test('Claude 桌面：客户端目录缺失为未检测到；安装只写自身条目、保留其他内容并备份原文件', () async {
    final mcp = service();
    final target = platform('claude-desktop');
    expect(await mcp.detect(target), McpInstallState.missing);

    final directory = Directory(
      '${home.path}/Library/Application Support/Claude',
    )..createSync(recursive: true);
    expect(await mcp.detect(target), McpInstallState.notInstalled);

    final config = File('${directory.path}/claude_desktop_config.json');
    const original =
        '{"globalShortcut": "Alt+Space", "mcpServers": {"other": {"command": "/usr/bin/other"}}}';
    config.writeAsStringSync(original);
    await mcp.install(target);
    expect(await mcp.detect(target), McpInstallState.installed);
    final written =
        jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
    expect(written['globalShortcut'], 'Alt+Space');
    expect(written['mcpServers'], {
      'other': {'command': '/usr/bin/other'},
      'transnap': {'command': helper, 'args': <Object?>[]},
    });
    expect(File('${config.path}.bak').readAsStringSync(), original);

    final moved = jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
    (moved['mcpServers'] as Map)['transnap'] = {'command': '/Old/transnap-mcp'};
    config.writeAsStringSync(jsonEncode(moved));
    expect(await mcp.detect(target), McpInstallState.pathChanged);

    await mcp.remove(target);
    expect(await mcp.detect(target), McpInstallState.notInstalled);
    expect((jsonDecode(config.readAsStringSync()) as Map)['mcpServers'], {
      'other': {'command': '/usr/bin/other'},
    });
  });

  test('Claude 桌面：没有配置文件时安装新建文件；配置不是 JSON 时检测报错并保留原文件', () async {
    final mcp = service();
    final target = platform('claude-desktop');
    final directory = Directory(
      '${home.path}/Library/Application Support/Claude',
    )..createSync(recursive: true);
    final config = File('${directory.path}/claude_desktop_config.json');

    await mcp.install(target);
    expect(jsonDecode(config.readAsStringSync()), {
      'mcpServers': {
        'transnap': {'command': helper, 'args': <Object?>[]},
      },
    });
    expect(File('${config.path}.bak').existsSync(), isFalse);

    config.writeAsStringSync('{not json');
    await expectLater(
      mcp.detect(target),
      throwsA(
        isA<McpPlatformException>().having(
          (e) => e.message,
          'message',
          contains('不是有效的 JSON'),
        ),
      ),
    );
    expect(config.readAsStringSync(), '{not json');
  });

  test('Pi：CLI 或 agent 目录任一存在即可检测到；仅有 CLI 时可创建配置', () async {
    final mcp = service();
    final target = platform('pi');
    final directory = Directory('${home.path}/.pi/agent');
    expect(await mcp.detect(target), McpInstallState.missing);

    directory.createSync(recursive: true);
    expect(await mcp.detect(target), McpInstallState.notInstalled);

    directory.deleteSync();
    installCli('pi');
    expect(await mcp.detect(target), McpInstallState.notInstalled);

    final config = File('${directory.path}/mcp.json');
    await mcp.install(target);
    expect(await mcp.detect(target), McpInstallState.installed);
    expect(jsonDecode(config.readAsStringSync()), {
      'mcpServers': {
        'transnap': {'command': helper, 'args': <Object?>[]},
      },
    });
    expect(File('${config.path}.bak').existsSync(), isFalse);
  });

  test('Pi：读取 JSONC 的两类注释并保留字符串，重装和删除只改变 transnap 条目且备份', () async {
    final mcp = service();
    final target = platform('pi');
    final directory = Directory('${home.path}/.pi/agent')
      ..createSync(recursive: true);
    final config = File('${directory.path}/mcp.json');
    const original = r'''{
  // Pi agent settings
  "theme": "https://example.invalid/theme",
  /* Other servers
     must remain configured. */
  "mcpServers": {
    "other": {"command": "a\"/*literal*/\\x", "args": ["https://host/\"q\"", "/* value */"]},
    "transnap": {"command": "/Old/transnap-mcp", "args": []}
  }
}
''';
    config.writeAsStringSync(original);
    final backup = File('${config.path}.bak');
    const other = {
      'command': r'a"/*literal*/\x',
      'args': ['https://host/"q"', '/* value */'],
    };

    expect(await mcp.detect(target), McpInstallState.pathChanged);
    await mcp.install(target);
    expect(await mcp.detect(target), McpInstallState.installed);
    expect(backup.readAsStringSync(), original);
    final installed = config.readAsStringSync();
    expect(jsonDecode(installed), {
      'theme': 'https://example.invalid/theme',
      'mcpServers': {
        'other': other,
        'transnap': {'command': helper, 'args': <Object?>[]},
      },
    });

    await mcp.remove(target);
    expect(await mcp.detect(target), McpInstallState.notInstalled);
    expect(backup.readAsStringSync(), installed);
    expect(jsonDecode(config.readAsStringSync()), {
      'theme': 'https://example.invalid/theme',
      'mcpServers': {'other': other},
    });
  });

  test('DeepSeek Harness：CLI 或 DSH 目录任一存在即可检测到；仅有 CLI 时可创建配置', () async {
    final directory = Directory('${root.path}/custom-dsh');
    final target = platform('deepseek-harness');
    final quotedHelper =
        "${root.path}/Tran Snap's.app/Contents/MacOS/transnap-mcp";
    File(quotedHelper).createSync(recursive: true);
    final mcp = service(helperPath: quotedHelper, dshHome: directory.path);
    expect(await mcp.detect(target), McpInstallState.missing);

    directory.createSync();
    expect(await mcp.detect(target), McpInstallState.notInstalled);

    directory.deleteSync();
    installCli('dsh');
    expect(await mcp.detect(target), McpInstallState.notInstalled);

    final config = File('${directory.path}/cordis.patch.yml');
    await mcp.install(target);
    expect(await mcp.detect(target), McpInstallState.installed);
    final content = config.readAsStringSync();
    expect(content, contains('- insert:'));
    expect(content, contains('- id: mcp-transnap'));
    expect(content, contains("name: '@deepseek-ai/dsh-mcp-client'"));
    expect(content, contains('serverName: transnap'));
    expect(content, contains('transport: stdio'));
    expect(
      content,
      contains("command: '${quotedHelper.replaceAll("'", "''")}'"),
    );
    expect(content, contains('args: []'));

    await mcp.remove(target);
    expect(await mcp.detect(target), McpInstallState.notInstalled);
    expect(config.readAsStringSync(), '[]\n');
    expect(File('${config.path}.bak').readAsStringSync(), content);
  });

  test('DeepSeek Harness：可替换带注释的空数组，删除最后一项后还原空数组并保留注释', () async {
    final directory = Directory('${root.path}/custom-dsh')..createSync();
    final mcp = service(dshHome: directory.path);
    final target = platform('deepseek-harness');
    final config = File('${directory.path}/cordis.patch.yml')
      ..writeAsStringSync('# 前置注释\n[] # 空数组注释\n# 末尾注释\n');
    const comments = ['# 前置注释', '# 空数组注释', '# 末尾注释'];

    expect(await mcp.detect(target), McpInstallState.notInstalled);
    await mcp.install(target);
    expect(await mcp.detect(target), McpInstallState.installed);
    expect(config.readAsStringSync(), isNot(contains('[] # 空数组注释')));
    for (final comment in comments) {
      expect(config.readAsStringSync(), contains(comment));
    }

    await mcp.remove(target);
    expect(await mcp.detect(target), McpInstallState.notInstalled);
    final content = config.readAsStringSync();
    expect(content.split('\n'), contains('[]'));
    expect(content, isNot(contains('- insert:')));
    for (final comment in comments) {
      expect(content, contains(comment));
    }
  });

  test('DeepSeek Harness：读取有无引号的 YAML id 并解码三种 command 标量', () async {
    final directory = Directory('${root.path}/custom-dsh')..createSync();
    final helperPath =
        "${root.path}/Tran \"Snap\"'s App Folder\\x20/Contents/MacOS/transnap-mcp";
    final mcp = service(helperPath: helperPath, dshHome: directory.path);
    final target = platform('deepseek-harness');
    final config = File('${directory.path}/cordis.patch.yml');

    for (final (id, command) in [
      ('mcp-transnap', helperPath),
      ("'mcp-transnap'", "'${helperPath.replaceAll("'", "''")}'"),
      ('"mcp-transnap"', jsonEncode(helperPath)),
      (
        '"mcp-transnap"',
        jsonEncode(helperPath)
            .replaceFirst(' ', r'\x20')
            .replaceFirst(' ', r'\U00000020')
            .replaceFirst(' ', r'\ '),
      ),
    ]) {
      config.writeAsStringSync('''- insert:
  - id: $id
    name: '@deepseek-ai/dsh-mcp-client'
    config:
      serverName: transnap
      transport: stdio
      command: $command
      args: []
''');
      expect(
        await mcp.detect(target),
        McpInstallState.installed,
        reason: command,
      );
    }
  });

  test('DeepSeek Harness：安装和删除原样保留含 !!js、注释及其他插件的配置', () async {
    final directory = Directory('${root.path}/custom-dsh')..createSync();
    final mcp = service(dshHome: directory.path);
    final target = platform('deepseek-harness');
    const original = '''# 用户配置
- insert:
    - id: other
      name: '@example/other'
      config:
        callback: !!js |
          return "mcp-transnap";
    # 保留原有顺序
    - id: another
      name: '@example/another'
- remove:
    - default-plugin
''';
    final config = File('${directory.path}/cordis.patch.yml')
      ..writeAsStringSync(original);
    final backup = File('${config.path}.bak');
    expect(await mcp.detect(target), McpInstallState.notInstalled);

    await mcp.install(target);
    expect(await mcp.detect(target), McpInstallState.installed);
    expect(backup.readAsStringSync(), original);
    final installed = config.readAsStringSync();
    expect(
      installed,
      contains('        callback: !!js |\n          return "mcp-transnap";'),
    );
    expect(installed, contains('    # 保留原有顺序\n    - id: another'));
    expect(installed, contains('- remove:\n    - default-plugin\n'));

    await mcp.remove(target);
    expect(await mcp.detect(target), McpInstallState.notInstalled);
    expect(config.readAsStringSync(), original);
    expect(backup.readAsStringSync(), installed);
  });

  test('DeepSeek Harness：helper 变化后在原位重装，重复重装及删除保留其余配置', () async {
    final directory = Directory('${root.path}/custom-dsh')..createSync();
    final mcp = service(dshHome: directory.path);
    final target = platform('deepseek-harness');
    const before = '''# 用户配置
- insert:
    - id: first
      name: '@example/first'
      config:
        callback: !!js |
          return "first";
''';
    const stale = '''    - id: "mcp-transnap"
      name: '@deepseek-ai/dsh-mcp-client'
      config:
        serverName: transnap
        transport: stdio
        command: '/Old/transnap-mcp'
        args: []
''';
    const after = '''    # 下一个插件
    - id: last
      name: '@example/last'
- remove:
    - default-plugin
''';
    final config = File('${directory.path}/cordis.patch.yml')
      ..writeAsStringSync('$before$stale$after');

    expect(await mcp.detect(target), McpInstallState.pathChanged);
    await mcp.install(target);
    expect(await mcp.detect(target), McpInstallState.installed);
    final updated = config.readAsStringSync();
    expect(updated, startsWith(before));
    expect(updated, endsWith(after));
    expect(updated, contains("command: '$helper'"));
    expect(updated, isNot(contains('/Old/transnap-mcp')));

    await mcp.install(target);
    expect(config.readAsStringSync(), updated);

    await mcp.remove(target);
    expect(await mcp.detect(target), McpInstallState.notInstalled);
    expect(config.readAsStringSync(), '$before$after');
  });

  test('DeepSeek Harness：删除 TranSnap 后清理空 insert 并保留其他操作', () async {
    final directory = Directory('${root.path}/custom-dsh')..createSync();
    final mcp = service(dshHome: directory.path);
    final target = platform('deepseek-harness');
    const remaining = '''- remove:
    - default-plugin
''';
    final config = File('${directory.path}/cordis.patch.yml')
      ..writeAsStringSync('''- insert:
    - id: mcp-transnap
      name: '@deepseek-ai/dsh-mcp-client'
      config:
        serverName: transnap
        transport: stdio
        command: '$helper'
        args: []
$remaining''');

    expect(await mcp.detect(target), McpInstallState.installed);
    await mcp.remove(target);
    expect(await mcp.detect(target), McpInstallState.notInstalled);
    expect(config.readAsStringSync(), remaining);
  });

  test('安装前清除 helper 的 com.apple.quarantine；属性不存在时安装照常成功', () async {
    Process.runSync('/usr/bin/xattr', [
      '-w',
      'com.apple.quarantine',
      '0081;00000000;Safari;',
      helper,
    ]);
    installCli('grok');
    final mcp = service();
    await mcp.install(platform('grok'));
    final remaining = Process.runSync('/usr/bin/xattr', [
      '-p',
      'com.apple.quarantine',
      helper,
    ]);
    expect(remaining.exitCode, isNot(0));

    await mcp.install(platform('grok'));
    expect(await mcp.detect(platform('grok')), McpInstallState.installed);
  });
}
