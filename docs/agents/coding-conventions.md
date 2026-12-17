# 代码约定

Source-Spec: #1。Codex-Thread: 01a0a9f5-d737-7871-a14f-c80c1fb51332。

改 Dart / Swift 生产代码时遵守本节。测试里指向真实通道或方法的字面量同样引用常量；仅测试夹具使用的通道名（如 `test/screenshot-pin`）可就地书写。

## 常量

跨模块复用的字面量只定义一次：

- Dart：`lib/src/common/constants/`
- Swift：`macos/Runner/Common/Constants.swift`
- Windows C++：`windows/runner/protocol.h`

必须进常量的内容：

- 平台通道名（`transnap/...`）
- 平台方法名（`invokeMethod` / `case` 分支）
- UserDefaults 键
- 引擎入口名（`settingsMain`、`screenshotMain` 等）
- 平台视图类型名
- 错误码（`FlutterError(code:)`）
- 状态机枚举（截图工具、标注种类、翻译阶段）
- 跨引擎外观模式和通知名称；UI 尺寸复用 `GlassMetrics`，数值以 Spec #1 与 UI 规则为准

调用处引用常量，不在业务文件里再写同一字符串。Dart 与 Swift 各自一份常量文件，字面量必须一致，不在两端各写一份散落的通道名或方法名。每端只定义本端代码（含测试）实际使用的协议值；只由另一端发出或处理的值不在本端定义。只在 Dart 引擎之间收发的方法名放 `DartEngineMethodNames`，原生导出给 Dart FFI 的符号名放 `NativeSymbols`，其余平台方法名与通道名放 `MethodNames`、`ChannelNames`。

单处私有、不会被第二处引用的文案可以留在该模块内。

## 截图工具栏功能

可拼接的截图功能登记在 `ScreenshotActions.composable`。新增功能时必须在登记处声明 `hostsChildren`：点击后停留在该功能上的工具为 `true`，可以作为父级；点击即执行或展开自己目标选择的动作为 `false`。工具属性和依附于某个功能的内容不登记。规则见架构规格 #68。

## 工具函数

被两处及以上使用、且不属于单一模块私有职责的方法放在：

- Dart：`lib/src/common/utils/`
- Swift：`macos/Runner/Common/Utils.swift`

## 颜色

`lib/` 中全部由字面量构成的颜色（`Color(0x…)`、`Color.fromARGB`、`Color.fromRGBO`）只写在 `lib/src/common/constants/style/`；由变量或解析结果构造的颜色不受此限。

## 约定检查

`dart run scripts/check_conventions.dart` 在仓库根目录运行，有违规时逐条输出 `路径:行号: 规则: 说明` 并以 1 退出：

- 注释与警告压制：Dart、Swift、C++ 按词法区分字符串与注释；`.sh`、`.ps1`、`.py`、`.iss` 只检查整行注释与 PowerShell `<# #>` 块，行尾注释不在检查范围内。
- 协议常量：Swift `Constants.swift` 与 C++ `protocol.h` 中的协议名必须在 Dart 协议常量中存在；`MethodNames`、`ChannelNames` 的每个值必须由 Swift 或 C++ 定义。
- 颜色：见上节。
- 依赖方向：`common` 不依赖其他模块；`platform`、`capture`、`screenshot`、`history` 只依赖 `common`；`translation` 只依赖 `common`、`platform`、`history`；`speech` 只依赖 `common`、`platform`、`history`、`translation`；`settings` 不依赖 `tutorial`；`liquid_glass_widgets` 只从公开入口导入。
