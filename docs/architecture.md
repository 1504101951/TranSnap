# TranSnap 系统架构

**TranSnap** 采用 **Flutter/Dart + 平台原生宿主** 双层架构，macOS 宿主为 Swift，Windows 宿主为 C++/WinRT：
- **Dart 层**：承载多窗口 UI、翻译编排、历史/生词本、截图标注与编辑文档状态，以及设置事务与校验。
- **Swift 原生层**：负责 macOS 系统权限、全局事件监控、非激活悬浮面板、ScreenCaptureKit 采集与编码、Vision OCR / 条码识别、系统翻译 / 语音朗读，以及液态玻璃材料桥接。
- **Windows 原生层**：负责托盘、设置与历史窗口、低级钩子与 UI Automation 选区读取、非激活浮层、全局快捷键、输入替换、凭据管理器、朗读、屏幕采集、OCR、视频编解码与本地 MCP。启动时上报能力清单，Dart 按清单隐藏未提供的入口。模块清单见 [windows/runner](../windows/runner/)。

> 协议约束：跨模块通道名、方法名、偏好键、错误码与枚举在 Dart 端集中定义于 `lib/src/common/constants/`，在 Swift 端统一定义于 `macos/Runner/Common/Constants.swift`，在 Windows 端统一定义于 `windows/runner/protocol.h`，各端字面量保持严格一致。

---

## 一、多引擎与进程窗口模型

### 1. 主引擎与附属引擎分工
| 窗口 / 模块 | 引擎归属 | 说明 |
| --- | --- | --- |
| 选区划词 / 翻译浮层 / 输入替换气泡 | 主引擎（`TranSnapApp`） | 持有唯一偏好状态、当前 `SelectionSession`、主翻译队列与实时翻译 `LiveRegionSession` |
| 设置窗口（`settingsMain`） | 独立附属引擎 | 配置变更经 `transnap/settings` 提交到主引擎。macOS 关闭后 30 秒内复用，确认保存完成且没有冲突、草稿或编辑操作后回收。重建时通过 `settingsWindowState` 恢复本次运行中的子页、语言选项卡和滚动位置 |
| 权限向导（`permissionWizardMain`） | 独立附属引擎 | 独立引导权限授权；授权完成直接进入主应用状态 |
| 历史记录窗口（`historyMain`） | 独立附属引擎 | 分段依次为「翻译」「生词本」「截图」「录音」。录音只响应录音数据变化 |
| 截图与图片编辑（`screenshotMain`） | 独立附属引擎 | 承载 `ScreenshotApp` 画布与工具栏，文字识别与贴图等系统调用经控制器路由 |
| 采集控制与结果窗（`captureMain`） | 独立附属引擎 | 承载录制悬浮四气泡控制条，以及视频与长截图结果窗。macOS 根据 `previewCaptureTarget` 的 `expanded` 字段在展开录制目标时预热，窗口隐藏且连续空闲 10 秒后回收。目标展开、采集准备、录制、暂停、长截图、预览、导出及实时翻译期间保留引擎 |
| 实时字幕（`captionMain`） | 独立附属引擎 | 显示最近两句和识别状态，调整来源、语言和显示模式 |
| 录音详情（`meetingMain`） | 独立附属引擎 | 展示播放条、转写和总结，原生宿主管理播放器 |
| 文档翻译（`documentMain`） | 独立附属引擎 | 选择页范围、逐页读取、对照与导出，关闭时取消翻译 |

### 2. 请求路由与数据唯一所有权
- Swift 侧所有附属窗口由 `WindowEngine.start` 统一创建引擎、安装通道与注册原生玻璃平台视图。
- `MacPlatformBridge.routeWindowRequest` 路由规则：**优先交由当前控制器处理本地系统能力，未实现的方法转发至主 Dart 引擎**，保证偏好写入、翻译服务调用与历史持久化只有一个写入源头。
- Windows 侧由 `AuxiliaryWindow` 创建 `FlutterViewController`，经 `windowReady` 握手后显示窗口。控制器优先处理自身通道，其余请求交给 `PlatformBridge`。采集从预热起复用同一引擎，空闲 10 秒后释放，活动采集、未处理结果和导出期间保留。
- macOS 独立窗口通过 `transnap/appearance` 通道接收来自 `NativeGlassFactory` 的外观快照（浅/深外观、`accentLight`/`accentDark` 系统强调色、透明度等）。

