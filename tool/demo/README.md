# README 功能动图录制工具

录制 `docs/media/feature-*.gif` 共 8 张功能动图的脚本。应用代码不引用本目录，但本目录需长期保留，不得作为未使用代码删除，规则见 [AGENTS.md](../../AGENTS.md)「代码约定」。录制时由 `demo` 程序驱动真实桌面（鼠标、键盘、TextEdit、已安装的 TranSnap），用 ScreenCaptureKit 录下场景区域，再用 ffmpeg 转成 GIF。

## 前置条件

- TranSnap 已安装并运行，系统与 TranSnap 界面为简体中文（脚本按「文本编辑」「录制」窗口标题、「停止采集」「停止实时翻译」菜单项查找控件）。如需核对录制期间的截图，入口为「历史记录 → 截图」，「设置 → 通用 → 关于 → 开发者模式」中的「记录截图历史」须为开启。
- 运行脚本的终端已获得辅助功能、屏幕录制、输入监控权限。
- TranSnap 设置中三个全局快捷键为 `⌘⇧2`（划词翻译）、`⌘⇧1`（输入翻译）、`⌘⇧3`（区域截图）；场景文件按这三个键码发送按键。
- 场景 c、d、e、f1 使用默认的 12 格常用组，分别按 `2` 打开图形、`5` 翻译文字、`3` 展开录制托盘。按钮坐标按前 11 格可见、`=` 留空计算。修饰键组有可见工具时，按一次 `Tab` 可切换常用与完整工具栏。
- 录制场景 b 时，TranSnap「输入翻译主要语言」应为英文。脚本只触发输入翻译，不修改语言偏好。
- 主显示器使用 1512×982 点的默认缩放（3024×1964 Retina）。场景坐标以主显示器左上角为原点。a–f 的录制区域为 `276,120,960×660`。
- 已安装 `ffmpeg`。
- g、h 场景需要 `pi` 在 `PATH` 中，Pi Agent 已登录 OpenAI Codex，`~/.pi/agent/mcp.json` 的 `mcpServers.transnap` 指向 `TranSnap.app/Contents/MacOS/transnap-mcp`。在 TranSnap 设置的「允许操控电脑」中选择「完全允许」。录制前结束正在进行的电脑操控会话，让下一次会话使用预览浮窗的默认大小和位置。

## 费用与风险

- 录制会真实操作桌面，期间不要碰键盘、鼠标，也不要切换应用。每个场景开始时，脚本等录制程序成为前台，再自动隐藏除录制程序、画板、TextEdit 和 TranSnap 之外的可见普通应用。整批场景结束、失败或按 Ctrl-C 中止后，会恢复录制前可见且仍在运行的这些应用。原先隐藏的应用保持隐藏。
- 翻译场景可能产生 TranSnap 的翻译服务费用。g、h 场景通过 Pi Agent 固定使用 `openai-codex/gpt-6.2-astra`，g 的推理强度为 `high`，h 为 `medium`，可能消耗 OpenAI Codex 额度或产生模型服务费用。

## 目录

| 路径 | 作用 |
| --- | --- |
| `demo.swift` | 录制程序：绘制渐变背景，解释场景文件，发送鼠标与键盘事件，录制区域 |
| `stop.swift` | 通过菜单栏点击 TranSnap 的「停止采集」或「停止实时翻译」 |
| `canvas.swift`、`canvas-Info.plist` | h 场景使用的示例画板应用，构建为 `local.demo.canvas` |
| `scenes/` | 场景文件，每行一个动作 |
| `documents/` | 录制用的 RTF 原件 |
| `mcp/` | g、h 场景调用 Pi Agent 的脚本与输出过滤器 |
| `build.sh` | 编译 `demo`、`stop`、`Canvas.app` 到 `out/bin/` |
| `record.sh` | 依次录制指定场景，输出 `out/<场景>.mov` |
| `make-gif.sh` | 把 `out/*.mov` 转成 `docs/media/feature-*.gif` |
| `out/` | 构建与录制产物，已在 `.gitignore` 中忽略 |

## 场景与动图

