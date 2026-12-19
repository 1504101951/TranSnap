import 'package:flutter_test/flutter_test.dart';

import '../../scripts/check_conventions.dart';

void main() {
  test('Dart 的 URL、原始串和三引号字符串保留注释符号', () {
    final source = [
      """const url = 'https://example.org';""",
      r'''const path = r"C:\tools\//assets";''',
      "const lines = r'''",
      '/* content */ // content',
      "''';",
      'const text = """',
      '// content',
      '"""; // remove',
    ].join('\r\n');
    expect(checkSources([('test.dart', source)]), [
      'test.dart:8: 禁止注释: 移除代码注释',
    ]);
  });

  test('Dart 插值递归识别映射、嵌套同引号字符串和表达式内的注释', () {
    final source = [
      r"""final value = "${f({"url": "${g("https://host")}"},""",
      r'''/* inside */ "more // text")}"; // outside''',
    ].join('\n');
    expect(checkSources([('test.dart', source)]), [
      'test.dart:2: 禁止注释: 移除代码注释',
      'test.dart:2: 禁止注释: 移除代码注释',
    ]);
  });

  test('Swift 原始多行串按井号数终止，插值内继续识别字符串及注释', () {
    final source = [
      'let simple = #"// /*"#',
      'let raw = ##"""',
      r'"""# // literal \#(literal)',
      r'\##(f("https://host", (1 /* inside */)))',
      '"""##',
      r'let normal = "\(f("//"))" // outside',
      '/* outer /* nested */',
      'still comment */ // last',
    ].join('\n');
    expect(checkSources([('file.swift', source)]), [
      for (final line in [4, 6, 7, 8]) 'file.swift:$line: 禁止注释: 移除代码注释',
    ]);
  });

  test('C++ 自定义分隔符原始串、多行内容、字符与转义引号不产生注释', () {
    final source = [
      'auto text = u8R"sql(/* 1 */',
      '")" // 2',
      ')sql";',
      r'''auto quote = '\''; auto url = "\"https://host"; /* first''',
      'last */ // second',
      "int width = 1'000; // third",
    ].join('\n');
    expect(checkSources([('file.cpp', source)]), [
      for (final line in [4, 5, 6]) 'file.cpp:$line: 禁止注释: 移除代码注释',
    ]);
  });

  test('六种压制指令按源码行报告，字符串中的示例通过', () {
    expect(
      checkSources([
        (
          'file.dart',
          '"// ignore: example";\n// ignore: example\n// ignore_for_file: example',
        ),
        (
          'file.swift',
          '"@preconcurrency"\n@preconcurrency import A\nnonisolated ( unsafe ) var x = 0',
        ),
        (
          'file.h',
          '"#pragma warning"\n# pragma warning(disable: 123)\n#pragma clang diagnostic ignored "-Wexample"',
        ),
      ]),
      [
        'file.dart:2: 禁止压制警告: Dart 分析器忽略指令',
        'file.dart:3: 禁止压制警告: Dart 分析器忽略指令',
        'file.swift:2: 禁止压制警告: @preconcurrency',
        'file.swift:3: 禁止压制警告: nonisolated ( unsafe )',
        'file.h:2: 禁止压制警告: # pragma warning',
        'file.h:3: 禁止压制警告: #pragma clang diagnostic ignored',
      ],
    );
  });

  test('脚本保留首行 shebang、PowerShell 版本要求与 Inno 指令', () {
    expect(
      checkSources([
        ('file.sh', '#!/bin/sh\necho a # ok\n  # remove'),
        ('file.py', '#!/usr/bin/python\n#! later'),
        (
          'file.ps1',
          '#Requires -Version 7\n1 <# words\n# text\n#> + 1\n  # line',
        ),
        ('file.iss', '#if VER\n#endif\n ; line'),
      ]),
      [
        'file.sh:3: 禁止注释: 移除整行注释',
        'file.py:2: 禁止注释: 移除整行注释',
        'file.ps1:2: 禁止注释: 移除 PowerShell 块注释',
        'file.ps1:5: 禁止注释: 移除整行注释',
        'file.iss:3: 禁止注释: 移除整行注释',
      ],
    );
  });

  test('样式常量目录外的全字面量颜色报告，含变量的颜色构造通过', () {
    final source = [
      'const a = Color(0xFF112233);',
      'final b = Color.fromARGB(255, 1, 2, 3);',
      'final c = Color.fromRGBO(1, 2, 3, 0.5);',
      'final d = Color(0xFF000000 | value);',
      'final e = Color.fromARGB(alpha, 1, 2, 3);',
    ].join('\n');
    expect(checkSources([('lib/src/screenshot/a.dart', source)]), [
      'lib/src/screenshot/a.dart:1: 颜色字面量: 颜色值移到 lib/src/common/constants/style/',
      'lib/src/screenshot/a.dart:2: 颜色字面量: 颜色值移到 lib/src/common/constants/style/',
      'lib/src/screenshot/a.dart:3: 颜色字面量: 颜色值移到 lib/src/common/constants/style/',
    ]);
    expect(
      checkSources([('lib/src/common/constants/style/a.dart', source)]),
      isEmpty,
    );
  });

  test('相对路径、package 路径和条件导入按来源模块检查', () {
    const file = 'lib/src/common/widgets/a.dart';
    expect(
      checkSources([
        (
          file,
          '''
import '../constants/a.dart'
    if (dart.library.io) '../../settings/a.dart';
import 'package:transnap/src/history/a.dart';
final example = "import '../../settings/a.dart';";
''',
        ),
        ('lib/src/translation/a.dart', "import '../platform/a.dart';"),
      ]),
      [
        '$file:2: 依赖方向: common 不得导入 settings (../../settings/a.dart)',
        '$file:3: 依赖方向: common 不得导入 history (package:transnap/src/history/a.dart)',
      ],
    );
  });

  test('协议按字符串值比对，原生两端取并集，负载值不能充当方法定义', () {
    const dart = 'lib/src/common/constants/protocol/method_names.dart';
    const swift = 'macos/Runner/Common/Constants.swift';
    const cpp = 'windows/runner/protocol.h';
    expect(
      checkSources([
        (
          dart,
          '''
class MethodNames {
  static const String a = 'one';
  static const b = 'two';
  static const c = 'unhandled';
}
''',
        ),
        (
          swift,
          'enum AppConstants {\nstatic let aMethod: String = "one"\nstatic let bEvent = "unknown"\n}',
        ),
        (
          'macos/Runner/Bridge.swift',
          'use(AppConstants.aMethod, AppConstants.bEvent)',
        ),
        (
          'windows/runner/bridge.cpp',
          'Use(protocol::kA, protocol::kOther, protocol::kKey);',
        ),
        (
          cpp,
          '''
namespace protocol {
inline constexpr char kA[] = "two";
inline constexpr char kOther[] = "orphan";
inline namespace values {
inline constexpr char kKey[] = "unhandled";
}
}
''',
        ),
      ]),
      [
        '$swift:3: 协议常量: Dart 缺少 unknown',
        '$cpp:3: 协议常量: Dart 缺少 orphan',
        '$dart:4: 协议常量: Swift 和 C++ 均缺少 unhandled',
      ],
    );
  });

  test('图标拒绝两套系统图标，允许 Lucide 和文案中的示例', () {
    const file = 'lib/src/history/list.dart';
    expect(
      checkSources([
        (
          file,
          "Icons . add;\nCupertinoIcons.home;\nLucideIcons.x; 'Icons.edit';",
        ),
        (file, r'"${Icons.add.codePoint}"'),
      ]),
      [
        '$file:1: 图标: 使用 LucideIcons 替代 Icons',
        '$file:2: 图标: 使用 LucideIcons 替代 CupertinoIcons',
        '$file:1: 图标: 使用 LucideIcons 替代 Icons',
      ],
    );
  });

  test('六种弹窗入口只允许在公共组件目录中使用', () {
    const file = 'lib/src/settings/test.dart';
    const dialogs = [
      'showDialog',
      'showGeneralDialog',
      'showCupertinoDialog',
      'AlertDialog',
      'CupertinoAlertDialog',
      'SimpleDialog',
    ];
    final source = dialogs.map((name) => '$name();').join('\n');
    expect(
      checkSources([
        (file, source),
        ('lib/src/common/widgets/dialog.dart', source),
        (file, "NativeGlassDialog.show(); 'AlertDialog';"),
      ]),
      [
        for (final (i, name) in dialogs.indexed)
          '$file:${i + 1}: 弹窗入口: $name 只允许在 lib/src/common/widgets/ 使用',
      ],
    );
  });

  test('汉字范围覆盖实际码位、正则转义和十六进制扩展区，普通中文及公共工具通过', () {
    const file = 'lib/main.dart';
    const values = [
      "'[一-鿿]'",
      "'㐀'",
      r"'\u4E00'",
      r"r'\u{20000}'",
      r"r'\u{30000}'",
      '0x4E00',
      '0x9fff',
      '0X3400',
      '0x20000',
      '0x31_350',
      r"r'\u{2FA1F}'",
      r"r'\u{323AF}'",
    ];
    final source = values.join(';\n');
    expect(
      checkSources([
        (file, source),
        ('lib/src/common/utils/a.dart', source),
        (file, "'第一次'; '第一行'; 0xFF004E00; 0x3ffff; 0x2ffff;"),
      ]),
      [
        for (var i = 1; i <= values.length; i++)
          '$file:$i: 汉字范围: 汉字码位范围移到 lib/src/common/utils/',
      ],
    );
  });

  test('教程允许入口和目录内互相导入，其他模块的相对、包名和条件导入默认违规', () {
    const sources = [
      ('lib/main.dart', "import 'src/tutorial/a.dart';"),
      ('lib/src/tutorial/a.dart', "import 'b.dart';"),
      (
        'lib/src/tutorial/b.dart',
        "import 'package:transnap/src/tutorial/a.dart';",
      ),
      ('lib/src/settings/a.dart', "import '../tutorial/a.dart';"),
      (
        'lib/other.dart',
        "import 'a.dart' if (dart.library.io) 'package:transnap/src/tutorial/b.dart';",
      ),
    ];
    expect(checkSources(sources), [
      'lib/src/settings/a.dart:1: 教程隔离: 只有 lib/main.dart 可以从教程目录外导入 ../tutorial/a.dart',
      'lib/other.dart:1: 教程隔离: 只有 lib/main.dart 可以从教程目录外导入 package:transnap/src/tutorial/b.dart',
    ]);
  });

  test('偏好存储仅放行 AppPreferences 定义文件和测试宿主，忽略字符串内容', () {
    const file = 'macos/Runner/Bridge.swift';
    const source =
        'UserDefaults.standard\nUserDefaults(\n suiteName: key)\n"UserDefaults.standard"';
    expect(
      checkSources([
        (file, source),
        (
          'macos/Runner/Common/Utils.swift',
          'enum AppPreferences {\n$source\n}',
        ),
        ('macos/RunnerTests/Bridge.swift', source),
        (file, 'AppPreferences.store'),
      ]),
      [
        for (final i in [1, 2])
          '$file:$i: 偏好存储: 通过 AppPreferences 访问 UserDefaults',
      ],
    );
  });

  test('协议字面量从方法、通道、偏好映射和错误码取值，文件顺序不影响结果', () {
    const file = 'lib/src/example.dart';
    const protocol = 'lib/src/common/constants/protocol';
    expect(
      checkSources([
        (
          file,
          """'first';
"second";
'third';
'fourth';
'fifth';
'sixth';
'prefix-first'; MethodNames.a; 'other';""",
        ),
        (
          '$protocol/sample.dart',
          """
class MethodNames { static const a = 'first'; }
class DartEngineMethodNames { static const b = 'second'; }
class ChannelNames { static const c = 'third'; }
class PreferenceKeys { static const d = 'fourth'; static const prompts = {mode: 'fifth'}; }
class ErrorCodes { static const f = 'sixth'; String describe() => 'other'; }
class NativeSymbols { static const g = 'other'; }
""",
        ),
        (
          'macos/Runner/Common/Constants.swift',
          'let aMethod = "first"\nlet bChannel = "third"',
        ),
        ('macos/Runner/Bridge.swift', 'call(aMethod, bChannel)'),
        ('test/a.dart', "'first';"),
      ]),
      [
        for (final (i, value) in [
          'first',
          'second',
          'third',
          'fourth',
          'fifth',
          'sixth',
        ].indexed)
          '$file:${i + 1}: 协议字面量: 引用协议常量 $value',
      ],
    );
  });

  test('平台判断只在三个目录生效，传递平台值与读取环境不受限制', () {
    const file = 'lib/src/settings/view.dart';
    const source = '''
if (io.Platform.isWindows) run();
final name = Platform.operatingSystem;
if (defaultTargetPlatform != TargetPlatform.macOS) run();
if (TargetPlatform.linux == defaultTargetPlatform) run();
if (TargetPlatform.linux == foundation.defaultTargetPlatform) run();
if ((defaultTargetPlatform) == TargetPlatform.windows) run();
switch (foundation.defaultTargetPlatform) {}
if (defaultTargetPlatform case TargetPlatform.linux) run();
ThemeData(platform: TargetPlatform.macOS);
final value = defaultTargetPlatform;
Platform.environment['HOME'];
"Platform.isLinux";
''';
    expect(
      checkSources([
        (file, source),
        for (final path in [
          'common/constants',
          'common/preferences',
          'platform',
        ])
          ('lib/src/$path/behavior.dart', source),
        ('test/a.dart', source),
      ]),
      [
        for (var line = 1; line <= 8; line++)
          '$file:$line: 平台判断: 移到 common/constants、common/preferences 或 platform，按行为命名',
      ],
    );
  });

  test('翻译网络请求可接收客户端，只允许 translation_http 创建', () {
    const file = 'lib/src/translation/providers/other.dart';
    const source = '''
HttpClient make() => io.HttpClient();
final create = HttpClient.new;
void run(HttpClient client) {}
final label = "HttpClient()";
''';
    expect(
      checkSources([
        (file, source),
        ('lib/src/translation/providers/translation_http.dart', source),
        ('lib/src/platform/download.dart', source),
      ]),
      [
        for (final line in [1, 2])
          '$file:$line: 翻译网络客户端: 通过 providers/translation_http.dart 创建 HttpClient',
      ],
    );
  });

  test('只有定义 DockPresence 的文件能设置 Dock 显示状态，测试宿主除外', () {
    const file = 'macos/Runner/Window.swift';
    const call = 'NSApp.setActivationPolicy(.regular)';
    expect(
      checkSources([
        (file, 'DockPresence.update()\n$call\n"$call"'),
        ('macos/Runner/Common/Utils.swift', 'enum DockPresence { $call }'),
        ('macos/RunnerTests/Window.swift', call),
      ]),
      ['$file:2: Dock 显示状态: 通过 DockPresence 设置激活策略'],
    );
  });

  test('历史分页识别 SQL 的 OFFSET 和分段字符串，允许游标、普通文案和字段名', () {
    const file = 'lib/src/history/query.dart';
    expect(
      checkSources([
        (
          file,
          """
db.select('SELECT id FROM history LIMIT 10 offset 3');
db.select('select * from history '
  'LIMIT ? OFFSET ?');
db.select('SELECT time_offset FROM history WHERE id < ? LIMIT 10');
const label = 'offset';
final offset = Offset.zero;
const tail = 'OFFSET ?';
db.select("SELECT id FROM history WHERE name = 'offset'");
""",
        ),
        ('test/query.dart', "'SELECT * FROM history LIMIT 1 OFFSET 1'"),
      ]),
      [
        for (final line in [1, 3, 7]) '$file:$line: 历史分页: 用游标查询代替 SQL OFFSET',
      ],
    );
  });

  test('Windows 禁用手动分配和释放，允许删除声明、智能指针与测试代码', () {
    const file = 'windows/runner/window.cpp';
    const source = '''
auto a = new Window();
delete a;
auto b = new int[2];
delete[] b;
Window(const Window&) = delete;
auto owned = std::make_unique<Window>();
auto text = "new Window()";
#include <new>
''';
    expect(
      checkSources([(file, source), ('windows/test/window.cpp', source)]),
      [
        for (final line in [1, 2, 3, 4]) '$file:$line: 手动内存管理: 使用自动对象或智能指针',
      ],
    );
  });

  test('Swift、教程和 C++ 入口只匹配 main.dart 内标注的函数', () {
    const swift = 'macos/Runner/Window.swift';
    const tutorial = 'macos/Runner/Tutorial/Coordinator.swift';
    const cpp = 'windows/runner/window.h';
    expect(
      checkSources([
        (
          swift,
          'static let aEntrypoint: String = "okMain"\nstatic let bEntrypoint = "plainMain"',
        ),
        (
          tutorial,
          'enum Tutorial { static let entrypoint = "tutorialMain"\nfunc show() { let extraEntrypoint = "otherMain" } }',
        ),
        (
          cpp,
          'constexpr char kEntrypoint[] = "okMain";\ninline constexpr char kOtherEntrypoint[] = "absent";',
        ),
        ('lib/other.dart', "@pragma('vm:entry-point') void tutorialMain() {}"),
        (
          'lib/main.dart',
          """
@pragma('vm:entry-point')
Future<void> okMain() async {}
void plainMain() {}
@pragma('other') void absent() {}
""",
        ),
      ]),
      [
        '$swift:2: 窗口入口: 在 lib/main.dart 为 plainMain 函数标注 vm:entry-point',
        '$tutorial:1: 窗口入口: 在 lib/main.dart 为 tutorialMain 函数标注 vm:entry-point',
        '$tutorial:2: 窗口入口: 在 lib/main.dart 为 otherMain 函数标注 vm:entry-point',
        '$cpp:2: 窗口入口: 在 lib/main.dart 为 absent 函数标注 vm:entry-point',
      ],
    );
  });

  test('界面、网络、系统能力与依赖的限制各自指出违规行，合规写法不报', () {
    const style = 'lib/src/common/constants/style/app_colors.dart';
    final cases = <(String, String, String?)>[
      ('lib/src/a.dart', 'f(Colors.red);', '颜色字面量'),
      ('lib/src/a.dart', 'f(Colors.white, Colors.transparent);', null),
      ('lib/src/a.dart', 'TextStyle(fontSize: 13);', '字号字面量'),
      ('lib/src/a.dart', 'TextStyle(fontSize: GlassMetrics.bodyFont);', null),
      (style, 'TextStyle(fontSize: 13);', null),
      ('lib/src/a.dart', 'HttpServer.bind(a, 0);', '网络监听'),
      ('macos/Runner/A.swift', 'NWListener(using: .tcp)', '网络监听'),
      ('windows/runner/a.cpp', 'WSAStartup(1, &data);', '网络监听'),
      ('lib/src/a.dart', 'DynamicLibrary.open(path);', '系统接口'),
      ('lib/src/x/a_session.dart', 'final f = FocusNode();', '界面控制器'),
      ('lib/src/x/a_page.dart', 'final f = FocusNode();', null),
      ('lib/src/history/a.dart', 'Timer.periodic(d, f);', '历史刷新'),
      ('lib/src/history/a.dart', 'Timer(d, f);', null),
      (
        'macos/Runner/A.swift',
        'CGEvent(scrollWheelEvent2Source: nil)',
        '合成滚轮',
      ),
      (
        'macos/Runner/MCP/A.swift',
        'CGEvent(scrollWheelEvent2Source: nil)',
        null,
      ),
      ('windows/runner/a.cpp', 'Mouse(MOUSEEVENTF_WHEEL);', '合成滚轮'),
      ('windows/runner/mcp_foreground.cpp', 'Mouse(MOUSEEVENTF_WHEEL);', null),
      ('windows/runner/a.cpp', 'try { f(); } catch (...) {}', '空异常处理'),
      ('windows/runner/a.cpp', 'try { f(); } catch (...) { g(); }', null),
      ('macos/Runner/A.swift', 'do { f() } catch {}', '空异常处理'),
      (
        'macos/Runner/A.swift',
        'do { f() } catch is CancellationError {}',
        null,
      ),
      (
        'macos/Runner/A.swift',
        'class WindowGlass { func f() { view.tintColor = c } }',
        '窗口染色',
      ),
      (
        'macos/Runner/A.swift',
        'class NativeGlassView { func f() { tintColor = c } }',
        null,
      ),
      ('macos/Runner/A.swift', 'open("https://example.org")', '网址字面量'),
      (
        'macos/Runner/A.swift',
        'post(Notification.Name("changed"))',
        '通知名称',
      ),
      (
        'macos/Runner/A.swift',
        'post(NSNotification.Name(rawValue: "changed"))',
        '通知名称',
      ),
      ('pubspec.yaml', 'dependencies:\n  isar: ^1.0.0\n', '新增依赖'),
      (
        'pubspec.yaml',
        'dependencies:\n  flutter:\n    sdk: flutter\n  motor: ^1.1.0\ndev_dependencies:\n  other: 1.0.0\n',
        null,
      ),
      (
        'pubspec.yaml',
        'flutter:\n  shaders:\n    - shaders/extra.frag\n',
        '新增依赖',
      ),
      (
        'macos/Runner.xcodeproj/project.pbxproj',
        'repositoryURL = "https://example.org/Kit.git";',
        '新增依赖',
      ),
      ('test/missing/a_test.dart', 'final a = 1;', '测试目录'),
      ('test/support/a.dart', 'final a = 1;', null),
    ];
    for (final (path, source, rule) in cases) {
      final issues = checkSources([(path, source)]).toList();
      expect(
        issues.map((issue) => issue.split(': ')[1]),
        rule == null ? isEmpty : [rule],
        reason: '$path: $source',
      );
    }
  });

  test('测试目录与任意层级的模块目录对应', () {
    expect(
      checkSources([
        ('lib/src/a/b/page.dart', 'final a = 1;'),
        ('test/a/page_test.dart', 'final a = 1;'),
        ('test/a/b/page_test.dart', 'final a = 1;'),
        ('test/a/c/page_test.dart', 'final a = 1;'),
      ]),
      ['test/a/c/page_test.dart:1: 测试目录: lib/src/a/c 不存在，测试目录与模块对应'],
    );
  });

  test('三端共用的数值按数值比较，不同写法相等，取值不同才报错', () {
    const dart = 'lib/src/common/constants/style/appearance_modes.dart';
    const swift = 'macos/Runner/Common/Constants.swift';
    const cpp = 'windows/runner/protocol.h';
    expect(
      checkSources([
        (dart, 'class A { static const windowFade = 0.55; }'),
        (
          swift,
          'enum AppConstants { static let windowFade: Double = 0.56\nstatic let speechRate = 16_000.0 }',
        ),
        (
          cpp,
          "namespace protocol { inline constexpr int kSpeechRate = 16'000; }",
        ),
        ('macos/Runner/A.swift', 'use(windowFade, speechRate)'),
        ('windows/runner/a.cpp', 'Use(kSpeechRate);'),
      ]),
      ['$swift:1: 三端取值: windowFade 与 $dart:1 的 0.55 保持一致'],
    );
  });

  test('平台视图值只接受 PlatformViewTypes 中的登记', () {
    const file = 'macos/Runner/View.swift';
    expect(
      checkSources([
        (
          file,
          'static let glassViewType = "native"\nstatic let otherViewType: String = "other"',
        ),
        (
          'lib/src/common/constants/protocol/platform_view_types.dart',
          "class Other { static const value = 'other'; }\nclass PlatformViewTypes { static const glass = 'native'; }",
        ),
      ]),
      ['$file:2: 平台视图名: 在 PlatformViewTypes 登记 other'],
    );
  });

  test('只认本端代码或测试中的标识符引用，支持同文件引用和插值', () {
    const swift = 'macos/Runner/Common/Constants.swift';
    const cpp = 'windows/runner/protocol.h';
    expect(
      checkSources([
        ('windows/test/view.cpp', 'Use(protocol::kActive, orphan); "kUnused";'),
        (
          swift,
          r'''
enum AppConstants {
  static let orphan = "value"
  static let count = 1
  static let name = "name"
  static func show() { print(count) }
}
''',
        ),
        (
          cpp,
          'namespace protocol { inline namespace values {\ninline constexpr int kActive = 1;\ninline constexpr char kUnused[] = "value";\n} }',
        ),
        (
          'macos/RunnerTests/View.swift',
          r'print("\(AppConstants.name) orphan", kUnused)',
        ),
        ('tool/demo/Test.swift', 'print(AppConstants.orphan)'),
      ]),
      [
        '$swift:2: 无用协议常量: 删除 orphan 或在本端引用它',
        '$cpp:3: 无用协议常量: 删除 kUnused 或在本端引用它',
      ],
    );
  });
}