---

## 二、核心通道与原生服务清单

### 1. 平台通道（`lib/src/common/constants/protocol/channel_names.dart` ↔ `AppConstants`）
- `transnap/platform` & `transnap/platform/events`：主引擎核心请求（能力声明、权限、选区读取、替换输入、浮层尺寸与显隐、系统翻译、语音朗读、历史读写、热键状态、性能打点）。
- 能力声明：原生以 `capabilities` 上报支持的能力（`PlatformCapability`：系统翻译、词典、权限、截图、录制、MCP、预设快捷键）；主引擎、设置窗口与历史窗口启动时读取，按声明隐藏不支持的入口，内置翻译服务由 `ServiceConfig.builtins` 按能力列出，首项为默认服务。macOS 上报全部能力。
- 快捷键表示：全局翻译、输入翻译、区域截图快捷键在偏好中各存为 `{key, modifiers, label}`，`key` 为 W3C UI Events `code` 键名（如 `KeyT`、`Digit1`），`modifiers` 为 `control`、`alt`、`shift`、`meta` 名称列表；截图工具栏列的组合同样以名称列表保存。Dart 端以 `Shortcut` 记录与 `ShortcutModifiers` 位（control 1、alt 2、shift 4、meta 8）校验与比较；原生端以 `ShortcutNames` 在键名与本平台键码、修饰键之间转换。macOS 启动时把以键码保存的旧偏好规范化一次，并在 `loadSettings` 为缺失的快捷键补上默认值；Windows 不补，缺失即未设置。`AppSettings` 的快捷键可空，未设置的不写入偏好、不参与校验；没有「预设快捷键」能力时设置页提供「清除」。键帽与校验说明按平台显示修饰键名称。
- 界面字体：`FontSet`（8 套组合）与 `FontFile`（字体文件的下载地址、字节数、SHA-256）定义在 `font_sets.dart`。「中性」与各组合的名称子集字体作为 Flutter 资源随包分发，其余文件由主引擎 `FontLibrary` 下载到应用数据目录 `Fonts`：逐文件校验后原子移入，可取消、可卸载，启动时校验所选组合的文件，不符则切回「中性」。主引擎经 `publishFontState` 发布所选组合、各角色文件、已下载文件与进度。macOS 的 `AppFonts` 通过 Core Text 在进程内注册字体，切换组合时注销不再使用的下载字体。外观快照中的 `fontFamilies` 按下载文件名提供已核对文件路径的字体族，各 Flutter 引擎直接共用。Windows 和 macOS 无法匹配的下载文件由各引擎的 `FontRegistry` 经 `FontLoader` 加载。主题按界面、标题角色设置字体族，正文经 `GlassFonts.bodyFor` 取用，日文、韩文、繁体中文正文的汉字回退系统字体。macOS 原生端使用同一组字体，为悬停提示、输入进度与失败气泡、录制提示、实时翻译盖层、MCP 授权面板、菜单栏与贴图菜单以及本应用提示框提供字体；系统绘制的文件面板与通知保持系统字体。
- `transnap/settings`：设置页面草稿读取与序列化自动保存；侧边栏底部「在 GitHub 点星」经 `openLink` 交由原生校验 http/https 后用默认浏览器打开。
- 截图与打开图片的识别文字通过宿主把文字、码及截图 ID 传给主引擎的 `SelectionSession`。翻译卡片按 Markdown 展示识别结果，只有码时仅展示列表。此来源不写入翻译历史。
- `transnap/screenshot`：截图快照、本地图片导入、OCR/条码、图内段落翻译、贴图、标注保存与确认操作。
- `transnap/capture` & `transnap/capture_video_preview`：录制/长截图会话控制、实时帧预览与结果导出。
- `transnap/appearance`：跨引擎实时外观与强调色快照广播。
- `transnap/window_startup`：附属窗口首帧就绪握手。

