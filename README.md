<p align="center"><img src="docs/media/app-icon.png" width="128" height="128" alt="TranSnap"></p>

# TranSnap

[中文](README.md) | [English](README.en.md)

**TranSnap** 是一款面向 **macOS 26+** 的桌面效率工具，集成了全局选区翻译与屏幕采集套件。应用采用 Flutter/Dart 实现界面与业务编排，由 Swift 原生层提供非激活悬浮面板、`macOS 26+` 液态玻璃材料与系统级屏幕采集能力。

> 当前版本专注于 **macOS 26+（Darwin 25+）**，仅支持 Apple 芯片（arm64）Mac。

![TranSnap 功能演示](docs/media/transnap-intro.gif)

## 目录

- [快速开始](#快速开始)
  - [安装与运行](#安装与运行)
  - [默认全局快捷键](#默认全局快捷键)
- [功能介绍](#功能介绍)
- [核心能力](#核心能力)
  - [全局选区翻译与写作助手](#1-全局选区翻译与写作助手)
  - [屏幕采集、标注与实时翻译](#2-屏幕采集标注与实时翻译)
  - [本地 MCP 服务](#3-本地-mcp-服务)
- [从源码构建与打包](#从源码构建与打包)
- [文档导航](#文档导航)
- [开源许可](#开源许可)

---

## 快速开始

### 安装与运行
1. 在终端执行以下命令，安装或更新到最新版本（需要 Apple 芯片、macOS 26 及以上）。命令会校验下载文件与签名，自动关闭正在运行的 TranSnap（如有未保存的录屏或长截图请先保存），安装到 `/Applications/TranSnap.app` 后自动打开，已授予的权限在更新后继续有效：

```bash
curl -fsSL https://raw.githubusercontent.com/1504101951/TranSnap/main/scripts/install.sh | bash
```

2. 也可以从 GitHub Releases 下载 `TranSnap.zip`，解压后将 `TranSnap.app` 移到固定路径 `/Applications/TranSnap.app`，或自行通过打包脚本完成签名安装。
3. 用浏览器下载的应用使用本地证书签名，未经 Apple 公证，首次打开会被系统拦截。点「完成」关闭提示，打开「系统设置 → 隐私与安全性」，在「安全性」一栏点 TranSnap 旁的「仍要打开」，输入登录密码后再点「仍要打开」。也可以在终端移除下载隔离标记后直接打开：

```bash
xattr -dr com.apple.quarantine /Applications/TranSnap.app
```

首次运行请在顶部菜单栏或「设置 → 通用 → 权限与启动」按指引授予**辅助功能**与**屏幕录制**权限。

### 默认全局快捷键
| 动作 | 默认快捷键 |
| --- | --- |
| 翻译当前选区 | `⌃ + ⌥ + T` |
| 替换选中文本 / 翻译选区内容 | `⌃ + ⌥ + R` |
| 区域截图与采集 | `⌃ + ⌥ + S` |

所有快捷键均可在「设置 → 翻译 → 快捷键」与工具栏设置中自定义。

---

## 功能介绍

<table>
<tr>
<td width="50%" valign="top">

**划词翻译**

![划词翻译](docs/media/feature-selection-translation.gif)

选中文字按全局翻译快捷键，译文卡片在选区旁弹出，不抢来源窗口焦点，`Esc` 收起。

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

框选区域后按数字键选工具，连按两次 `Tab` 展开完整工具栏，画框、箭头与编号。

</td>
<td width="50%" valign="top">

**翻译截图文字**

![翻译截图文字](docs/media/feature-text-translation.gif)

本地识别选区文字，译文按段落盖在原文位置。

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

### 1. 全局选区翻译与写作助手
- **即时划词与快捷键唤起**：在任意应用中选中文本，或按下全局快捷键，不抢占来源窗口焦点，在选区附近弹出翻译卡片。
- **四种文本模式**：支持**翻译**、**润色**、**纠错**与**解释**，可在卡片内一键切换模式或临时切换翻译服务。
- **自适应卡片布局**：句段采用**双语对照**（左原右译、逐段对齐），单词采用**词典**布局；内置系统离线语音朗读（TTS）与**生词本**收藏。
- **输入直译与原地替换**：在可编辑输入框中触发快捷键，译文完成后直接替换原文；失败时原文不变，并在选中文字附近说明原因。
- **多引擎服务**：内置 Apple 原生离线翻译与网页端免配置翻译，同时支持配置 OpenAI 兼容接口及主流云翻译 API（按需配置凭据与术语表）。

### 2. 屏幕采集、标注与实时翻译
- **截图与标注编辑**：内置精准选区框选、矩形/椭圆/箭头/直线、画笔/荧光笔/马赛克、序号标记、文本、取色器、标尺、贴纸及渐变美化背景；可置顶为桌面**贴图**，或直接执行本地 **OCR 文档识别**与二维码/条码解析。
- **自定义工具栏**：每次截图先显示常用工具栏，最多 6 个工具，按数字键 `1–6` 选用；双击工具栏左侧的拖动区域或连按两次 `Tab` 展开完整工具栏，其余工具按修饰键分组（默认 `⌘`、`⌥`），每个工具只有一个键位。在设置中可拖拽排布、设置子菜单与修饰键分组。
- **屏幕录制与导出**：支持区域、窗口或应用维度录制与延时倒计时；录制完成后在统一结果窗内裁剪片段，导出 **MP4**、**GIF**、**APNG** 或 **WebM**。
- **滚动长截图与历史合图**：支持手动及自动辅助滚屏拼接长图，在「截图历史」中支持勾选多图纵向/横向拼接、拆分及逐像素差异比较。
- **实时区域翻译**：持续追踪屏幕选区或指定窗口内的画面文字，将翻译结果实时叠加于选区之上；画面不变时不重复识别。

### 3. 本地 MCP 服务

TranSnap 内置 MCP 服务，让 Claude Code、Claude 桌面、Codex、Grok、Pi Agent 和 DeepSeek Harness 等客户端看到屏幕、读懂界面并代为操作。服务以本地 stdio helper（`TranSnap.app/Contents/MacOS/transnap-mcp`）运行，只接受本应用签名的 helper 连接。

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

「设置 → MCP → 允许操控电脑」提供三档权限。

- **关闭（默认）**。允许列举、截图、OCR 和界面查询。应用启停和输入操作均被拒绝。
- **确认后允许**。每次会话首次打开、退出或操控某个应用时弹窗授权，30 秒无回应自动拒绝。
- **完全允许**。在设置中确认后，操控时跳过逐应用弹窗。调回「确认后允许」或「关闭」立即结束会话。

截图与查询过滤排除应用和敏感应用。系统核心应用禁止退出，退出、注销和强制退出类快捷键受限。操控期间可点菜单栏「停止操控」。授予辅助功能权限后，在其他应用中按 `Esc` 也可停止。会话最长 30 分钟，空闲 5 分钟自动结束。

接入步骤：

1. 在「设置 → MCP」选择所需权限。截图、OCR 和界面读取仍使用 macOS 对 TranSnap 的屏幕录制或辅助功能授权。
2. 点击「复制客户端配置」，或在「接入平台」卡片点击对应客户端的「安装」：Claude Code、Codex 和 Grok 通过 CLI 注册。Claude 桌面和 Pi Agent 分别在 `claude_desktop_config.json` 和 `~/.pi/agent/mcp.json` 注册 `mcpServers.transnap`。DeepSeek Harness 使用全局 `$DSH_HOME/cordis.patch.yml`，默认位于 `~/.dsh/`。修改这些文件前会将原文件备份为 `.bak`。
3. 移动 App 位置后页面提示「路径已变化」时，点击「重新安装」刷新配置。
4. 使用支持 Agent Skills 的客户端时，将仓库的 `skills/transnap/` 整个目录复制到客户端的技能目录。Pi Agent 也可在仓库根目录直接运行 `pi --skill ./skills/transnap`。连接 MCP 后，在会话中调用 `transnap` Skill，例如「用 TranSnap 在当前画布画一个圆，并截图复核」。坐标换算、双弧画圆及多笔画示例见[配套 Skill](skills/transnap/SKILL.md)。

---

## 从源码构建与打包

### 环境要求
- macOS 26.0 或更高版本（SDK 26+），Apple 芯片 Mac
- Xcode 27+ 与对应 Command Line Tools
- Flutter SDK（Dart `^3.13.2`）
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

- [系统架构说明](docs/architecture.md)：Dart 与各平台原生层的职责划分、通道协议与多引擎窗口模型
- [macOS 构建、权限与签名](docs/macos.md)：`package-and-install-macos.sh` 流程、权限排查与免弹窗钥匙串授权设置
- [领域术语表](docs/glossary.md)：项目核心概念与规范命名
- [参与贡献](CONTRIBUTING.md)：反馈问题、规格、提交前检查与 Pull Request 约定
- [Windows 构建与实测](docs/windows.md)：自动构建、实测包获取、本机构建与运行要求

---

## 开源许可

TranSnap 以 [Apache License 2.0](LICENSE) 开源。第三方署名与许可见 [NOTICE](NOTICE)。
