# Windows 构建与实测

Windows x64 版本**待真机验收**，最低系统为 Windows 10 2004（build 19041）。Windows 10 N 和 Windows 11 N 需先从系统可选功能安装 [Media Feature Pack](https://support.microsoft.com/en-us/windows/experience/platform-variants/media-feature-pack-for-windows-n) 并重启，否则程序无法启动。Windows 11 22H2 及以上可使用系统亚克力，其他情况使用不透明底色。功能范围见 [#1](https://github.com/1504101951/TranSnap/issues/1)「Windows 客户端」。

## 获取与安装

1. 正式版只通过 [GitHub Releases](https://github.com/1504101951/TranSnap/releases) 分发。下载 `TranSnap-Setup.exe` 和 `TranSnap-Setup.exe.sha256`，用 `Get-FileHash .\TranSnap-Setup.exe -Algorithm SHA256` 核对。安装程序没有 Authenticode 签名，SmartScreen 提示的处理见 [README](../README.md#安装与运行)。
2. 测试版在 [Windows 工作流](https://github.com/1504101951/TranSnap/actions/workflows/windows.yml) 成功的运行记录中下载：`TranSnap-windows-x64-<提交号>` 完整解压后运行，保留同目录的 DLL、`data` 和 MCP 助手；`TranSnap-windows-installer-<提交号>` 用于测试安装。
3. 默认安装到 `%LOCALAPPDATA%\Programs\TranSnap`。安装前请求已运行的应用退出，最多等待 30 秒，请先处理未保存的结果。静默安装参数为 `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-`。
4. 卸载默认保留设置、凭据和历史。交互卸载时可勾选「同时删除我的设置与历史」，同时清理下载的字体和操控日志。用户导出的文件和导入的贴纸图片保留。
5. 有进行中的采集或未处理的结果时，应用内更新不会开始安装，处理后可重试。

## 使用限制

1. 识别文字依赖系统已安装的识别语言。[微软文档](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr)只对有包身份的桌面应用提供支持，本应用没有包身份，截图识别、原位翻译、实时翻译和 MCP 文字输出都需实机核验。
2. 托盘图标不接收拖放，从托盘「翻译文档…」选择文件。
3. 截图工具栏键位可以与全局快捷键相同。截图或图片编辑窗口使用时优先执行工具栏，编辑文字或打开对话框时不转交。与系统占用的快捷键冲突时只提示，不阻止保存。提示覆盖每组 12 格（`1`–`9`、`0`、`-`、`=`）。
4. 离线导入语音模型：在模型菜单选择「从文件夹导入…」，使用 [models-v1](https://github.com/1504101951/TranSnap/releases/tag/models-v1) 中同一组的全部原始文件，保留文件名，无需解压。语音识别需要 SenseVoice 压缩包与 Silero VAD，说话人区分需要分段与声纹两个 ONNX 文件。应用内没有校验清单时，须先联网下载一次取得清单，文件夹中的清单不能替代。
5. MCP 的 `bundle_id` 使用可执行文件完整路径。客户端配置使用设置页给出的助手路径。管道只接受同一安装目录、同一用户的程序。

| 客户端 | 配置位置 |
| --- | --- |
| Claude Code、Codex、Grok | 从 PATH 查找 `claude`、`codex`、`grok`，通过各自的命令登记 |
| Claude 桌面 | `%APPDATA%\Claude\claude_desktop_config.json` |
| Pi Agent | `%USERPROFILE%\.pi\agent\mcp.json` |
| DeepSeek Harness | `%DSH_HOME%\cordis.patch.yml`，未设置时使用 `%USERPROFILE%\.dsh\cordis.patch.yml` |

## 数据位置

| 内容 | 位置 |
| --- | --- |
| 偏好、数据库、截图历史、字体、贴纸、操控记录、录音、语音模型 | `%APPDATA%\TranSnap` 下的 `preferences.json`、`translation_history.sqlite`、`ScreenshotHistory`、`Fonts`、`Stickers`、`control.log`、`Recordings`、`SpeechModels` |
| 服务凭据 | Windows 凭据管理器，目标为 `TranSnap/credentials/<服务标识>` |
| 登录启动 | 当前用户的 `Run` 注册表项 |
| 复制的录屏 | `%TEMP%\TranSnap-Clipboard`，下次启动清理 |
| 导出文件 | 默认为用户「图片」下的「截图」，再按类型和日期分目录 |

## 本机构建

Windows 暂时固定使用 Flutter 3.52.0-0.1.pre（beta）。应用用多个 Flutter 引擎显示窗口，稳定版 3.50.x 的 ANGLE 在多引擎并发渲染时[可能崩溃](https://github.com/flutter/flutter/issues/197347)，[修复](https://github.com/flutter/flutter/issues/197238)尚未回移。3.52 稳定版发布后，复测外观切换、多窗口、MCP 和安装冒烟，通过后切回稳定版。

需要 Windows x64、上述 Flutter SDK、Visual Studio 的「使用 C++ 的桌面开发」工作负载、Windows SDK、PowerShell 7 和 [Inno Setup](https://jrsoftware.org/isdl.php) 7.1.1 x64。在仓库根目录运行，最后一条命令换成本机的编译器路径：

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

运行目录为 `build/windows/x64/runner/Release`，安装程序输出到 `dist/TranSnap-Setup.exe`。发布与版本号规则见 [macOS 说明「发布」](macos.md#发布)。

## 测试与验收

1. 桌面冒烟和覆盖安装测试会操作窗口、进程、用户数据和注册表，只在没有安装过 TranSnap 的干净测试账户中执行。
2. 冒烟失败时，`TranSnap-windows-smoke-<提交 SHA>` 产物的 `dumps/` 目录包含转储和分析日志。转储含进程内存，只使用测试数据。
3. 流水线无法验证界面与系统交互，以下项目须在 Windows 设备上验收：
   - 屏幕与录制：混合缩放多屏、识别语言包、录制遮挡与最小化、视频方向和时长、自动滚动到底、实时翻译盖层。
   - 操作与安装：点按与拖动、客户端路径、授权中断、带未保存结果的覆盖安装、两种卸载选择。
   - 语音：麦克风授权、仅系统声音、双声道同时采集、暂停与设备断开、字幕和录音并用、保存后按声道转写、退出后续转、说话人区分、跨显示器拖动、托盘计时。
   - 文档翻译：有文字层与扫描版 PDF、自然排序的图片、两侧对应段落高亮、方向键与 PageUp / PageDown 翻页、Ctrl 加减号同步缩放、Ctrl+0 恢复整页、失败页重试、重新翻译本页、中文段落里的英文翻译与高亮、其余文字与删除线沿用原页、部分导出、译文页面与译文 PDF。