### 2. Swift 原生核心模块（`macos/Runner/`）
- **选区与输入替换**：`SelectionMonitor` 上报指针按下、抬起与按键逻辑键名，主引擎 `SelectionGestureDetector`（Dart）返回划词手势；`TextSelectionContext` 把辅助功能角色归为四类上下文，macOS 主动翻译由 `AccessibilitySelection` 优先复制纯文本，排除文件对象，复制未取得文字或安全输入开启时读取辅助功能选区；复制逐次执行，会话取消后仍完成还原，还原后短时间内再次出现相同文字时再次还原。输入替换由主引擎 `SelectionContext`（Dart）判定是否补充复制及是否采用复制结果；语言识别由原生返回候选语言、主引擎 `LanguageDetection`（Dart）判定；输入翻译的粘贴目标由原生上报焦点事实与可写输入框数量、主引擎 `PasteTarget`（Dart）判定；输入替换时保持来源焦点并记录阶段耗时（`os_log` `subsystem=TranSnap`、`category=Performance`）。
- **浮层与贴图**：`OverlayPanel` 管理非激活面板防抢焦定位与淡入/缩放；`PinOverlayController` 管理多个独立置顶贴图的命中、拖动与 Esc 单窗关闭。
- **采集与导出流水线**：
  - `ScreenCaptureService`：ScreenCaptureKit 截图、图像解码、Vision 文档 OCR（保留表格/列表 Markdown 结构）与并行二维码/条码解码。
  - `MediaCaptureService` + `ApplicationRecorder`：区域/窗口/应用多屏合成录制与音频静音编码，启动耗时记入 `subsystem=TranSnap`、`category=CaptureStartup`。
  - `GIFExporter` & `WebMExporter`：基于裁剪起止时间生成有限宽高 GIF/APNG 或无窗口 WebKit VP8 WebM（保证源帧时间戳与丢帧报错）。
  - `ScrollStitcher` 和 `AutoScroll` 提取像素样本、写入拼接图、读写辅助功能滚动条并发送方向键。
  - `ScreenshotComposer`：截图历史多图原始像素拼接、拆分与逐像素差异比较。
  - `ScreenshotStorage`：统一管理 `~/Library/Application Support/TranSnap/` 下分类日期目录与防重名写入。
  - `RecordingClickOverlay`：采集期间透明点击穿透层，绘制光学点击波纹与拖动轨迹。
  - `LiveRegionCapture` & `LiveRegionCoordinator`：实时区域画面采集（画面不变时跳过识别）、段落按阅读顺序回传与原位译文叠加渲染；OCR 结果以 `ScreenCaptureService.OCRBlock` 流转（段落位置及按空白与字符类别切出的分段位置），只在 Flutter 通道出口转为字典。
- **系统服务**
  - `SystemTranslationService` 执行系统翻译、按请求 ID 取消翻译并检查离线语言包。语言包确认已安装后重试时使用新会话。
  - `TranslationSessionPool` 按源语言、目标语言和翻译策略复用空闲会话。每个在途请求独占一个会话，无匹配时按需创建。仅成功返回完整译文的会话可归还，取消或失败的会话不再复用。池内最多保留 4 个空闲会话，超出时淘汰最早归还的一个。该上限不限制在途请求数。
  - `SpeechService` 负责离线语音朗读。朗读请求在播放结束、取消或失败时完成。翻译卡片只根据当前请求显示声波，切换原文与译文时忽略旧请求的完成通知。

### 3. 声音采集与录音存储

主引擎的 `SpeechCoordinator` 协调字幕与录音。每个声音来源只采集一次，按订阅分别暂停与结束。macOS 用 ScreenCaptureKit 和 AVAudioEngine 取音，实时识别按输入格式持续转换为 SpeechAnalyzer 接受的格式，保留跨音频块的重采样状态。Windows 用 WASAPI 麦克风与回环输入，实时和已保存的音频均转为 16 kHz 单声道 PCM，由 sherpa-onnx 的 Silero VAD 按停顿或 5 秒上限切句、SenseVoice int8 逐句识别。OpenAI 转录取服务列表中首个 openai 类型服务的地址和凭据，按 multipart/form-data 向其 /audio/transcriptions 提交 WAV、语音模型和语言。默认模型 gpt-transcribe 使用 languages[]，其他模型使用 language。