| 场景 | 动图 | 内容 |
| --- | --- | --- |
| `a` | `feature-selection-translation.gif` | 划词翻译 |
| `b` | `feature-input-translation.gif` | 在中文回信中三击正文，输入翻译将选中的段落原地替换为英文 |
| `c` | `feature-screenshot-annotation.gif` | 用「图形」的矩形框、箭头与编号模式标注（使用默认模式顺序和可见性） |
| `d` | `feature-text-translation.gif` | 翻译截图文字并按住空格查看原图 |
| `e` | `feature-live-translation.gif` | 实时区域翻译 |
| `f1`、`f2` | `feature-recording.gif` | 录屏、裁剪与导出（两段拼接） |
| `g` | `feature-mcp-control.gif` | Pi Agent 按界面元素操作 TextEdit |
| `h` | `feature-mcp-pixel.gif` | Pi Agent 按画板窗口的截图坐标，用 SVG 曲线画一只浮在水面上的鹈鹕 |

`make-gif.sh` 的参数与动图一一对应：`selection`、`input`、`screenshot`、`text`、`live`、`recording`、`mcp-control`、`mcp-pixel`。

## g、h 的录制布局

| 场景 | 目标窗口 `x,y,宽×高`（点） | Pi Agent 输出窗口 `x,y,宽×高`（点） |
| --- | --- | --- |
| `g` | TextEdit `290,108,826×320` | `290,444,826×304` |
| `h` | 画板 `290,108,620×640` | `930,108,558×328` |

两个场景的录制区域从 `(266,84)` 延伸至屏幕右缘。下缘取主显示器 `visibleFrame` 的下缘再向下 10 点，最远到屏幕底部。`MCPPreview.swift` 将预览浮窗放在 `visibleFrame` 的右下角，默认图像宽 320 点，随目标窗口比例计算高度。录制区域包含预览的操作栏和屏幕内可见的发光边缘。

按 `visibleFrame` 的横向范围 `0–1512` 点、底部为 Dock 预留 `0–120` 点计算，g 的预览浮窗在 TextEdit 与输出窗口右侧，h 的预览浮窗在输出窗口下方，两者均无交叠。

## 用法

```sh
tool/demo/build.sh
tool/demo/record.sh a b c d e f1 f2
tool/demo/record.sh g h
tool/demo/make-gif.sh selection input screenshot text live recording mcp-control mcp-pixel
```

`record.sh` 一次可录多个场景，每个场景之间间隔 1 秒。任一场景失败即停止并返回失败状态。`make-gif.sh` 按各动图记录的裁剪起止时间、倍速、宽度 800、12 帧、160 色调色板转换，直接覆盖 `docs/media` 下对应文件。

## 场景文件格式

`record` 之前的行为准备动作，`record` 与 `end` 之间的行被录制，`end` 之后的行为收尾动作。

| 动作 | 参数 | 作用 |
| --- | --- | --- |
| `open` | 文档名 | TextEdit 已有窗口时中止。每次从 `documents/` 复制原件到 `out/documents/`，覆盖同名副本，再用 TextEdit 以浅色外观打开副本。 |
| `place` | `x y 宽 高` | 摆放 TextEdit 窗口 |
| `move` | `x y` | 移动鼠标 |
| `click` | `x y [次数]` | 点击，次数大于 1 为连击 |
| `drag` | `x1 y1 x2 y2` | 拖动 |
| `scroll` | 数值 | 滚轮，负数向下 |
| `key` | 键码 `[cmd｜cs]` | 按键；`cmd` 为 ⌘，`cs` 为 ⌘⇧ |
| `hold` | 键码 秒数 | 按住指定按键并在指定时间后松开 |
| `type` | 文字 | 逐字输入 |
| `pause` | 秒 | 等待 |
| `stop` | 无 | 运行 `out/bin/stop` |
| `raise` | 无 | 把 TranSnap 宽度 800 的窗口提到前台 |
| `discard` | 无 | 关闭标题以「录制」开头的 TranSnap 窗口 |
| `console` | `x y 宽 高` | 显示 Pi Agent 输出窗口 |
| `agent` | 秒 | 运行 `mcp/agent.sh`（场景 h 为 `mcp/agenth.sh`）。超时或脚本失败时清理整个 Pi 进程组并删除未完成的录像 |
| `canvas`、`uncanvas` | 无 | 启动、退出示例画板 |
| `close` | 无 | 关闭 TextEdit 文档窗口 |

