# lib/src/translation/language目录索引

语言识别、翻译方向与外文片段。

1. [foreign_terms.dart](foreign_terms.dart)：按目标语言的文字提取段落中夹杂的外文片段（排除网址、版本号、代码式写法与单字），并给出每处片段的 UTF-16 起止偏移，供译文盖板定位。
2. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
3. [language_detection.dart](language_detection.dart)：按用户语言生成识别权重，并从原生返回的候选语言中判定原文语言：首位置信度达标直接采用（无置信度按达标处理），否则依次取用户语言候选、唯一拉丁用户语言与常用语言；判定为中文时按用户首个中文的书写体系处理简繁。
4. [language_direction.dart](language_direction.dart)：按主要语言、次要语言和检测结果决定目标语言。