`RecordingSession` 保存计时与分段状态。应用数据目录的 `Recordings` 保存 48 kHz AAC 的 M4A 文件，双声道左麦克风、右系统声音，单路录音为单声道。`MeetingStore` 先落盘，再在同一 SQLite 事务写入 `meetings`、`meeting_segments`，失败清理新文件。`MeetingJobs` 按时间段和声道续转，`meeting_summaries` 独立保存总结。`recordingsChanged` 只通知录音相关界面。设置的「录音」子页从 `speechState` 读取占用空间与按开始时间、ID 倒序取出的最近 3 条，收到变更后刷新。「全部录音」通过 `showRecordings` 在历史记录窗口就绪时选中「录音」。手动停止成功后按录音 ID 打开详情，后台转写独立推进。总结服务按所选 ID、默认服务 ID、服务列表顺序，从可生成总结的模型服务中选取。无可用服务时保留自动总结偏好，录音和重新转写均不安排新总结。后台处理只读取仍有待办的录音，手动重试、重做和查看详情可读取已完成的录音。

说话人区分按录音和声道独立运行。macOS 使用 FluidAudio，优先从签名应用内的 `Contents/Resources/FluidAudio/` 读取 4 个编译模型与声纹参数。Windows 使用 sherpa-onnx。Dart 按重叠时长匹配，按首次发言顺序编号。`SpeechModels` 依据 `models-v1` 的 `models.json` 校验下载大小和 SHA-256，和界面字体共用 `VerifiedDownload`。Windows 识别模型的发布清单通过结构校验后，随未完成下载保存在暂存目录。下载中断后重启仍可按这份清单续传或离线导入。导入只读取原始模型文件，不采纳外部文件夹里的清单。保留源文件，只激活校验完整的一组模型。下载和导入的模型保存在 `SpeechModels` 目录内，内置模型只读。

### 4. 文档翻译与注音

macOS 用 PDFKit 取文字层的行与位置，将裁剪和旋转后的页面坐标换算为左上角原点的图像像素，按 Windows 的段落规则合并折行。无文字层的页和图片使用截图的段落识别。Windows 用 Windows.Data.Pdf 渲染 PDF 后执行段落识别。表格按行处理。

`readDocumentPage` 返回识别尺寸和带像素矩形的段落，识别图随请求释放。`renderDocumentPage` 根据页码和长边像素数单独返回显示图。macOS 在同一个文档读取器内串行访问 PDF，页面绘制完成后单独编码 PNG。当前页可在旧邻页的渲染请求尚未结束时发起请求，同一时间最多处理两个显示图请求。相同页码和分辨率的在途请求可复用，离开预渲染范围的结果直接释放。两侧共用解码图，按宽 × 高 × 4 计入 500 MB 的最近最少使用缓存。当前页和相邻预渲染页受保护，放大图长边不超过 3072 像素，仅为当前页保留。每段译文按原图坐标定位，使用截图的盖层、字号适配与逐字显影。

跳到待处理页时，从该页往后处理，再补前面未完成的页。提取中的页和已提取、待翻译的页合计最多两页。跳页后有空位就提取新页，无需等待旧的预取任务完成。完成页按原始页序复制或导出，关闭时取消会话并释放译文与显示图。`DocumentSession` 按页处理，`DocumentTranslator` 和 `CaptionSession` 分别使用独立的 `LiveRegionSession`，沿用分段语言判断、术语表、批次间隔和并发上限。单段与整屏语言判断的输入相同时，同批次只识别一次。仅含拉丁字母的单段遇到段落级错误时，优先尝试本批次的整屏拉丁语种，否则尝试英语。同一语言不重复请求，其他画面或会话的结果不参与判断。文档的目标为主要语言。字幕按全局语向翻译定稿句，原文与主要语言相同时改用已设置的次要语言，未设置时，中文默认配英语，其他主要语言默认配简体中文。字幕条显示上一句和当前句。当前句未定稿时实时更新原文，持续 5 秒或排版超出一行时由 `CaptionSession` 强制定稿。字幕窗口回传超宽原文的版本号，主引擎忽略迟到结果。macOS 实时系统识别使用 `.progressiveTranscription`，传递原文和定稿状态。强制断句时累计本段已切出的单元数。汉字、假名每字一个单元，其他连续字母或数字及词内撇号合为一个单元，标点与空白不计。后续结果跳过这些单元，从下一个单元起显示，已切出的文字不随识别改写。没有剩余单元时不生成新句。识别引擎定稿后重置计数。连续定稿时，正在翻译的一句收尾后优先翻译屏幕上最新的一句，再补译较早的句子。复制的字幕按发言顺序排列。字幕和文档翻译都不写入翻译历史。

