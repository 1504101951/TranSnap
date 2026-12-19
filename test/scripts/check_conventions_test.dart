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
}
