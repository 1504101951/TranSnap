# README 功能动图录制工具

录制 `docs/media/feature-*.gif` 共 8 张功能动图的脚本。录制时由 `demo` 程序驱动真实桌面（鼠标、键盘、TextEdit、已安装的 TranSnap），用 ScreenCaptureKit 录下固定区域，再用 ffmpeg 转成 GIF。

## 前置条件

- TranSnap 已安装并运行，系统与 TranSnap 界面为简体中文（脚本按「文本编辑」「录制」窗口标题、「停止采集」「停止实时翻译」菜单项查找控件）。
- 运行脚本的终端已获得辅助功能、屏幕录制、输入监控权限。
- TranSnap 设置中三个全局快捷键为 `⌘⇧2`（划词翻译）、`⌘⇧1`（输入翻译）、`⌘⇧3`（区域截图）；场景文件按这三个键码发送按键。
- 主显示器是 1512×982 点的默认缩放（3024×1964 Retina）；场景坐标为该屏幕的绝对坐标，录制区域 a–f 为 `276,120,960×660`，g、h 为 `276,36,960×730`。
- 已安装 `ffmpeg`。
- g、h 场景另需：`grok` 在 `PATH` 中并已登录；Grok CLI 已配置名为 `transnap` 的 MCP 服务（`TranSnap.app/Contents/MacOS/transnap-mcp`）；TranSnap 设置中开启「允许操控电脑」。MCP 授权面板在每次会话首次操作某个应用时弹出，需要用户在场，在 30 秒内点一次允许。

## 费用与风险

- 录制会真实操作桌面，期间不要碰键盘和鼠标。脚本在前台应用不是 TextEdit、TranSnap、画板时立即中止。
- 场景会调用 TranSnap 当前选用的翻译服务，可能产生费用；g、h 场景还会调用 Grok 模型。

## 目录

| 路径 | 作用 |
| --- | --- |
| `demo.swift` | 录制程序：绘制渐变背景，解释场景文件，发送鼠标与键盘事件，录制区域 |
| `stop.swift` | 通过菜单栏点击 TranSnap 的「停止采集」或「停止实时翻译」 |
| `canvas.swift`、`canvas-Info.plist` | g、h 场景使用的示例画板应用，构建为 `local.demo.canvas` |
| `scenes/` | 场景文件，每行一个动作 |
| `documents/` | 场景中用 TextEdit 打开的 RTF 文档 |
| `mcp/` | g、h 场景调用 Grok 的脚本与输出过滤器 |
| `build.sh` | 编译 `demo`、`stop`、`Canvas.app` 到 `out/bin/` |
| `record.sh` | 依次录制指定场景，输出 `out/<场景>.mov` |
| `make-gif.sh` | 把 `out/*.mov` 转成 `docs/media/feature-*.gif` |
| `out/` | 构建与录制产物，已在 `.gitignore` 中忽略 |

## 场景与动图

| 场景 | 动图 | 内容 |
| --- | --- | --- |
| `a` | `feature-selection-translation.gif` | 划词翻译 |
| `b` | `feature-input-translation.gif` | 输入翻译原地替换 |
| `c` | `feature-screenshot-annotation.gif` | 截图框选与标注 |
| `d` | `feature-text-translation.gif` | 翻译截图文字 |
| `e` | `feature-live-translation.gif` | 实时区域翻译 |
| `f1`、`f2` | `feature-recording.gif` | 录屏、裁剪与导出（两段拼接） |
| `g` | `feature-mcp-control.gif` | Grok 按界面元素操作 TextEdit |
| `h` | `feature-mcp-pixel.gif` | Grok 按像素坐标在画板上绘图 |

`make-gif.sh` 的参数与动图一一对应：`selection`、`input`、`screenshot`、`text`、`live`、`recording`、`mcp-control`、`mcp-pixel`。

## 用法

```sh
tool/demo/build.sh
tool/demo/record.sh a b c d e f1 f2
tool/demo/record.sh g h
tool/demo/make-gif.sh selection input screenshot text live recording mcp-control mcp-pixel
```

`record.sh` 一次可录多个场景，每个场景之间间隔 1 秒；任一场景失败即停止。`make-gif.sh` 按各动图记录的裁剪起止时间、倍速、宽度 800、12 帧、160 色调色板转换，直接覆盖 `docs/media` 下对应文件。

## 场景文件格式

`record` 之前的行为准备动作，`record` 与 `end` 之间的行被录制，`end` 之后的行为收尾动作。