`common/utils/han.dart` 集中定义汉字范围。`Readings` 按需加载读音表。表中记录按 UTF-8 键排序，首段是小端 32 位记录偏移（含末尾偏移），每条记录用零字节分隔键和读音。查找时二分定位，只解码命中的读音。`ReadingText` 在正文上方绘制标注。使用 Python 3.10 以上运行 `python3 scripts/generate_pronunciation.py Unihan_Readings.txt cmudict.dict` 可重新生成 `assets/pronunciation` 内的两张表。数据源为 Unicode 17.0 Unihan 的 `kMandarin` 和 CMU 发音词典。

### 5. 两端共享的长截图规则

采集引擎接收 `analyzeScrollFrame`。Dart 的 `ScrollWorker` 按采集 ID 在独立 isolate 中保留 `ScrollStitcher` 与 `AutoScrollPlan`，判断画面变化、固定区、正文位移、像素上限、步长和暂停条件。原生按返回区间合并原图行，提供滚动位置与实际操作结果。会话结束后释放样本。

### 6. Windows 采集模块（`windows/runner/`）

- `ScreenshotController` 使用 Windows.Graphics.Capture 冻结显示器，经独立编辑窗口展示原始像素。系统 OCR 结果转为段落、列表与字符范围。历史记录由主 Dart 引擎写入。
- `CaptureController` 负责控制气泡、倒计时、结果与取消。后台 `CaptureRun` 读取 `CaptureSource`，区域按显示器像素采集，应用按固定联合画布合成。Media Foundation 写入和读取 H.264 视频，`VideoPlayer` 通过 Flutter 纹理显示选定帧。
- `LiveFrames` 只缓存最近识别成功的画面，通过代次隔离暂停和重启前的结果。主引擎的 `LiveRegionSession` 决定分段与翻译，`LiveOverlay` 绘制屏幕译文。同步录制时在编码前合成译文。

---

## 三、选区翻译与结果浮层架构

1. **会话生命周期（`SelectionSession`）**：每次划词或快捷键触发创建冻结会话身份（锁定来源服务与语言方向），按分段并发或流式更新 `TranslationProgress`（保存已完成分段与双尾上下文，支持失败片单独 `retry`）。
2. **智能上下文与防误触**：`SelectionMonitor` 过滤非文本焦点及排除应用；仅在确实产生有效选区且内容变化时展示触发按钮（`72×32` 命中窗）或直接展开译文。
3. **译文浮层（`TranslationOverlay`）**：
   - 使用 `TranslationOverlay.layoutFor` 统一 Dart 布局与原生窗口尺寸契约：结果卡片固定 `720×420`（原文与译文左右等宽，查到词典时左栏宽 `264pt` 为原文与译文、其余为词典；译文与词典放在阅读面，原文已是目标语言时只有一块阅读面）；双击卡片左上角抓手按钮可收起回 `72×28` 触发小按钮，两者是同一块外壳：窗口由 `OverlayPanelController`（Windows 为 `OverlayWindow`）逐帧变形，`TranslationOverlay` 按窗口高度过渡圆角并让卡片内容固定排版、随外壳裁切。
   - 复制、朗读固定在各栏底部左侧；查到词典时「复制原文」「朗读原文」与原文同行，「加入生词本」「复制词典」在词典栏名行右侧。失败与选区过长在译文处显示一条行内提示，可重试时行尾为「重试」。

