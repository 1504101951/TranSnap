# test/translation/live目录索引

实时翻译会话与缓存的测试。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [live_block_cache_test.dart](live_block_cache_test.dart)：验证段落块缓存的预算淘汰、最近使用顺序和失败记录。
3. [live_region_session_test.dart](live_region_session_test.dart)：验证实时翻译的段落块缓存、批次调度、四类失败（含频率受限退避）、暂停恢复、迟到事件，以及目标语言段落中外文片段的译文盖板定位。
