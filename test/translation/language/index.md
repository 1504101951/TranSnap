# test/translation/language目录索引

语言识别、翻译方向与外文片段的测试。

1. [foreign_terms_test.dart](foreign_terms_test.dart)：验证外文片段提取：两类目标语言的文字划分、相邻单词合并、排除规则，以及每处片段的起止偏移。
2. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
3. [language_detection_test.dart](language_detection_test.dart)：验证语言判定的置信度门槛与各级回退、中英混排判为中文、中文简繁改写、无置信度候选的首位处理、识别权重，以及用户语言只取已保存的语言偏好。
4. [language_direction_test.dart](language_direction_test.dart)：验证主要语言、次要语言及未知检测结果的翻译方向。