---

## 四、截图编辑、工具栏与统一结果窗

### 1. 编辑文档与渲染一致（`EditDocument`）
- **macOS 截图源图**。冻结画面与导入图片沿用原分辨率、BGRA 像素与行跨度。截图快照携带 `pixelToken`、`width`、`height`、`rowBytes`，不传整帧字节。截图引擎通过 `TranSnapCopyScreenshotPixels` 取得进程内只读数据，在 Flutter 完成 `ImmutableBuffer` 复制后释放读取引用。换图、取消或关闭会撤销旧标识，已开始的读取独立持有数据，迟到结果按截图 ID 丢弃。源图传输不写临时文件。
- **截图导出**。`EditDocument` 共用一套合成绘制。复制、保存、复制并保存和贴图每次只向原生发送一次合成图，贴图不附加美化。Windows 接收 PNG，macOS 接收 `rgba`、`width`、`height`。macOS 校验像素长度后，在后台按 sRGB、8 位、预乘 alpha 编码一次 PNG，不写 DPI。编码完成后复核截图 ID，换图、取消或关闭的结果不再交付。文件、剪贴板、贴图与截图历史共用该 PNG，复制并保存时先写文件再写剪贴板。识别文字和翻译文字使用 `renderPng`。
- **矢量标注与撤销栈**：图形（矩形框、圆形框、箭头、编号、矩形填充、圆形填充）、普通/荧光/马赛克画笔、文本、贴纸与渐变美化样式均使用同一条基于命令历史的 `EditDocument`；拖动预览层与 `Export` 使用统一 `paintAnnotation`、`paintBeautifyBackdrop`（渐变背景 + 外圆角阴影）和 `ratioRect`（`lib/src/common/utils/geometry.dart`）。
- **性能隔离**：画布绘制使用 `RepaintBoundary` 隔离，马赛克针对每张源图仅做一次 12px 对齐整图栅格化缓存；取色器基于缓存非预乘 RGBA 读取像素，标尺与取色悬停状态不进入撤销历史。
- **对角光标桥接**：斜向缩放命中由 `NativeCursor.resize` 通知 Swift 通过 `NSCursor.frameResize` 渲染原生双向光标。

### 2. 工具栏网格与多级托盘
- 工具动作登记在 `ScreenshotActions.composable`，通过 `hostsChildren` 区分父级能力（默认「截图」挂接滚动长截图、取色和标尺）。截图首行末端固定取消与确认按钮，图形托盘按偏好顺序列出可见模式。
- 设置、教程和截图编辑器共用 `ToolbarModifiers.allowed` 与 `ToolbarGrid`。每组 12 格，依次对应数字行物理键 `1–9`、`0`、`-`、`=`。常用组无修饰键，修饰键组最多 8 组。默认常用组依次为截图、图形、录制、识别文字、翻译文字、贴图、文字、画笔、美化、比例、保存和一个空格。
- 截图工具栏按格位顺序紧排可见按钮，空格和隐藏工具保留键位。每行最多并排两块，空间不足时每行一块。常用块没有可见工具时只显示拖动区。修饰键组有可见工具时，按一次 `Tab` 或双击拖动区切换常用与完整工具栏。文字输入或输入法组词期间由输入控件处理 `Tab`。打开图片窗口的工具快捷键沿用同一网格。
- 选中父工具、工具属性或点击需要附加参数的动作时，由 `LiquidSplit` 渲染统一的**二级/三级托盘**（带指向锚点按钮的 `4pt` 指示三角与流体合并动画），动态行与托盘按钮共用统一轻量样式而非嵌套原生玻璃。

