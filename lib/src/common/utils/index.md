# lib/src/common/utils目录索引

几何换算、日期文本、语言识别、权限判断和截图命名等共享函数。

1. [date_text.dart](date_text.dart)：生成历史与生词本使用的日期时间文本。
2. [geometry.dart](geometry.dart)：提供截图坐标和矩形相关的共享几何计算。
3. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
4. [language_detection.dart](language_detection.dart)：按用户语言生成识别权重，并从原生返回的候选语言中判定原文语言：首位置信度达标直接采用（无置信度按达标处理），否则依次取用户语言候选、唯一拉丁用户语言与常用语言；判定为中文时按用户首个中文的书写体系处理简繁。
5. [permission_utils.dart](permission_utils.dart)：判断两项权限齐备时是否允许进入应用。
6. [screenshot_filename.dart](screenshot_filename.dart)：生成截图导出使用的文件名称。
7. [shortcut_tokens.dart](shortcut_tokens.dart)：按平台修饰键名称将快捷键记录拆分为键帽展示序列。