## 代码说明

按项目约定，脚本内不写注释，说明集中在本节。

### demo.swift

运行方式为 `out/bin/demo <首个场景> <tool/demo 目录> [其余场景...]`，由 `record.sh` 调用。

| 部分 | 作用 |
| --- | --- |
| `region`、`allowed` | 根据场景选取录制区域，以及设置允许处于前台的应用 Bundle ID |
| `fail`、`guardFront` | 中止时删除未完成的 `.mov`。每次鼠标或键盘动作前检查前台应用是否允许操控 |
| `move`、`click`、`drag`、`scroll` | 用 CGEvent 发送鼠标事件；`move` 以平滑曲线移动，约 60 帧每秒 |
| `key`、`type` | 发送按键（键码加修饰键）与逐字输入 Unicode 文字 |
| `place`、`attr` | 通过辅助功能接口摆放 TextEdit 当前窗口的位置和大小 |
| 背景窗口 | 全屏渐变背景，遮住桌面上与演示无关的内容 |
| `open`、`quitIdleTextEdit`、`quitDoc` | 以浅色外观打开文档、录制前关闭空闲的 TextEdit、收尾时关闭文档 |
| `record` | 根据主显示器 ID 启动 ScreenCaptureKit 录制 `region`，执行 `record` 与 `end` 之间的动作后停止并写入 `out/<场景>.mov` |
| `showConsole`、`runAgent` | g、h 场景的输出窗口和 Pi 脚本入口。输出逐行追加，窗口自动滚动到最新一行 |

### stop.swift

通过辅助功能打开 TranSnap 的菜单栏菜单，点击「停止采集」或「停止实时翻译」；两项都不存在时关闭菜单并以状态 1 退出。

### make-gif.sh

| 函数 | 参数 | 作用 |
| --- | --- | --- |
| `mp4` | 场景、起点秒、终点秒、帧率、倍速 | 裁剪 `.mov` 并按倍速加速，缩放到宽 800，编码为中间 MP4 |
| `togif` | 场景、时长秒、输出路径 | 中间 MP4 转 GIF：12 帧、160 色调色板、Bayer 抖动 |
| `conv` | 场景、起点、终点、倍速、输出路径 | 一步完成裁剪、加速、缩放与转 GIF。终点留空时读到录制结束 |
| `recording` | 无 | f1、f2 两段分别裁剪后拼接，再转成一张 GIF |
| `mcp-control`、`mcp-pixel` | 无 | 完整保留录制区域和从开场到模型结果的时间范围，以 2 倍速转换 |

### mcp/

| 文件 | 作用 |
| --- | --- |
| `agent.sh`、`agenth.sh` | 以固定提示词调用 Pi CLI。g 场景操作 TextEdit。h 场景列出窗口、截取一次画板，从截图中选 4–5 种颜色画水面上的鹈鹕。每色点一次色块，用一次 SVG 拖绘画完全部同色线条，优先用 4 色，共 10 次工具调用。 |
| `filter-control.py`、`filter-pixel.py` | 把 Pi 的流式 JSON 输出整理成工具调用、结果标记和模型结语。工具调用失败、没有结果、尚有未完成调用或缺少结语时返回失败。g 将所有工具结果写入 `out/g.log`，h 将失败结果写入 `out/h.log` |

### 场景中用到的键码

| 键码 | 按键 |
| --- | --- |
| 18、19、20 | 1、2、3（与 `cs` 组合即 ⌘⇧1、⌘⇧2、⌘⇧3 全局快捷键） |
| 23 | 5 |
| 49 | 空格（按住查看原图） |
| 53 | Esc |

## 已知限制

- `make-gif.sh` 中 a、b、c、f1、f2 的起始裁剪点（1.2 秒、1.0 秒）是按旧录制方式的启动延迟确定的；d、e 为 0.5 秒。重新录制 a、b、c、f1、f2 后需先抽帧确认起点再转换。
- 场景坐标针对录制时的窗口布局，TranSnap 界面改版后需重新对点位。
