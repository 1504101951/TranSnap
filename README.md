<p align="center"><img src="assets/app-icon.png" width="128" height="128" alt="TranSnap"></p>

# TranSnap

[中文](README.md) | [English](README.en.md)

**TranSnap** 集成全局选区翻译、截图标注、录屏、滚动长截图、实时翻译、声音实时字幕、会议录音与文档翻译。Flutter/Dart 实现界面和共享规则，macOS 使用 Swift，Windows 使用 C++/WinRT。

> macOS 需要 Apple 芯片和 macOS 26 或更高版本。Windows 面向 Windows 10 2004（build 19041）及以上 x64，**待真机验收**。下方动图使用 Mac 版录制。[Windows 功能与实测说明](docs/windows.md)

![TranSnap 功能演示](docs/media/transnap-intro.gif)

## 目录

- [快速开始](#快速开始)
  - [安装与运行](#安装与运行)
  - [应用内更新](#应用内更新)
  - [默认全局快捷键](#默认全局快捷键)
- [功能介绍](#功能介绍)
- [核心能力](#核心能力)
  - [全局选区翻译与写作助手](#1-全局选区翻译与写作助手)
  - [屏幕采集、标注与实时翻译](#2-屏幕采集标注与实时翻译)
  - [实时字幕与会议录音](#3-实时字幕与会议录音)
  - [文档翻译](#4-文档翻译)
  - [本地 MCP 服务](#5-本地-mcp-服务)
- [从源码构建与打包](#从源码构建与打包)
- [文档导航](#文档导航)
- [开源许可](#开源许可)

---

## 快速开始

### 安装与运行

#### Windows x64（待验收）

1. 从 [GitHub Releases](https://github.com/1504101951/TranSnap/releases) 选择附带 `TranSnap-Setup.exe` 的版本，同时下载 `TranSnap-Setup.exe.sha256`。在下载目录执行 `Get-FileHash .\TranSnap-Setup.exe -Algorithm SHA256`，对照校验文件。来源不明或哈希不匹配时请停止安装。
2. 安装包未使用 Windows Authenticode 签名。仅当你已核对官方发布地址、文件哈希并信任此版本时，遇到 SmartScreen 提示可选择「更多信息」→「仍要运行」。安装仅作用于当前用户。覆盖安装前先保存采集结果，安装完成后程序会启动。
3. 在托盘中打开「设置」并录制快捷键。卸载默认保留数据，可勾选「同时删除我的设置与历史」。主程序找到同目录的助手并成功创建本地命名管道后，设置中显示 MCP。

#### macOS

1. 在终端执行以下命令，安装或更新到最新版本（需要 Apple 芯片、macOS 26 及以上）。命令会校验下载文件与签名，自动关闭正在运行的 TranSnap（如有未保存的录屏或长截图请先保存），安装到 `/Applications/TranSnap.app` 后自动打开，已授予的权限在更新后继续有效：

```bash
curl -fsSL https://raw.githubusercontent.com/1504101951/TranSnap/main/scripts/install.sh | bash
```

2. 也可以从 GitHub Releases 下载 `TranSnap.zip`，解压后将 `TranSnap.app` 移到固定路径 `/Applications/TranSnap.app`，或自行通过打包脚本完成签名安装。
3. 用浏览器下载的应用使用本地证书签名，未经 Apple 公证，首次打开会被系统拦截。点「完成」关闭提示，打开「系统设置 → 隐私与安全性」，在「安全性」一栏点 TranSnap 旁的「仍要打开」，输入登录密码后再点「仍要打开」。也可以在终端移除下载隔离标记后直接打开：

```bash
xattr -dr com.apple.quarantine /Applications/TranSnap.app
```

首次运行请在顶部菜单栏或「设置 → 通用 → 权限」按指引授予**辅助功能**与**屏幕录制**权限。

### 应用内更新

在「设置 → 通用 → 关于」查看当前版本或点击「检查更新」。macOS 菜单栏和 Windows 托盘也提供「检查更新」。应用在启动时和每 24 小时自动从 GitHub 检查。

发现新版后，点击更新才会下载、验签、安装并重新启动。请先结束采集，保存或放弃录屏和长截图。Windows 会在有待处理采集时阻止安装。macOS 需自行先处理。

macOS 与 Windows 独立发布。各平台把安装包与 SHA-256 校验文件上传到版本 Release，并将 Ed25519 签名写入固定发布 `appcast` 下的对应清单，见 [macOS 清单](https://github.com/1504101951/TranSnap/releases/download/appcast/appcast-macos.xml) 和 [Windows 清单](https://github.com/1504101951/TranSnap/releases/download/appcast/appcast-windows.xml)。Mac 应用还使用固定的 `TranSnap Local Signing` 证书签名。

### 默认全局快捷键

下表适用于 macOS。Windows 不预设全局快捷键或截图工具栏修饰键。未分组时，截图工具栏只显示常用组。

| 动作 | 默认快捷键 |
| --- | --- |
| 翻译当前选区 | `⌃ + ⌥ + T` |
| 替换选中文本 / 翻译选区内容 | `⌃ + ⌥ + R` |
| 区域截图与采集 | `⌃ + ⌥ + S` |

所有快捷键均可在「设置 → 通用 → 快捷键」与工具栏设置中自定义。

---

## 功能介绍

<table>
<tr>
<td width="50%" valign="top">

**划词翻译**

![划词翻译](docs/media/feature-selection-translation.gif)

选中文字按全局翻译快捷键，译文卡片在选区旁弹出，不抢来源窗口焦点。点卡片外面或按 `Esc` 关闭，点「固定」后只能按 `Esc` 或「关闭」。

</td>
<td width="50%" valign="top">

**输入翻译**

![输入翻译](docs/media/feature-input-translation.gif)

在输入框里选中文字按输入翻译快捷键，译文直接替换原文，不弹卡片。

</td>
</tr>
<tr>
<td width="50%" valign="top">

**截图与标注**

![截图与标注](docs/media/feature-screenshot-annotation.gif)

框选后按 `2` 打开「图形」画框、箭头或编号。有可见的修饰键组时，按一次 `Tab` 可切换常用与完整工具栏。点 ✕ 取消、✓ 确认。

</td>
<td width="50%" valign="top">

**翻译截图文字**

![翻译截图文字](docs/media/feature-text-translation.gif)

「翻译文字」在原处逐段显示译文，按住空格查看原图。「识别文字」打开翻译卡片，可选择和复制 Markdown 内容。

</td>
</tr>
<tr>
<td width="50%" valign="top">

**实时区域翻译**

![实时区域翻译](docs/media/feature-live-translation.gif)

持续识别选区画面，内容滚动或变化后译文自动更新。

</td>
<td width="50%" valign="top">

**录屏、裁剪与导出**

![录屏、裁剪与导出](docs/media/feature-recording.gif)

区域录制带点击特效，结束后在结果窗裁剪，另存为 MP4 或导出 GIF、APNG、WebM。

</td>
</tr>
</table>


---

## 核心能力

Windows 版不提供菜单栏拖放、系统翻译、词典释义、生词本、二维码与条码识别、WebM 导出、macOS 系统点击特效和权限向导。Windows OCR 按段落与列表输出 Markdown，表格按普通文字逐行输出。

### 1. 全局选区翻译与写作助手
- **即时划词与快捷键唤起**：在任意应用中选中文本，或按下全局快捷键，不抢占来源窗口焦点，在选区附近弹出翻译卡片。
- **四种文本模式**：支持**翻译**、**润色**、**纠错**与**解释**，可在卡片内一键切换模式或临时切换翻译服务。润色与纠错完成后可点「替换原文」写回来源输入框。
- **翻译剪贴板文字**：遇到无法选中的文字，复制后从菜单栏或托盘选择「翻译剪贴板文字」。
- **自适应卡片布局**：句段采用**双语对照**（左原右译、逐段对齐），单词采用**词典**布局；内置系统离线语音朗读（TTS）与**生词本**收藏。
- **输入直译与原地替换**：在可编辑输入框中触发快捷键，译文完成后直接替换原文；失败时原文不变，并在选中文字附近说明原因。
- **多引擎服务**：内置系统翻译与网页端免配置翻译，在「设置 → 通用 → 服务列表」可配置 OpenAI 兼容接口及主流云翻译 API，按需设置凭据与术语表。
- **拼音与音标** 在「设置 → 通用 → 个性化」选择仅标注单词、同时标注句子或关闭。原文和译文都可显示中文拼音与美式音标，复制和朗读保留正文。

### 2. 屏幕采集、标注与实时翻译
- **截图与标注编辑**：内置精准选区框选、矩形框、圆形框、箭头、编号、矩形与圆形填充、画笔/荧光笔/马赛克、文本、取色器、标尺、贴纸及渐变美化背景；可置顶为桌面**贴图**，或直接执行本地 **OCR 文档识别**与二维码/条码解析。
- **自定义工具栏** 每次截图先显示常用组。每组 12 格，依次对应数字行的物理键 `1–9`、`0`、`-`、`=`。默认常用组从截图到保存占前 11 格，`=` 留空。空格和隐藏工具不占显示位置，其余工具保留原键位。在「设置 → 截图 → 操作与工具栏」中可拖动工具、设置子菜单与修饰键组。macOS 默认的 `⌘`、`⌥` 两组均为空。修饰键组中有可见工具时，按一次 `Tab` 或双击左侧拖动区可展开或收起完整工具栏。
- **屏幕录制与导出**：支持区域、窗口或应用维度录制与延时倒计时；录制完成后在统一结果窗内裁剪片段，导出 **MP4**、**GIF**、**APNG** 或 **WebM**。
- **滚动长截图与历史合图**：支持手动及自动辅助滚屏拼接长图，在「历史记录 → 截图」中支持勾选多图纵向/横向拼接、拆分及逐像素差异比较。
- **实时区域翻译**：持续追踪屏幕选区或指定窗口内的画面文字，将翻译结果实时叠加于选区之上；画面不变时不重复识别。

从菜单栏、macOS 主菜单或 Windows 托盘打开「历史记录」。macOS 提供「翻译」「生词本」「截图」「录音」四个分段。Windows 隐藏不支持的「生词本」。「翻译」中的每条记录可复制、删除或重新翻译。

### 3. 实时字幕与会议录音

- 在菜单栏或托盘打开「实时字幕」。字幕条上方保留上一句，下方实时更新当前句。未定稿原文持续 5 秒或超出一行时自动断句并翻译。「复制本次全部字幕」按发言顺序复制所有定稿句。悬停后点「调整」切换声音来源、语言与显示模式。在「设置 → 语音 → 识别与字幕」选「双语」。每句定稿后由默认翻译服务译为主要语言。原文是主要语言时，字幕会译成次要语言。次要语言留空时，简体中文和繁体中文默认译为英语，其他主要语言默认译为简体中文。此自动选择只用于字幕。关闭字幕即清空本次内容。
- macOS 使用系统离线语音识别。Windows 在「语音 → 识别与字幕」下载本机语音识别模型，遇到停顿或满 5 秒后整句显示。两个语音快捷键默认留空，可在「设置 → 通用 → 快捷键」录制。
- 选择 **OpenAI 转录** 会将音频上传到「通用 → 服务列表」中第一个 OpenAI 兼容服务。应用使用该服务的地址和密钥，向地址末尾追加 `/audio/transcriptions` 后提交 WAV。官方服务地址填 `https://api.openai.com/v1`，自定义服务需支持同样的音频转录接口。仅支持聊天的接口无法转录。在「语音 → 识别与字幕 → 转录模型」填写服务支持的语音模型。
- 在 macOS 上首次采集系统声音时，系统会询问是否允许录制系统音频，请选择允许，否则字幕和录音没有系统声音。
- 录音前先取得在场人员同意。在「设置 → 语音 → 录音 → 默认录音来源」选择麦克风、系统声音或两者。暂停后可继续同一条录音。手动停止并保存后自动打开详情，可以播放、转文字、总结、导出和删除。在「设置 → 语音 → 录音」中可直接打开最近 2 条录音。点击「查看全部」进入「历史记录 → 录音」，可搜索和重命名录音。录音单独保存，手动删除或清空后会同时移除音频和文字。
- 录音转写后默认用本机声纹区分说话人，可在「设置 → 通用 → 关于 → 开发者模式 → 说话人区分」管理模型或改为按录音来源标注。macOS 安装包内置 FluidAudio 模型，可离线使用。Windows 和未内置模型的开发构建需先下载模型，没有模型时按录音来源标注。下载失败时，可从 [models-v1](https://github.com/1504101951/TranSnap/releases/tag/models-v1) 取得对应的原始文件，保留文件名和 ZIP 格式，在模型菜单选「从文件夹导入…」。文件大小和 SHA-256 均须符合模型清单。
- 总结默认关闭。「语音 → 录音 → 总结服务」使用「通用 → 服务列表」中的模型服务。生成总结会将转写文字发送到所选服务。没有模型服务时只转写文字，点击「添加服务」可前往服务列表。添加模型服务后沿用已有总结偏好。

### 4. 文档翻译

在菜单栏或托盘选择「翻译文档…」，打开 PDF 或多张图片。图片按文件名自然排序。打开后直接逐页翻译全部内容，可随时暂停。使用 API 服务会产生调用费用。

- 左侧显示原页，右侧显示同一页的译文页面，译文排在原文字的位置，表格线和图片不变。悬停段落可同时高亮两侧。原文大部分已是目标语言时，只翻译其中夹杂的外文，并在两侧用底色标出这部分，其余文字沿用原页的字体与样式。`xxx` 这类占位符、`PDF` 这类缩写和 `sessionId` 这类字段名保留原文；要固定某个词的译法，可在「设置 → 翻译 → 语言与服务 → 管理术语」中添加，对所有翻译服务都生效；整段都是外文时，术语表只对 OpenAI、DeepSeek、Anthropic 这类模型服务生效。用底部按钮、方向键 ← / → 或 PageUp / PageDown 翻页。
- 按 ⌘+、⌘− 缩放到整页的 1–4 倍，按 ⌘0 恢复整页。Windows 使用 Ctrl。拖动或滚动任一侧时，两侧一起移动。
- 跳到待翻译的页，会优先从该页向后处理，再回到前面补齐。可暂停、继续或重试失败页。对译文不满意时，点「重新翻译本页」。
- 「复制全部」复制已完成页的译文。「导出」支持译文 PDF、双语 Markdown、仅译文 Markdown 和仅译文纯文本。译文 PDF 的版面与右侧一致。macOS 导出的文件仍含被盖住的原文字，搜索或复制时可能出现；Windows 以原页图像为底。关闭窗口停止处理并清空本次结果，文档翻译不写入历史。

在 macOS 上也可将文字、图片或 PDF 拖到菜单栏图标，拖近屏幕顶部时图标下方会显示提示。文字直接翻译，单张图片执行文字识别和翻译，多张图片或 PDF 进入文档翻译。

### 5. 本地 MCP 服务

TranSnap 内置 MCP 服务，让 Claude Code、Claude 桌面、Codex、Grok、Pi Agent 和 DeepSeek Harness 等客户端看到屏幕、读懂界面并代为操作。客户端通过本地 stdio 助手连接主程序。macOS 助手位于 `TranSnap.app/Contents/MacOS/transnap-mcp`，Windows 助手为安装目录内的 `transnap-mcp.exe`。

<table>
<tr>
<td width="50%" valign="top">

**按界面元素操作**

![按界面元素操作](docs/media/feature-mcp-control.gif)

模型通过界面元素输入文字、发送组合键。「确认后允许」模式会在本次会话首次操控目标应用时请求授权。

</td>
<td width="50%" valign="top">

**按像素坐标操作**

![按像素坐标操作](docs/media/feature-mcp-pixel.gif)

画布这类读不到界面元素的地方，模型按截图坐标点击与拖动。演示画板为录制用示例应用。

</td>
</tr>
</table>

| 工具 | 用法 |
| --- | --- |
| `app` | `list`、`windows`、`displays` 列出应用、窗口或显示器。`open` 启动或激活普通应用，支持后台启动。`quit` 请求正常退出，等待最多 5 秒。 |
| `capture` | 截取显示器、指定窗口或原生分辨率局部区域，返回图片、OCR 文字或两者。 |
| `snapshot` | 读取应用、窗口或子树的无障碍元素引用与位置，支持按角色或文字筛选。 |
| `act` | 通过 `click`、`type_text`、`press_key`、`scroll` 点击、输入、发送组合键或滚动。 |
| `drag` | 按端点平滑拖动，或沿 SVG 路径绘制曲线和多笔画图形。 |

「设置 → 通用 → MCP → 允许操控电脑」提供三档权限。

- **关闭（默认）**。允许列举、截图、OCR 和界面查询。应用启停和输入操作均被拒绝。
- **确认后允许**。每次会话首次打开、退出或操控某个应用时弹窗授权，30 秒无回应自动拒绝。
- **完全允许**。在设置中确认后，操控时跳过逐应用弹窗。调回「确认后允许」或「关闭」立即结束会话。

截图与查询过滤排除应用和敏感应用。系统核心应用禁止退出，退出、注销和强制退出类快捷键受限。操控期间可点预览小窗「停止」或菜单栏、托盘中的「停止操控」。会话最长 30 分钟，空闲 5 分钟自动结束。

接入步骤：

1. 在「设置 → 通用 → MCP」选择所需权限。在 macOS 上，截图、OCR 和界面读取需要相应的屏幕录制或辅助功能授权。
2. 点击「复制客户端配置」，或在「接入平台」卡片点击对应客户端的「安装」：Claude Code、Codex 和 Grok 通过 CLI 注册。Claude 桌面和 Pi Agent 分别在 `claude_desktop_config.json` 和 `~/.pi/agent/mcp.json` 注册 `mcpServers.transnap`。DeepSeek Harness 使用全局 `$DSH_HOME/cordis.patch.yml`，默认位于 `~/.dsh/`。修改这些文件前会将原文件备份为 `.bak`。
3. 移动 App 位置后页面提示「路径已变化」时，点击「重新安装」刷新配置。
4. 使用支持 Agent Skills 的客户端时，将仓库的 `skills/transnap/` 整个目录复制到客户端的技能目录。Pi Agent 也可在仓库根目录直接运行 `pi --skill ./skills/transnap`。连接 MCP 后，在会话中调用 `transnap` Skill，例如「用 TranSnap 在当前画布画一个圆，并截图复核」。坐标换算、双弧画圆及多笔画示例见[配套 Skill](skills/transnap/SKILL.md)。

---

## 从源码构建与打包

Windows x64 的构建、测试与 Inno Setup 打包命令见 [Windows 构建说明](docs/windows.md)。以下步骤适用于 macOS。

### 环境要求
- macOS 26.0 或更高版本（SDK 26+），Apple 芯片 Mac
- Xcode 27+ 与对应 Command Line Tools
- Flutter SDK (macOS 3.50.3 / Windows 3.52.0-0.1.pre beta)（Dart `^3.14.3`）
- 本机登录钥匙串中的 `TranSnap Local Signing` 代码签名证书（配置指南见 [macOS 构建与签名说明](docs/macos.md)）

### 常用命令

```bash
# 拉取依赖
flutter pub get

# 代码检查与 Dart 单元测试
flutter analyze && flutter test

# 构建 macOS 原生调试产物与 Swift 单测目标
xcodebuild build-for-testing -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS,arch=arm64'

# 固定签名打包 Release 版本、校验 ZIP 并安装至 /Applications/TranSnap.app
./scripts/package-and-install-macos.sh
```

> 原生测试默认跳过会显示窗口的用例；需要运行时在 `xcodebuild` 命令前加 `TEST_RUNNER_TRANSNAP_WINDOW_TESTS=1`，期间会显示窗口并可能抢占键盘焦点。

---

## 文档导航

- [macOS 构建、权限与签名](docs/macos.md)：`package-and-install-macos.sh` 流程、权限排查与免弹窗钥匙串授权设置
- [领域术语表](docs/glossary.md)：项目核心概念与规范命名
- [参与贡献](CONTRIBUTING.md)：反馈问题、规格、提交前检查与 Pull Request 约定
- [Windows 构建与实测](docs/windows.md)：自动构建、实测包获取、本机构建与运行要求

---

## 开源许可

TranSnap 以 [Apache License 2.0](LICENSE) 开源。第三方署名与许可见 [NOTICE](NOTICE)。
