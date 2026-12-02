# test/history目录索引

翻译历史、生词本与截图历史的测试。

1. [history_app_test.dart](history_app_test.dart)：验证历史筛选、单条删除与清空、期限确认及刷新/分页失败后的重试，以及全局翻译快捷键未设置时的空状态与重新获得焦点后的更新。
2. [history_channel_test.dart](history_channel_test.dart)：验证截图翻译与设置提交等待期间，历史分页和记录开关仍可独立完成。
3. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
4. [screenshot_history_page_test.dart](screenshot_history_page_test.dart)：验证截图历史分段的缺失文件只能删除、清空后的空状态、关闭记录提示，以及勾选决定拼接、拆分、比较可用性与结果反馈。
5. [screenshot_history_test.dart](screenshot_history_test.dart)：用内存SQLite与临时目录验证截图历史的默认关闭、同截图覆盖、100条与30天清理、缺失文件及拼接拆分结果的入库顺序。
6. [translation_history_test.dart](translation_history_test.dart)：验证翻译历史组合查询、时间边界、游标分页、期限确认与清理事务、删除及记录开关。
7. [vocabulary_page_test.dart](vocabulary_page_test.dart)：验证生词本分段的展示、删除、导出反馈与空列表状态。
8. [vocabulary_test.dart](vocabulary_test.dart)：验证生词本的增改删、排序、CSV 转义与查词判定边界。
