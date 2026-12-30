# macOS 构建、签名与发布

## 打包与安装

```bash
./scripts/package-and-install-macos.sh
```

这是唯一的打包脚本，CI 也用它，不另写签名逻辑。产物为 `dist/TranSnap.zip`，安装到 `/Applications/TranSnap.app`。

1. **会结束正在运行的 TranSnap**。构建、签名、验签都通过后才结束进程，5 秒内未退出则中止安装。请提前保存录音、录屏或长截图。
2. **安装失败会恢复旧版**。安装成功后清理其他同身份且未运行的副本，包括 `~/Applications/TranSnap.app` 和两个 Applications 目录中的 `TranSnap 2.app`。
3. **签名身份**默认为登录钥匙串中的 `TranSnap Local Signing`，不可用时直接报错退出，不回退到临时签名。可用环境变量指定其他身份：

```bash
TRANSNAP_SIGN_IDENTITY='Developer ID Application: YOUR NAME (TEAMID)' ./scripts/package-and-install-macos.sh
```

4. **只打包不安装**加 `--package-only`，另外生成 `dist/SHA256SUMS.txt`。不结束进程、不清理副本、不安装。
5. **本机打包会复用未变化的构建结果**。删除 `build/macos/local-package.sha256` 可强制完整构建。CI 和 Developer ID 签名每次都完整构建。
6. **说话人区分模型**取自 [models-v1](https://github.com/1504101951/TranSnap/releases/tag/models-v1)，按 `assets/speech/models.json` 核对后打进应用。无网络时把已核验的 `fluidaudio-offline-diarizer.zip` 放在 `build/macos/SpeechModels/`。直接用 Flutter 构建的应用不含该模型，可在应用内下载或从文件夹导入。
7. **文字识别提前准备**。系统首次加载文字识别模型需要编译，约数十秒。打包安装、`scripts/install.sh` 和 Xcode 的 Runner scheme 构建会运行 `TranSnap --prepare-ocr` 提前完成，最多等待 60 秒，失败或超时只提示，不影响安装。`--package-only`、CI 和禁用签名的构建不运行。手动解压 ZIP 安装或系统清理缓存后，首次识别仍可能等待编译。

### 允许保留的工具提示

打包脚本的标准错误只允许出现下表中的提示，其他输出都按警告处理，须从源头消除。

| 提示 | 来源 | 保留原因 |
| --- | --- | --- |
| `xcodebuild[…] [MT] IDESchemeActionsInvocationRecord: Device <IDEOSXSupportCore.IDEMacPlaceholder …> is missing operatingSystemVersion, operatingSystemVersionWithBuildNumber.` | Xcode 27 内部日志，`flutter build macos --release` 以通用 macOS 目标调用 xcodebuild 时打印 | 构建目标由 Flutter 工具决定，项目配置无法改变，不影响产物 |
| `Warning: unknown environment variable SWIFT_DEBUG_INFORMATION_FORMAT`、`Warning: unknown environment variable SWIFT_DEBUG_INFORMATION_VERSION` | Xcode 27.2 的 `Swift.xcspec` 定义这两项调试设置，Xcode 将其导出到 scheme 的 Flutter 预处理环境。macOS 27.2.1 的 Swift 运行库 `libswiftCore.dylib` 在 Apple Git、Dart 等子进程初始化时将同前缀的构建设置识别为未知运行时变量 | 系统运行库独立加载时亦可复现。项目未定义这两个变量，保留编译器调试设置和 Flutter 预处理步骤。升级 Xcode 或 macOS 后复查 |

## 发布

推送 `v*` 附注标签后，`.github/workflows/release.yml` 按标签指向的提交验证、签名并发布 macOS 与 Windows。

```bash
git tag -a v1.0.6 -m "发布说明" && git push origin v1.0.6
```

签名前检查同一提交在本仓库推送或手动运行的最新有效结果。缺少结果时执行对应工作流。Dart 失败会阻止两端发布，macOS 或 Windows 失败只阻止该平台。修复环境问题后可以重跑失败的工作流，再重跑发布。Windows 使用通过验证的运行所生成的安装包，安装包缺失或过期时重新构建并验证，下载后核对 SHA-256。

1. 发布前在 `pubspec.yaml` 更新 `主.次.修订+构建号`。标签须与版本号一致，构建号须大于上一个版本标签，跨主版本也不重置。`scripts/verify-release-tag.sh` 检查这两项，不符合时发布失败。应用只接受构建号更高的更新。
2. Release 标题为版本号，说明取自标签附注。各平台只覆盖固定发布 `appcast` 中自己的清单，`appcast` 不标记为最新版本。
3. 必须一直使用同一张 `TranSnap Local Signing` 证书和私钥，只有名称相同不够，否则已安装的用户无法更新，系统权限也需要重新授予。
4. 两端共用一把 Ed25519 更新签名密钥，存于仓库密钥 `SPARKLE_ED_PRIVATE_KEY`（Base64 编码的 32 字节种子）。公钥写在 macOS 的 `SUPublicEDKey` 和 Windows 的 `EdDSAPub` 资源中，签名前核对。
5. 更新组件无法在安装前阻止更新，用户需先处理采集、录屏和长截图结果。
6. 签名证书存于仓库密钥。在「钥匙串访问 → 登录 → 我的证书」右键导出为 `.p12`，再执行下面两条命令，第二条输入导出时设置的密码：

```bash
base64 -i ~/TranSnap-signing.p12 | gh secret set MACOS_SIGNING_P12
```

```bash
gh secret set MACOS_SIGNING_P12_PASSWORD
```

## 本地签名证书

macOS 按 Bundle ID 和签名证书记住辅助功能、屏幕录制与系统音频录制授权。使用固定证书，重装后通常不用重新授权。

### 创建并信任证书

1. 打开 **钥匙串访问**（可在聚焦搜索 `⌘Space` 输入「钥匙串访问」）。
2. 在顶部菜单栏选择 **钥匙串访问 → 证书助理 → 创建证书…**。
3. 填写配置：
   - **名称**：`TranSnap Local Signing`（必须严格一致）
   - **身份类型**：`自签名根证书`
   - **证书类型**：`代码签名`
   - 勾选 **让我覆盖这些默认值** → 下一步，可将有效期调整为较长天数（例如 `3650` 天），证书存储位置选择 **`登录`**，其余默认直到创建完成。
4. 在钥匙串访问左侧选择 **登录 → 我的证书**，找到 `TranSnap Local Signing` 并双击打开，展开 **信任** 分栏，将 **代码签名** 设为 **`始终信任`**，关闭后输入登录密码保存。

### 让 `codesign` 不再反复弹窗

打包脚本需要对内嵌框架、动态库、`transnap-mcp` 与主 App 逐一签名，若私钥访问控制列表（ACL）未放行，系统就会在每次调用 `/usr/bin/codesign` 时弹窗确认。

方法 A：命令行一次性放行（推荐）。将 `<登录密码>` 替换为你的 macOS 用户登录密码：

```bash
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "<登录密码>" ~/Library/Keychains/login.keychain-db
```

方法 B：在钥匙串访问中设置。

1. 在 **登录 → 我的证书** 点开 `TranSnap Local Signing` 左侧展开箭头，找到底下的**私钥**并双击打开。
2. 切换到 **访问控制** 标签页。
3. 可选择 **允许所有应用程序访问此项目**；若需保持最小授权，点击左下角 `+` 号，按下 `⌘⇧G` 跳转到 `/usr/bin/codesign` 并添加。
4. 点击 **存储更改** 并确认一次密码，此后运行打包脚本不会再重复弹窗。

### 验证

```bash
security find-identity -v -p codesigning
```

输出中出现 `"TranSnap Local Signing"` 即配置完成。查看已安装应用的签名要求：

```bash
codesign -d -r- --verbose=4 /Applications/TranSnap.app
```

## 本地 MCP 排查

1. 客户端调用工具时 TranSnap 必须正在运行，否则收到启动提示。
2. 移动过应用后，在「设置 → 通用 → MCP」重新点击安装，更新 `transnap-mcp` 的路径。
3. 覆盖安装后权限列表没有反应时，在系统设置中重新勾选一次，或用 `tccutil` 重置。

## 原生测试

```bash
flutter pub get
flutter build macos --config-only --debug --no-pub
xcodebuild build-for-testing -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS,arch=arm64' -derivedDataPath build/xctest -clonedSourcePackagesDirPath "$PWD/build/macos/SourcePackages" -skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile
```

```bash
xcodebuild test-without-building -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS,arch=arm64' -derivedDataPath build/xctest -clonedSourcePackagesDirPath "$PWD/build/macos/SourcePackages" -skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile
```

1. 先测试再打包，打包会清理 `build/` 下的应用副本。测试结束后删除 `build/xctest`，否则打包会输出 `warning: Stale file '…/build/xctest/…'`。
2. 会显示窗口的用例只在设置 `TEST_RUNNER_TRANSNAP_WINDOW_TESTS=1` 时运行，需要解锁屏幕。依赖屏幕录制授权的用例在未授权时跳过。
3. 测试期间 MCP 客户端会连接失败，结束后恢复。
4. GitHub 虚拟机中 `RecognizeDocumentsRequest` 会抛出 `unknownError`，`macos.yml` 临时跳过 `RunnerTests/testScreenCaptureOcrReadsDrawnText`、`RunnerTests/testScreenCaptureOcrLocatesEmbeddedWordSegment`、`MCPTests/testImageReplyScalesPngAndReturnsMarkdown`，文字识别改动以本地测试为准。运行器镜像更新后去掉跳过参数手动验证，通过后一并删除跳过参数与本条说明。

## 人工验收

自动化覆盖不到以下项目，由用户在实机确认：辅助功能与屏幕录制权限、代表性应用、鼠标选区、⌘A 与 Shift 加导航键扩选、文件树不触发、安全字段、浮层拖动、焦点、Escape、切换应用结束会话、应用排除、多屏边界。