| 动作 | 参数 | 作用 |
| --- | --- | --- |
| `open` | 文档名 | 用 TextEdit（浅色外观）打开 `documents/` 下的文档；TextEdit 已有窗口时中止 |
| `place` | `x y 宽 高` | 摆放 TextEdit 窗口 |
| `move` | `x y` | 移动鼠标 |
| `click` | `x y [次数]` | 点击，次数大于 1 为连击 |
| `drag` | `x1 y1 x2 y2` | 拖动 |
| `scroll` | 数值 | 滚轮，负数向下 |
| `key` | 键码 `[cmd｜cs]` | 按键；`cmd` 为 ⌘，`cs` 为 ⌘⇧ |
| `type` | 文字 | 逐字输入 |
| `pause` | 秒 | 等待 |
| `stop` | 无 | 运行 `out/bin/stop` |
| `raise` | 无 | 把 TranSnap 宽度 800 的窗口提到前台 |
| `discard` | 无 | 关闭标题以「录制」开头的 TranSnap 窗口 |
| `console` | `x y 宽 高` | 显示 Grok 输出窗口 |
| `grok` | 秒 | 运行 `mcp/grok.sh`（场景 h 为 `mcp/grokh.sh`），超过秒数则终止 |
| `canvas`、`uncanvas` | 无 | 启动、退出示例画板 |
| `close` | 无 | 关闭 TextEdit 文档窗口 |

## 代码说明

按项目约定，脚本内不写注释，说明集中在本节。

### demo.swift

运行方式为 `out/bin/demo <场景> <tool/demo 目录>`，由 `record.sh` 调用。

| 部分 | 作用 |
| --- | --- |
| `region`、`allowed` | 录制区域（按场景选两种尺寸之一），以及录制期间允许处于前台的应用 Bundle ID |
| `fail`、`guardFront` | 中止录制：结束录屏进程并删除未完成的 `.mov`；每次鼠标或键盘动作前检查前台应用，不在 `allowed` 中即中止 |
| `move`、`click`、`drag`、`scroll` | 用 CGEvent 发送鼠标事件；`move` 以平滑曲线移动，约 60 帧每秒 |
| `key`、`type` | 发送按键（键码加修饰键）与逐字输入 Unicode 文字 |
| `place`、`attr` | 通过辅助功能接口摆放 TextEdit 当前窗口的位置和大小 |
| 背景窗口 | 全屏渐变背景，遮住桌面上与演示无关的内容 |
| `open`、`quitIdleTextEdit`、`quitDoc` | 以浅色外观打开文档、录制前关闭空闲的 TextEdit、收尾时关闭文档 |
| `record` | 启动 ScreenCaptureKit 录制 `region`，执行 `record` 与 `end` 之间的动作后停止并写入 `out/<场景>.mov` |
| `showConsole`、`runGrok` | g、h 场景：显示一个输出窗口，运行 Grok 脚本并把过滤后的输出逐行显示，超时即终止 |

### stop.swift

通过辅助功能打开 TranSnap 的菜单栏菜单，点击「停止采集」或「停止实时翻译」；两项都不存在时关闭菜单并以状态 1 退出。

### make-gif.sh

| 函数 | 参数 | 作用 |
| --- | --- | --- |
| `mp4` | 场景、起点秒、终点秒、帧率、倍速 | 裁剪 `.mov` 并按倍速加速，缩放到宽 800，编码为中间 MP4 |
| `togif` | 场景、时长秒、输出路径 | 中间 MP4 转 GIF：12 帧、160 色调色板、Bayer 抖动 |
| `conv` | 场景、起点、终点、倍速、输出路径 | 一步完成裁剪、加速、缩放与转 GIF |
| `recording` | 无 | f1、f2 两段分别裁剪后拼接，再转成一张 GIF |
| `mcp-control`、`mcp-pixel` | 无 | 前段（等待模型思考）快放、后段（实际操作）慢放，并裁掉顶部输出窗口标题栏 |

### mcp/

| 文件 | 作用 |
| --- | --- |
| `grok.sh`、`grokh.sh` | 以固定提示词和规则调用 Grok CLI，只允许 TranSnap MCP 的少数工具；g 场景操作 TextEdit，h 场景在画板上按坐标绘图 |
| `filter-control.py`、`filter-pixel.py` | 把 Grok 的流式 JSON 输出整理为「工具名 + 参数」与完成或失败标记；g 场景每次工具调用的结果写入 `out/g.log`，h 场景只把失败的调用写入 `out/h.log` |

### 场景中用到的键码

| 键码 | 按键 |
| --- | --- |
| 18、19、20 | 1、2、3（与 `cs` 组合即 ⌘⇧1、⌘⇧2、⌘⇧3 全局快捷键） |
| 23 | 5 |
| 48 | Tab |
| 53 | Esc |

## 已知限制

- `make-gif.sh` 中 a、b、c、f1、f2 的起始裁剪点（1.2 秒、1.0 秒）是按旧录制方式的启动延迟确定的；d、e 为 0.5 秒。重新录制 a、b、c、f1、f2 后需先抽帧确认起点再转换。
- 场景坐标针对录制时的窗口布局，TranSnap 界面改版后需重新对点位。
