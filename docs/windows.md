# Windows 构建与实测

Windows x64 版本**待真机验收**。最低系统为 Windows 10 2004（build 19041）。程序启动时会加载 Media Foundation。Windows 10 N 和 Windows 11 N 需要先从系统可选功能安装 [Media Feature Pack](https://support.microsoft.com/en-us/windows/experience/platform-variants/media-feature-pack-for-windows-n) 并重启。Windows 11 22H2 及以上可使用系统亚克力，系统不支持或用户要求减少透明度时使用不透明底色。

## 1. 获取与安装

- 在 [Windows 工作流](https://github.com/1504101951/TranSnap/actions/workflows/windows.yml) 成功的运行记录中下载 `TranSnap-windows-x64-<提交号>`，完整解压后运行 `TranSnap.exe`。保留同目录的 DLL、`data` 和 MCP 助手。安装测试使用 `TranSnap-windows-installer-<提交号>`。
- 正式分发只通过 [GitHub Releases](https://github.com/1504101951/TranSnap/releases)。选择带有 `TranSnap-Setup.exe` 和 `TranSnap-Setup.exe.sha256` 的版本，在下载目录用 `Get-FileHash .\TranSnap-Setup.exe -Algorithm SHA256` 核对。安装程序未使用 Authenticode 签名，SmartScreen 提示的处理见 [README](../README.md#安装与运行)。
- 程序默认安装到当前用户的 `%LOCALAPPDATA%\Programs\TranSnap`，建立开始菜单快捷方式和卸载项。安装前请求已有实例正常退出，等待最多 30 秒。请先处理未保存的结果。安装完成后启动应用。静默安装参数为 `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-`。
- 卸载默认保留设置、凭据和历史。交互卸载时可勾选「同时删除我的设置与历史」，同时清理下载字体和操控日志。静默卸载保留上述数据。用户导出的文件和导入的贴纸图片保留。

### 应用内更新

1. 在托盘或「设置 → 通用 → 关于」点击「检查更新」。关于页显示版本号与构建号。「自动检查更新」默认开启，启动时及每 86400 秒检查 [appcast-windows.xml](https://github.com/1504101951/TranSnap/releases/download/appcast/appcast-windows.xml)。主 Dart 引擎负责定时，关闭时取消计时器，间隔为 0，仅手动检查。WinSparkle 的定时检查单独禁用，因为它会将小于 3600 秒的间隔提高到 3600 秒。
2. `win_sparkle_set_app_build_version` 使用 `FLUTTER_VERSION_BUILD`，对应 `pubspec.yaml` 中 `+` 后的正整数。每次发布都要递增。WinSparkle 只提示 `sparkle:version` 更高的版本，`sparkle:shortVersionString` 用于展示。
3. 用户确认后下载对应标签下的 `TranSnap-Setup.exe`。WinSparkle 以 `Runner.rc` 中类型为 `EDDSA` 的 `EdDSAPub` 资源校验 `sparkle:edSignature`。Windows 发布任务通过 `scripts/windows-sign-update.mjs` 使用 Node.js 内置的 Ed25519 签名。脚本从环境变量 `SPARKLE_ED_PRIVATE_KEY` 读取 Base64 编码的 32 字节种子，核对派生公钥与 `EdDSAPub` 后签名安装程序。私钥不落盘，签名后清除环境变量。应用内验签与 Windows Authenticode 相互独立。
4. `win_sparkle_set_can_shutdown_callback` 在启动安装程序前向主线程查询退出流程使用的 `CaptureController::Pending()`。活动采集、未处理结果或查询失败都会阻止安装，WinSparkle 提示处理未保存内容。处理后可重试。清单通过 `sparkle:installerArguments` 传入上述静默参数，安装程序请求实例退出，`[Run]` 使用 `nowait`，静默安装也会启动应用。
5. 发行目录须包含 `WinSparkle.dll` 和 `auto_updater_winsparkle_plugin.dll`。打包脚本检查两者存在且为 x64。

## 2. 界面与数据

1. 手动启动打开设置，登录启动只显示托盘图标。重复启动打开已有实例的设置。托盘提供设置、历史记录、仅使用快捷键、区域截图、截取显示器、打开图片、从剪贴板打开图片、翻译文档、实时字幕、会议录音、检查更新与退出。活动期间可停止采集、实时翻译或操控。
2. 选中文字由 UI Automation 读取。读取失败时可用 Ctrl+C 复制并还原剪贴板。密码框不读取。排除应用按可执行文件路径识别。系统翻译、词典释义、生词本与 macOS 权限向导在 Windows 隐藏。
3. 翻译、输入翻译、截图、实时字幕与录音没有默认全局快捷键。全局快捷键至少包含 Ctrl、Alt 或 Win，保留文本编辑组合键。截图工具栏修饰键可选 Ctrl、Alt、Shift、Win，常用组以外未分配修饰键的组仅在设置中出现。全局与工具栏快捷键不能冲突。
4. 区域截图冻结每个显示器的原始像素。托盘「截取显示器」选中指定整屏。支持编辑、复制 PNG 与位图、保存、桌面贴图、通过翻译卡片阅读识别文字，以及在原图上逐段翻译、按住空格对照。Windows OCR 依赖系统已安装的识别语言。[微软文档](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr)仅对具有包身份的桌面应用提供支持，独立解压或纯 Inno 安装没有包身份，截图识别、原位翻译、实时翻译和 MCP 文字输出均需实机核验。表格按普通文本行输出，二维码和条码入口隐藏。截图历史最多保留 100 条和 30 天，可拼接、拆分、比较或在资源管理器中显示。
5. 录屏按选区、显示器或应用采集，输出无音轨的 30 fps H.264 MP4。可逐帧裁剪、播放、复制文件、保存 MP4 或导出 GIF、APNG。复制的视频位于 `%TEMP%\TranSnap-Clipboard`，关闭结果窗口后仍可粘贴，下次启动清理。Windows 提供五种自绘点击特效，隐藏 macOS 系统特效与 WebM 导出。长截图支持手动滚动和自动滚动，自动模式优先用 UI Automation 的 ScrollPattern。
6. 录制目标行可开启实时翻译，是否写入视频由实时录屏偏好决定。暂停、恢复与重新开始都会重置画面去重状态。译文盖层在截图编辑时收起，同步录制的视频包含可见译文。
7. `%APPDATA%\TranSnap` 下的 `preferences.json`、`translation_history.sqlite`、`ScreenshotHistory`、`Fonts`、`Stickers`、`control.log` 分别保存偏好、数据库、历史图片、下载字体、贴纸与操控记录。服务凭据由 Windows 凭据管理器保存，目标为 `TranSnap/credentials/<服务标识>`。登录启动写入当前用户的 `Run` 项。导出根目录默认是用户「图片」下的「截图」，再按截图、视频、gif、apng 和本地日期分目录。
8. 在「语音 → 识别」下载本机模型。WASAPI 系统回环、麦克风和已有录音统一使用本机 sherpa-onnx，Silero VAD 按停顿切句，单句最长 5 秒，SenseVoice int8 识别整句，支持中英日韩粤。选择 OpenAI 转录时会把声音上传到已配置的服务。「语音 → 录音」显示最近 3 条录音，点击「全部录音」进入「历史记录 → 录音」。录音位于应用数据目录下的 `Recordings`，按需下载的识别与说话人区分模型位于 `SpeechModels`。如果应用内没有识别模型的校验清单，首次下载需要联网获取。取得清单后，即使模型文件下载中断，重启应用仍可在模型菜单选择「从文件夹导入…」，使用 [models-v1](https://github.com/1504101951/TranSnap/releases/tag/models-v1) 中同一组的所有原始文件。识别需要 SenseVoice 压缩包与 Silero VAD，区分说话人需要分段与声纹两个 ONNX 文件。保留原文件名，无需解压。导入目录中的清单不能替代应用取得的校验信息。取消下载会清理暂存文件，用户可在「语音」中卸载已安装模型。
9. 托盘「翻译文档…」可选 PDF 或多张图片，PDF 经 Windows.Data.Pdf 渲染后复用截图 OCR。托盘图标不接收拖放。验收时分别测试有文字层与扫描版 PDF、自然排序图片、两侧对应段落高亮、方向键与 PageUp / PageDown 翻页、Ctrl 加减号同步缩放、Ctrl+0 恢复整页、失败页重试和部分导出。

## 3. 本地 MCP

同一安装目录中有 `transnap-mcp.exe` 且主程序成功创建命名管道时，设置页显示 MCP。管道只接受当前用户的本地连接，以首个实例创建。连接建立后，双方持有对端进程句柄，核对可执行文件路径、用户 SID 和会话。主程序只接受同目录的 `transnap-mcp.exe`，助手只接受同目录的 `TranSnap.exe`。

主程序运行时，客户端以 stdio 启动助手。工具包括 `app`、`capture`、`snapshot`、`act`、`drag`。Windows 的 `bundle_id` 使用可执行文件完整路径。操控默认为「关闭」，仍允许只读请求。「确认后允许」在会话内按应用核准。「完全允许」也保留敏感应用、排除应用、系统应用禁退、快捷键限制和操作审计。预览小窗或托盘可随时停止。会话在空闲 5 分钟或累计 30 分钟时失效。

显示器截图在裁切、缩放和文字识别前遮黑受保护窗口所在区域。取帧前后若检测到受保护窗口的进程、窗口或覆盖区域发生变化，本次请求返回错误，画面稳定后可重试。使用客户端配置中主程序给出的助手路径。

| 客户端 | Windows 接入位置 |
| --- | --- |
| Claude Code、Codex、Grok | 根据 PATH 和 PATHEXT 查找 `claude`、`codex`、`grok`，npm 的 .cmd 通过命令解释器启动。Claude Code 检测读取用户配置目录下的 .claude.json，安装与删除通过 CLI 完成 |
| Claude 桌面 | `%APPDATA%\Claude\claude_desktop_config.json` |
| Pi Agent | `%USERPROFILE%\.pi\agent\mcp.json` |
| DeepSeek Harness | `%DSH_HOME%\cordis.patch.yml`，未设置时使用 `%USERPROFILE%\.dsh\cordis.patch.yml` |

## 4. 本机构建

Windows 的多窗口使用多个 Flutter 引擎。[上游崩溃记录](https://github.com/flutter/flutter/issues/197347)指出 ANGLE 在多引擎并发渲染时可能访问无效内存。[ANGLE 修复](https://github.com/flutter/flutter/issues/197238)尚未回移到 Flutter 3.50.x。仅 Windows 构建、冒烟、安装冒烟和发布暂时固定使用包含修复的 Flutter 3.52.0-0.1.pre（beta）。Flutter 3.52 稳定版发布后，复测外观切换、多窗口、MCP 和安装冒烟，通过后切回稳定版。

在 Windows x64 上安装上述 Flutter SDK、Visual Studio 的「使用 C++ 的桌面开发」工作负载、Windows SDK 和 PowerShell 7。打包使用 [Inno Setup](https://jrsoftware.org/isdl.php) 7.1.1 x64。构建前由 `prepare-windows-speech.ps1` 校验并解压 sherpa-onnx 1.12.25 x64 动态库到 `build/sherpa-onnx`，已缓存且校验通过的压缩包可复用。安装包包含 C API 和 ONNX Runtime，模型由用户另行下载。以下命令从仓库根目录运行。将最后一条命令的编译器路径替换为本机位置。

```powershell
flutter pub get
dart run scripts/check_conventions.dart
flutter analyze
flutter test
./scripts/prepare-windows-speech.ps1
flutter build windows --release
cmake -S windows/test -B build/native-tests
cmake --build build/native-tests --config Release --target native_tests
ctest --test-dir build/native-tests -C Release --output-on-failure
./scripts/package-windows.ps1 -Compiler 'C:\Tools\Inno Setup 7\ISCC.exe'
```

运行目录为 `build/windows/x64/runner/Release`。打包脚本校验应用与 `pubspec.yaml` 的版本、必要文件及根目录程序与 DLL 的 x64 架构。输出 `dist/TranSnap-Setup.exe` 和单独的 SHA-256 文件。安装程序未使用 Authenticode 签名。

## 5. CI 与验收

语音实机验收包括麦克风授权、仅系统声音、双声道同时采集、暂停与设备断开、字幕和录音并用、保存后按声道转写、退出后续转、说话人区分、跨显示器拖动和托盘计时。原生测试用合成信号检查 M4A 双声道、静音及按时间读取，模型下载测试使用本地假文件。

`.github/workflows/dart.yml` 在 Ubuntu 上执行约定检查、静态分析和三片共享测试。`.github/workflows/windows.yml` 在 Windows 上运行 MCP、语音及文档翻译测试。推送到 `main` 时跳过仅改文档、录制工具或 macOS 专用文件的变更，新推送取消同分支旧运行。手动触发和发布调用独立执行。原生作业构建 Release、运行 C++ 测试、打包并上传产物。`windows-mcp-smoke.ps1` 检查协议及主程序运行和退出时的连接结果。桌面冒烟和覆盖安装测试会操作窗口、进程、用户数据和注册表，只在无既有安装的干净测试账户中执行。

推送 `v*` 标签时，`release.yml` 的 Windows 分支校验标签与 `pubspec.yaml` 版本，复用 Windows 构建、原生测试、打包与冒烟结果。发布时不重复运行 Dart 测试。安装程序的编译、打包和冒烟测试在 Windows 上完成。独立的 Ubuntu 发布作业沿用固定的 beta 版本，核对安装包哈希、使用 Node.js 签名并通过 `scripts/generate_appcasts.dart` 生成清单，将安装程序与校验文件上传至标记为 latest 的版本 Release，再覆盖固定发布 `appcast` 中的 `appcast-windows.xml`。两端独立发布，互不等待。

冒烟测试前为 `TranSnap.exe` 启用 WER 完整转储。失败时，`scripts/windows-analyze-dumps.ps1` 用 Windows SDK 的 x64 CDB、微软符号服务器和本次引擎对应的 `flutter_windows.dll.pdb` 分析转储。`TranSnap-windows-smoke-<提交 SHA>` 产物的 `dumps/` 目录包含转储和同名日志。完整转储含进程内存，仅使用测试数据。

实测重点包括混合缩放多屏、点按与拖动、OCR 语言包、录制遮挡与最小化、视频方向和时长、自动滚动到底、实时盖层、客户端路径、授权中断、带未保存结果的覆盖安装及两种卸载选择。自动化通过后仍需 Windows 设备验收。
