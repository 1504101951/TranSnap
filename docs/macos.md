# macOS 构建、权限与本地签名说明

## 一、一键打包与安装

首次构建需解析 Swift 包 FluidAudio 0.14.8。打包脚本用 `assets/speech/models.json` 核对 [models-v1](https://github.com/1504101951/TranSnap/releases/tag/models-v1) 中 `fluidaudio-offline-diarizer.zip` 的字节数与 SHA-256。无网络时可把已核验的原始 ZIP 放在 `build/macos/SpeechModels/`。脚本在应用签名前将四个 Core ML 模型和声纹参数解压到 `Contents/Resources/FluidAudio/`，安装后在「设置 → 语音 → 录音 → 说话人区分」选择「FluidAudio」即可离线使用。直接用 Flutter 构建的应用仍可下载模型或从文件夹导入 ZIP。语音识别使用 SpeechAnalyzer，缺少语音模型时由系统的 AssetInventory 安装。采集系统声音需要屏幕录制权限，采集麦克风时单独申请麦克风权限。

项目提供固定签名的一键构建脚本：

```bash
./scripts/package-and-install-macos.sh
```

执行前请注意：
1. **结束进程的时机**。Release 构建、逐层签名、ZIP 打包、解包验签及 Bundle ID 校验全部通过后，脚本才强制结束正在运行的 **TranSnap**。5 秒内未退出则中止安装。请提前保存未完成的录音、录屏或长截图。
2. **清理与安装路径**。唯一安装目标为 `/Applications/TranSnap.app`。构建期间保留现有应用，替换前备份目标。复制或验签失败时恢复备份，首次安装失败则清除残留目标。目标验签成功后才清理其他同身份且未运行的副本，包括 `~/Applications/TranSnap.app` 和两个 Applications 目录中的 `TranSnap 2.app`。清理、注册或在 Finder 中显示应用失败时保留新版。交付压缩包为 `dist/TranSnap.zip`。
3. **环境变量覆写签名身份**（可选）：

```bash
TRANSNAP_SIGN_IDENTITY='Developer ID Application: YOUR NAME (TEAMID)' ./scripts/package-and-install-macos.sh
```

未设置该变量时，脚本默认使用登录钥匙串中的 **`TranSnap Local Signing`**。脚本严禁回退到临时（ad-hoc）签名，证书缺失或私钥无权访问时会直接报错退出。

4. **只构建 Apple 芯片**：项目级 `macos/Runner/Configs/Debug.xcconfig` 与 `Release.xcconfig` 设置 `EXCLUDED_ARCHS = x86_64`，Release 还将 Flutter Assemble 的目标架构设为 arm64。App、MCP helper 与测试目标都只包含 arm64，不支持 Intel Mac。
5. **签名前移除原签名**：Flutter 构建产物自带签名，脚本对每个库、Framework、helper 与 App 先移除原签名再用固定身份签名。
6. **只打包不安装**：`./scripts/package-and-install-macos.sh --package-only` 只执行 Release 构建、签名、验签并生成 `dist/TranSnap.zip` 与 `dist/SHA256SUMS.txt`，不结束 TranSnap、不清理本机其他副本、不安装。CI 发布使用该模式。
7. 本机默认签名打包会核对工具链、签名身份、工程配置、源码、资源与已解析依赖。符合本地构建条件时，Swift 使用增量编译并保留 Release 优化。配置一致时由 Xcode 按输入构建。自定义 Flutter Xcode 参数时走 Flutter 构建。仅当全部输入、归档与校验文件都符合上次的记录时，直接解包并重新核验签名身份和应用标识。删除 `build/macos/local-package.sha256` 可强制走 Flutter 构建。CI 和 Developer ID 签名每次都走 Flutter 构建并使用整模块优化。

### 发布 Release

推送 `v*` 附注标签后，`.github/workflows/release.yml` 并行启动 macOS 和 Windows 发布。macOS 使用 Flutter 3.50.3，独立构建、签名和上传，Windows 失败不影响 macOS 发布：

```bash
git tag -a v1.0.6 -m "发布说明" && git push origin v1.0.6
```

1. 标签版本须与 `pubspec.yaml` 的版本号（不含 `+` 后的构建号）一致，否则发布失败。
2. CI 从仓库密钥导入 `TranSnap Local Signing` 证书与私钥：`MACOS_SIGNING_P12` 为 base64 编码的 p12，`MACOS_SIGNING_P12_PASSWORD` 为导出 p12 时设置的密码。在「钥匙串访问 → 登录 → 我的证书」中右键该证书导出为 `.p12`，然后执行：

```bash
base64 -i ~/TranSnap-signing.p12 | gh secret set MACOS_SIGNING_P12
```

```bash
gh secret set MACOS_SIGNING_P12_PASSWORD
```

3. 版本 Release 标题为版本号，说明取自标签附注，标记为 latest。macOS 校验并上传 `TranSnap.zip` 与 `SHA256SUMS.txt`。Windows 独立上传安装程序及其校验文件。各平台只覆盖固定发布 `appcast` 内自己的清单，`appcast` 不标记为 latest。
4. 用户通过 `scripts/install.sh` 在线安装或更新最新 Release，用法见 README「安装与运行」。

### 应用内更新

1. 「设置 → 通用 → 关于」显示当前版本和「自动检查更新」。主 Dart 引擎默认在启动及每隔 86400 秒发起一次后台检查。关闭后取消计时器，间隔为 0。菜单栏、应用菜单和关于页均可手动检查更新。「关于 TranSnap」直达关于页，「设置…」（⌘,）打开设置窗口，「帮助 → TranSnap 使用教程」打开教程。Sparkle 内置调度和自动下载关闭，附属窗口不安排检查。
2. `auto_updater_sparkle` 使用 Sparkle 2.10.1 读取 [appcast-macos.xml](https://github.com/1504101951/TranSnap/releases/download/appcast/appcast-macos.xml)。用户确认后下载指定标签的 ZIP，解压前根据 `SUPublicEDKey` 验证签名。安装前请先处理采集及录屏、长截图结果。插件没有开放可否决安装的 delegate，退出时的丢弃确认无法保证在安装前阻止更新。
3. 发布版本采用 `主.次.修订+构建号`。三段版本用于标签、`CFBundleShortVersionString` 和 `sparkle:shortVersionString`。正整数构建号用于 `CFBundleVersion` 和 `sparkle:version`，每次发布需递增，跨主版本也不重置。两端仅接受更高构建号。
4. 在 macOS 发布任务中，`scripts/sign_updates.swift` 从环境变量 `SPARKLE_ED_PRIVATE_KEY` 读取 Base64 编码的 32 字节 Ed25519 种子，核对派生公钥与 `Info.plist` 后用 CryptoKit 签名 `dist/TranSnap.zip`。私钥不落盘，签名后清除环境变量。`scripts/generate_appcasts.dart` 将签名、文件字节数及固定标签下载地址写入 `appcast-macos.xml`。
5. 打包时先签 Sparkle 的 XPC 服务、Autoupdate 和 Updater.app，再签 framework 和主应用。[Sparkle 的一致性检查](https://github.com/sparkle-project/Sparkle/blob/2.10.1/Autoupdate/SUCodeSigningVerifier.m#L26-L77) 读取旧应用的指定要求，再校验新版所有架构。固定自签名的要求包含 Bundle ID 与叶证书指纹，须保留同一张证书和私钥。仅证书名称相同不足以匹配。

### 允许保留的工具提示

打包脚本的标准错误只允许出现下表中的提示；其他任何输出都按警告处理，须从源头消除。

| 提示 | 来源 | 保留原因 |
| --- | --- | --- |
| `xcodebuild[…] [MT] IDESchemeActionsInvocationRecord: Device <IDEOSXSupportCore.IDEMacPlaceholder …> is missing operatingSystemVersion, operatingSystemVersionWithBuildNumber.` | Xcode 27 内部日志，`flutter build macos --release` 以通用 macOS 目标调用 xcodebuild 时打印 | 构建目标由 Flutter 工具决定，项目配置无法改变，不影响产物 |
| `Warning: unknown environment variable SWIFT_DEBUG_INFORMATION_FORMAT`、`Warning: unknown environment variable SWIFT_DEBUG_INFORMATION_VERSION` | Xcode 27.2 的 `Swift.xcspec` 定义这两项调试设置，Xcode 将其导出到 scheme 的 Flutter 预处理环境。macOS 27.2.1 的 Swift 运行库 `libswiftCore.dylib` 在 Apple Git、Dart 等子进程初始化时将同前缀的构建设置识别为未知运行时变量 | 系统运行库独立加载时亦可复现。项目未定义这两个变量，保留编译器调试设置和 Flutter 预处理步骤。升级 Xcode 或 macOS 后复查 |

---

## 二、为什么必须使用固定代码签名？

macOS 通过 **TCC（Transparency, Consent, and Control）** 校验应用权限，系统不仅绑定 Bundle ID（`com.coolyang.transnap`），还会核对签名证书的 Designated Requirement（固定锚点）。

- 使用固定的自签名证书 `TranSnap Local Signing` 后，日常迭代重新打包覆盖 `/Applications/TranSnap.app`，**辅助功能**与**屏幕录制**权限通常会保持继承，无需每次重装都去系统设置里重新勾除再添加。
- 验证当前安装产物的签名要求：

```bash
codesign -d -r- --verbose=4 /Applications/TranSnap.app
```

---

## 三、创建本地签名证书并免除每次打包弹窗

如果本机尚未建立 `TranSnap Local Signing` 证书，或每次运行打包脚本时每个 `.dylib` / `.framework` 都被系统弹出「codesign 想要访问钥匙串中的密钥」确认框，按以下两步即可彻底解决：

### 第 1 步：创建并信任 `TranSnap Local Signing` 证书
1. 打开 **钥匙串访问**（可在聚焦搜索 `⌘Space` 输入「钥匙串访问」）。
2. 在顶部菜单栏选择 **钥匙串访问 → 证书助理 → 创建证书…**。
3. 填写配置：
   - **名称**：`TranSnap Local Signing`（必须严格一致）
   - **身份类型**：`自签名根证书`
   - **证书类型**：`代码签名`
   - 勾选 **让我覆盖这些默认值** → 下一步，可将有效期调整为较长天数（例如 `3650` 天），证书存储位置选择 **`登录`**，其余默认直到创建完成。
4. 在钥匙串访问左侧选择 **登录 → 我的证书**，找到 `TranSnap Local Signing` 并双击打开，展开 **信任** 分栏，将 **代码签名** 设为 **`始终信任`**，关闭后输入登录密码保存。

### 第 2 步：让 `codesign` 持久免弹窗访问私钥
打包脚本需要对内嵌框架、动态库、`transnap-mcp` 与主 App 逐一签名，若私钥访问控制列表（ACL）未放行，系统就会在每次调用 `/usr/bin/codesign` 时弹窗确认。

#### 方法 A：命令行一次性放行工具分区（推荐）
在终端执行以下单行命令（将 `<登录密码>` 替换为你的 macOS 用户登录密码）：

```bash
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "<登录密码>" ~/Library/Keychains/login.keychain-db
```

#### 方法 B：在钥匙串访问图形界面设置
1. 在 **登录 → 我的证书** 点开 `TranSnap Local Signing` 左侧展开箭头，找到底下的**私钥**并双击打开。
2. 切换到 **访问控制** 标签页。
3. 可选择 **允许所有应用程序访问此项目**；若需保持最小授权，点击左下角 `+` 号，按下 `⌘⇧G` 跳转到 `/usr/bin/codesign` 并添加。
4. 点击 **存储更改** 并确认一次密码，此后运行打包脚本不会再重复弹窗。

### 验证证书就绪

```bash
security find-identity -v -p codesigning
```

输出中出现 `"TranSnap Local Signing"` 即表示签名身份配置完成。

---

## 四、本地 MCP 配置与排查

- **helper 固定位置**：`/Applications/TranSnap.app/Contents/MacOS/transnap-mcp`（签名标识符为 `com.coolyang.transnap.mcp`）。
- **客户端集成**：在「设置 → 通用 → MCP → 接入平台」安装客户端配置。Claude Code 的检测读取用户级 MCP 登记，不连接服务端。各行独立刷新，检测失败可单独重试。「允许操控电脑」提供关闭、确认后允许和完全允许三档。
- **使用前提与常见排查**：
  1. 外部客户端调用 MCP 工具时，**TranSnap 主应用必须处于运行状态**；未运行时将收到显式启动提示。
  2. 如果你曾手动挪动 App 安装位置，请回到「设置 → 通用 → MCP」重新点击一次安装以更新 helper 路径。
  3. 脚本清理并覆盖 `/Applications/TranSnap.app` 时若之前未关闭应用导致权限列表卡滞，可在终端用 `tccutil` 或在系统设置重新勾选一次权限。

## 五、自动检查

`.github/workflows/dart.yml` 在 Ubuntu 上并行执行约定检查与静态分析作业、三片共享测试。`.github/workflows/macos.yml` 在 `xcode-27` 上运行 MCP、语音模型下载测试和原生构建测试。推送到 `main` 时跳过仅改文档、录制工具或 Windows 专用文件的变更，新推送取消同分支旧运行。手动运行独立执行。原生作业生成 Flutter 配置后由 Xcode 构建并测试，构建输出出现 `warning:` 即失败。

- 会显示窗口的原生用例只在设置 `TEST_RUNNER_TRANSNAP_WINDOW_TESTS=1` 时运行，依赖屏幕录制授权的用例在未授权时跳过。
- GitHub 虚拟机运行器中 `RecognizeDocumentsRequest` 会抛出 `unknownError`，工作流临时跳过 `RunnerTests/testScreenCaptureOcrReadsDrawnText`、`RunnerTests/testScreenCaptureOcrLocatesEmbeddedWordSegment`、`MCPTests/testImageReplyScalesPngAndReturnsMarkdown` 三个用例，文字识别改动以本地原生测试为准；运行器镜像更新后去掉跳过参数手动验证，通过后一并删除跳过参数与本条说明。


### 本地原生测试

本地运行与 CI 相同的原生单测：

```bash
flutter pub get
flutter build macos --config-only --debug --no-pub
xcodebuild build-for-testing -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS,arch=arm64' -derivedDataPath build/xctest -clonedSourcePackagesDirPath "$PWD/build/macos/SourcePackages" -skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile
```

```bash
xcodebuild test-without-building -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS,arch=arm64' -derivedDataPath build/xctest -clonedSourcePackagesDirPath "$PWD/build/macos/SourcePackages" -skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile \
  -skip-testing:RunnerTests/RunnerTests/testScreenCaptureOcrReadsDrawnText \
  -skip-testing:RunnerTests/RunnerTests/testScreenCaptureOcrLocatesEmbeddedWordSegment \
  -skip-testing:RunnerTests/MCPTests/testImageReplyScalesPngAndReturnsMarkdown
```

1. 按「`build-for-testing` → `test-without-building` → `./scripts/package-and-install-macos.sh`」的顺序执行：打包脚本会清理 `build/` 下的应用副本，先打包会让测试找不到被测 App。
2. 打包前 `build/xctest` 仍留有测试产物时，Release 构建会输出 `warning: Stale file '…/build/xctest/…' is located outside of the allowed root paths.`。测试结束后删除 `build/xctest` 再打包。
3. 测试运行期间测试宿主会占用 MCP socket，此时外部 MCP 客户端会连接失败，测试结束后恢复。