### 3. 统一结果窗骨架（`result_window.dart`）
录制、长截图与「打开方式」导入图片复用 `ResultWindowCanvas`、`ResultWindowBar`、`ResultBarDivider`、`ResultTextButton`、`ResultIconButton` 与 `ResultUpwardTray`：
- **画布与底栏**：媒体四周固定 `24pt` 中性衬底留白，底部工具栏固定 `52pt` 高度；最小窗口尺寸为录制 `600×200`、长截图与导入图片 `600×240`。
- **播放器集成**：录制结果内嵌 `AVPlayerView` 并设置 `controlsStyle = .none`，由自定义进度条与 KVO 播放观察器同步时长与循环播放。
- **截图历史入库条件**：「记录截图历史」默认关闭。开启后，截图编辑中复制、保存或贴图成功的导出图写入归档目录与 SQLite，同一次截图只保留最后一次成功导出，取消或失败不记录。拼接和拆分结果独立入库；列表使用共享只读卡片容器 `HistoryGroupCard` 与统一悬浮操作按钮，保证大数据量下滚动稳定。

---

## 五、视觉体系、动效与图标系统

- **视觉规范集中**：`GlassMetrics`（`lib/src/common/constants/style/glass_metrics.dart`）与 `MotionMetrics`（`motion_metrics.dart`）集中管理圆角、间距、字体尺寸与弹簧阻尼。
- macOS 设置与历史窗口由 `NativeGlassWindowContent` 在 Flutter 下方铺一层 `.regular` 原生磨砂玻璃。设置侧边栏与正文共用这层材料。译文卡片由 `NativeGlassSurface` 提供相同的磨砂外壳，其他普通窗口使用连续的阅读底色。
- Windows 11 22H2 及以上由 DWM 提供亚克力，外观快照的 `glassMaterial` 按窗口报告材料状态。窗口透明度控制 macOS 材料层整体淡出，Flutter 在 Windows 上将同一淡出系数乘入亚克力染色。两端的设置分组、历史记录与译文卡片阅读面均为不透明的 `face`。早期 Windows、系统减少透明度或增强对比度时使用不透明的窗口底色和卡片底色。透明度范围和计算公式见 [#67「窗口玻璃与透明度」](https://github.com/1504101951/TranSnap/issues/67)。
- **统一图标体系**：全局功能图标统一使用 **`lucide_icons_flutter`（`LucideIcons`）**；翻译状态、声波、生词收藏、复制打勾、录制脉冲与 `BusyRing` 加载环由纯 Dart `CustomPainter` 驱动；所有动效遵循系统「减少动态效果」设置（无应用内开关）。
- **逐字显影与棱镜高光**：译文与实时翻译分别由 Dart `CharReveal` 与 Swift `LiveFitTextView` 按相同节奏逐字显影；`OpticalPrismOverlay` 在前景叠加 Impeller 着色器 `shaders/optical_prism.frag` 实现随指针变动的 `1.25pt` 银白倒角与完成扫光。

---

## 六、本地 MCP 接口设计

- **macOS 助手**：位于 `TranSnap.app/Contents/MacOS/transnap-mcp`（由 Xcode 目标 `TranSnapMCP` 构建），通过 stdio 处理 JSON-RPC 最小子集（`initialize`、`tools/list`、`tools/call`、`ping`、`notifications/cancelled`），并与主 App 共用 `AppConstants`。
- **macOS 对端校验**：`MCPCaptureServer` 随主 App 启动监听本地 Unix socket；接入前由 `MCPPeer` 按进程审计令牌校验对端是否为本 App 包内签名一致的 helper（Bundle ID 为 `com.coolyang.transnap.mcp` 且叶证书匹配）。
- **Windows 助手** 位于安装目录 `transnap-mcp.exe`，通过 stdio 提供同一工具协议。主程序在同目录有助手时创建当前用户、当前会话专用的本地命名管道，拒绝远程连接并要求首个实例。连接后双方按对端进程 ID 打开并持有句柄，核对用户 SID、会话及同一安装目录中的预期可执行文件。
- **Windows 操控** 通过 UI Automation 获取控件和引用，优先向目标窗口投递。借用前台时以用户输入为中断条件。主 Dart 引擎的 `prepareMcpGeometry` 处理截图缩放、裁切和拖动路径。
- **操控权限**：主进程按请求区分只读与操控。`mcpControlMode` 为 `off` 时允许只读请求，`ask` 在会话内按应用授权，`full` 跳过逐应用弹窗。两种操控模式共用中断、超时、排除应用与敏感应用保护。客户端设置页通过 `mcp_platforms.dart` 注册表管理接入。
