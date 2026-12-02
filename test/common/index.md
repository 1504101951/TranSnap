# test/common目录索引

公共常量、字体、工具与平台协议的测试。

1. [widgets/](widgets/index.md)：公共界面组件的测试。
2. [date_text_test.dart](date_text_test.dart)：验证历史与生词本日期文本的补零。
3. [font_library_test.dart](font_library_test.dart)：经本机 HTTP 服务验证字体下载的进度、校验通过后移入并切换、校验不符与下载失败的清理、取消与并发限制、卸载时保留其他组合需要的文件，启动时校验不符切回中性与残留临时文件清理，以及发布状态附带所选组合三个角色的字体文件位置。
4. [font_sets_test.dart](font_sets_test.dart)：验证主题按界面、正文、标题角色使用所选字体组合，显式样式继承主题字体，日文、韩文、繁体中文正文回退系统字体，组合文件与缺失体积计算，偏好往返，以及外观快照中所选组合文件缺失时退回中性。
5. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
6. [line_icon_test.dart](line_icon_test.dart)：验证线性图标按显示尺寸选字重与换用常量图标的结果。
7. [platform_capabilities_test.dart](platform_capabilities_test.dart)：验证按平台能力列出内置服务与卡片服务菜单，以及能力为空时设置窗口隐藏截图、MCP、权限、语言包与录制点击特效入口。
8. [platform_event_test.dart](platform_event_test.dart)：验证原生选区事件的解析与字段传递。
9. [shortcut_tokens_test.dart](shortcut_tokens_test.dart)：验证快捷键记录拆分为键帽序列的顺序与 Windows 修饰键名称，以及修饰键名称与位的互转和快捷键记录的解析往返。
