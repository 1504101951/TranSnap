# 代码约定

## 模块边界

1. 支持 macOS 26 及以上、Windows 10 2004 及以上。Flutter/Dart 负责界面、翻译流程、Provider、设置和 SQLite 历史。Swift 负责辅助功能、系统事件、原生窗口、钥匙串与原生材料。未经授权不增加旧系统兼容分支。
2. [系统架构](../architecture.md)说明当前实现，功能与样式按对应规格执行。
3. `lib/src/` 按职责分为公共代码 `common`、平台通道与设置接口 `platform`、翻译 `translation`、录制与长截图 `capture`、截图 `screenshot`、历史记录 `history`、设置 `settings`、语音 `speech`、本地助手 `mcp` 和教程 `tutorial`。依赖方向见[约定检查](#约定检查)。
4. `common` 包含 `constants`、`fonts`、`ports`、`preferences`、`utils` 与 `widgets`。常量按 `protocol`、`style`、`screenshot`、`translation` 分组，`live_region` 归翻译。公共组件按 `glass`、`feedback`、`motion`、`icon`、`window`、`dictionary`、`color`、`recognition` 分组。
5. `translation` 按 `selection`、`overlay`、`engine`、`language`、`providers`、`live`、`document` 组织，术语数据与设置编辑器分开。`screenshot` 下分 `editor`、`drawing`、`toolbar`、`stickers`、`recognition`、`recording`、`session`。`history` 下分 `translation`、`vocabulary`、`screenshot`、`recordings`。`settings` 下分 `general`、`personalization`、`translation`、`screenshot`、`recording`、`speech`、`mcp`。
6. `test/` 与 `lib/src/` 的模块对应。`common` 下仅组件测试细分，`capture`、`screenshot`、`history` 和 `settings` 不细分。
7. `AppSettings` 及共用的术语条目、语言方向、服务配置、绘制样式和偏好、截图工具栏偏好、贴纸条目放在 `common/preferences`。语言识别规则放在 `common/utils/language_detection.dart`。译文卡片和生词本共用的释义组件放在 `common/widgets/dictionary`。

## 状态与界面

1. `native_glass.dart`、`app_motion.dart` 按组件职责拆成同一库的 `part`，保留入口和公开 API。`settings_app.dart` 负责页面状态、加载与保存，子页界面放在 `settings/<模块>/` 的 `part` 文件中。扩展通过所属 `State` 的方法修改界面状态，不直接调用 `setState`。
2. 截图编辑器（`ScreenshotSession`）、历史记录、设置、录制与长截图结果窗口、媒体采集服务和截图工具栏网格操作各由一个编排器集中持有私有状态，界面只读并发送事件。编排器管理计时器、异步请求、请求编号或截图编号校验与原生通道。直接使用 `MethodChannel`，不另设包装层。
3. 编排器按读取状态、调用工具、写回结果、执行通道调用、通知界面的顺序处理事件。分支只负责分派和状态写回。几何、命中、参数构造、时长等规则用无状态纯函数实现，输入状态与事件参数，返回新状态、几何或通道参数。Dart 使用 `ChangeNotifier` 和 `abstract final class` 静态方法，Swift 使用窗口控制器和无实例 `enum` 静态方法。
4. 界面负责 `TextEditingController`、`FocusNode`、`GlobalKey` 和动画控制器的生命周期。编排器读写文本时接收界面传入的 `TextEditingController`，通过构造时传入的回调聚焦、开关对话框或驱动动画。业务状态不由界面的 `setState` 修改。截图工具栏编辑器接收设置窗口的值，经 `onChanged` 交回改动，自行管理编辑草稿、校验提示和选中项。

## 常量

测试涉及真实通道和方法时也引用常量。测试专用通道名可就地书写。协议一致性与字面量检查见[约定检查](#约定检查)。

跨模块复用的字面量在各端的常量目录或文件中只定义一次。

- Dart 使用 `lib/src/common/constants/`
- Swift 使用 `macos/Runner/Common/Constants.swift`
- Windows C++ 使用 `windows/runner/protocol.h`

以下内容统一定义为常量或枚举。

- 平台通道名（`transnap/...`）
- 平台方法名（`invokeMethod` / `case` 分支）
- UserDefaults 键
- 引擎入口名（`settingsMain`、`screenshotMain` 等）
- 平台视图类型名
- 错误码（`FlutterError(code:)`）
- 状态机枚举（截图工具、标注种类、翻译阶段）
- 跨引擎外观模式和通知名称。UI 尺寸复用 `GlassMetrics`，数值按界面规格执行

每端只定义本端代码（含测试）实际使用的协议值。只在 Dart 引擎之间收发的方法名放 `DartEngineMethodNames`，原生导出给 Dart FFI 的符号名放 `NativeSymbols`，其余平台方法名与通道名放 `MethodNames`、`ChannelNames`。

单处私有、不会被第二处引用的文案可以留在该模块内。

## 截图编辑与工具栏

1. 复制、保存与贴图共用同一渲染结果。控制点与工具栏不进入像素。异步采集和导出按 `captureId` 与编辑版本隔离，丢弃迟到结果。
2. macOS 冻结画面和导入图片通过进程内共享缓冲区交给 Flutter，保留原分辨率、BGRA 像素、行跨度、外观和编辑行为。通道只传标识和元数据，不序列化整帧、不写临时图片。取消、替换和关闭使旧标识失效，已取得的引用独立持有至交接完成。
3. 复用 `EditDocument` 的编辑历史与 `Listenable` 通知。手势策略和流程状态机保持各自职责，颜色与线宽无需新增工具继承层或逐工具策略类。

可拼接的截图功能登记在 `ScreenshotActions.composable`。新增功能时必须在登记处声明 `hostsChildren`。点击后停留在该功能上的工具为 `true`，可以作为父级。点击即执行或展开自己目标选择的动作为 `false`。工具属性和依附于某个功能的内容不登记。

## 工具函数

被两处及以上使用且不属于单一模块私有职责的方法集中在公共工具中。

- Dart 使用 `lib/src/common/utils/`
- Swift 使用 `macos/Runner/Common/Utils.swift`

## 约定检查

在仓库根目录执行 `dart run scripts/check_conventions.dart`。通过时无输出，违规时逐条输出 `路径:行号: 规则: 说明` 并以 1 退出。

1. 注释与警告压制按词法区分 Dart、Swift、C++ 字符串与注释。`.sh`、`.ps1`、`.py`、`.iss` 检查整行注释及 PowerShell 块注释，保留首行 shebang 与 PowerShell `#Requires`。
2. Swift `Constants.swift` 与 C++ `protocol.h` 的协议名须在 Dart 协议常量中存在。`MethodNames`、`ChannelNames` 每个值须由 Swift 或 C++ 定义。
3. `lib/` 中的全字面量颜色构造只写在 `lib/src/common/constants/style/`，变量与解析结果除外。
4. `common` 不依赖业务模块。`platform`、`capture`、`screenshot`、`history` 只依赖 `common`。`translation` 可依赖 `common`、`platform`、`history`，`speech` 还可依赖 `translation`。
5. `lib/` 使用 Lucide 图标，禁止 `Icons.` 和 `CupertinoIcons.`。
6. `lib/` 只在 `lib/src/common/widgets/` 使用 `showDialog`、`showCupertinoDialog`、`showGeneralDialog`、`AlertDialog`、`CupertinoAlertDialog` 和 `SimpleDialog`。业务弹窗使用 `NativeGlassDialog.show` 或 `confirm`。
7. `lib/` 中汉字范围的码位字符、Unicode 转义和十六进制整数只写在 `lib/src/common/utils/`，调用方复用 `Han`。
8. `lib/src/tutorial/` 内部可以互相导入。目录外只有 `lib/main.dart` 可以导入该目录。
9. `macos/Runner/` 中 `UserDefaults.standard` 和 `UserDefaults(suiteName:` 只允许出现在定义 `AppPreferences` 的文件中，范围不含 `macos/RunnerTests/`。
10. 从 `lib/src/common/constants/protocol/` 读取偏好键、平台与 Dart 引擎方法名、通道名和错误码的字符串值。`lib/` 其余文件不得重复书写这些字面量。

## 构建与安装

1. macOS 统一使用 `scripts/package-and-install-macos.sh` 构建 Release、签名、验签、生成 `dist/TranSnap.zip` 并安装。CI 复用 `--package-only`，生成 ZIP 和 `dist/SHA256SUMS.txt` 后结束，不停止应用、不清理本机副本、不安装。
2. 在项目级 `Debug.xcconfig` 和 `Release.xcconfig` 用 `EXCLUDED_ARCHS = x86_64` 统一约束应用、MCP 助手和测试目标，不依赖本地 Flutter 全局配置。
3. 先移除 Flutter 产物自带的签名，再用固定身份由内向外签署嵌套库、Framework 与应用。身份不可用时立即失败，不回退到临时签名。深度严格验签通过后才发布 ZIP。
4. 在暂存目录解包并核对签名与 Bundle ID，确认运行状态后再替换 `/Applications/TranSnap.app`。保留旧包以便失败恢复，不删除运行中的应用或用户偏好。
5. 按[会话隔离规范](session.md)核对身份和运行路径后清理生成的应用副本，保留已安装应用和交付 ZIP。Xcode 组件修复独立于安装脚本。
6. 在线安装脚本 `scripts/install.sh` 检查 Apple 芯片和 macOS 26 下限，下载最新 Release 的 ZIP 与 `SHA256SUMS.txt`，校验后解包，核对签名与 Bundle ID。应用运行时先请求正常退出，5 秒内未退出则停止安装。替换固定路径后打开应用。

## 发布与更新

1. `.github/workflows/release.yml` 由推送 `v*` 标签触发。`scripts/verify-release-tag.sh` 核对标签与 `pubspec.yaml` 中去除构建号的版本。Release 标题用版本号，说明取附注标签消息。
2. macOS 从仓库密钥 `MACOS_SIGNING_P12`（Base64 编码）和 `MACOS_SIGNING_P12_PASSWORD` 将证书与私钥导入临时钥匙串。使用 `TranSnap Local Signing` 和上述打包流程，上传 `TranSnap.zip` 与 `SHA256SUMS.txt`。
3. macOS 与 Windows 独立构建、签名、发布。成功的平台上传安装包到版本 Release，必要时创建 Release，并覆盖固定发布 `appcast` 下本平台的 `appcast-macos.xml` 或 `appcast-windows.xml`。失败平台的用户保留上一版。`appcast` 不标记为最新版本。应用按平台从 `https://github.com/1504101951/TranSnap/releases/download/appcast/` 读取清单。
4. 两端共用 EdDSA（Ed25519）密钥，发布流程使用仓库密钥 `SPARKLE_ED_PRIVATE_KEY` 签名。公钥分别置于 macOS 的 `SUPublicEDKey` 和 Windows 的 `EdDSAPub` 资源。
5. Windows 更新包使用 Inno Setup 安装程序，以静默参数安装，完成后启动 TranSnap。

## 测试决策

1. 翻译、语言方向、分段、滑动上下文、历史和 Provider 契约测试放在 Dart。Swift 测试只覆盖平台桥，不引入第三套测试框架。
2. 从标准化请求验证 `TranslationUpdate`、完成、失败、取消和组装后的译文。断言业务输出和状态，不断言内部调用次数。
3. 语言方向覆盖主要语言、非主要语言、无法检测。
4. 分段覆盖 4,000 字符边界、为保留段落延至 6,000 字符、整段后移、按句拆分、超长句硬切、分隔符保留及 50,000 字符限制。
5. 滑动上下文只包含紧邻前一片，原文和译文各保留末尾至多 1,000 个字符。
6. 用确定性内存适配器验证有序输出、流式与一次性更新、分片失败、从失败片重试、取消和部分历史不落库。
7. 用代表性的 Google JSON、OpenAI 兼容 SSE 和 Anthropic 事件样本验证适配器契约。
8. 用临时 SQLite 数据库验证成功插入、重复记录独立保存、字段往返、最新优先、每页 10 条、连续翻页及记录开关。
9. 真实服务测试须由凭据显式启用，默认套件不运行。
10. Swift 测试宿主启动时清空独立偏好域，不读写用户偏好。生产和测试均经 `AppPreferences.store` 读写应用偏好，存储入口见[约定检查](#约定检查)。
11. 人工或小型集成冒烟覆盖辅助功能权限、代表性应用、鼠标选区、Command-A、Shift 加导航键扩选、文件树不触发、安全字段、浮层拖动、焦点、Escape、切换应用结束会话、应用排除及多屏边界。

## 架构验收

1. 检查新建对象样式独立、修改仅影响选中对象、撤销与重做还原样式、不同工具预览与导出一致、不支持的属性不改变对象。
2. 沿真实采集路径验证来源应用直至最终历史卡片，仅手动填写 `sourceAppName` 不足以证明来源问题已修复。
