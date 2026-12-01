# windows/test目录索引

Windows 原生代码的 GoogleTest 单元测试，由 CI 在 Flutter Windows 构建后编译运行。

1. [bubble_layout_test.cpp](bubble_layout_test.cpp)：验证提示气泡优先在上方并水平居中、上方超出内缩区域时改到下方、偏好下方时贴近底边改到上方、水平夹取到内缩区域，内缩与间距随显示缩放放大；输入浮标依次取下方、上方与贴底，左边对齐并夹在区域内，可用区域为窗口与工作区的重叠部分（不重叠时取整个工作区）。边界取 6pt 内缩、6pt 与 8pt 间距。
2. [CMakeLists.txt](CMakeLists.txt)：拉取 GoogleTest，编译被测的 runner 源文件与测试并注册到 CTest。
3. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
4. [json_codec_test.cpp](json_codec_test.cpp)：验证 JSON 编解码保留整数与小数类型、转义与代理对解码，以及拒绝格式错误的文档。
5. [key_names_test.cpp](key_names_test.cpp)：验证扩展标志区分导航键与小键盘键、未知扫描码无键名、键名与扫描码互逆、修饰键按协议顺序，以及只有单独 Ctrl+A 上报为 SelectAll。
6. [language_detection_test.cpp](language_detection_test.cpp)：验证系统语言检测返回不带置信度的候选（法语文本首位为 fr），以及简体、繁体中文文本各自报告转换后不变的书写体系。
7. [overlay_morph_test.cpp](overlay_morph_test.cpp)：验证触发按钮与卡片变形：展开从按钮尺寸出发、越过终点不超过 3% 并停在卡片尺寸，收起单调缩小不回弹，左上角移入可见区域时与尺寸同步。边界取 72×28、720×420 两端尺寸与 0.78 阻尼比对应约 2% 的越界量。
8. [preferences_store_test.cpp](preferences_store_test.cpp)：验证偏好文件缺失时为空、保存后读回相同内容并不留临时文件，以及格式错误或非对象文件报错。
9. [selection_context_test.cpp](selection_context_test.cpp)：验证 Chromium 与 Gecko 文档归为网页内容、各控件类型归入文本、非文本或其他，以及最近的文本或非文本祖先决定是否读取。
10. [shortcut_rules_test.cpp](shortcut_rules_test.cpp)：验证带 Ctrl、Alt 或 Win 的组合可用，只有 Shift、Esc、未知键名或修饰键名被拒，Ctrl（可加 Shift）搭配 A、Z、Y、X、C、V 被保留而加 Alt 或换其他字母可用，以及相同判断比较按键与每个修饰键。
11. [text_encoding_test.cpp](text_encoding_test.cpp)：验证超过 32767 个字符的文本（取翻译上限 50,000）往返不截断、不成对的代理项替换为 U+FFFD 而其余文本保留，以及无效 UTF-8 转换为空串。
12. [text_file_test.cpp](text_file_test.cpp)：验证文本原子写入后读回相同内容且不留临时文件、空文件读为空文本、非 UTF-8 文件报错以及文件缺失报告读取失败。
13. [web_link_test.cpp](web_link_test.cpp)：验证只有带主机的 http 或 https 链接可以打开，协议名不区分大小写。
