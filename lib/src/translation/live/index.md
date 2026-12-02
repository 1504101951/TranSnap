# lib/src/translation/live目录索引

实时区域翻译与截图文字翻译的会话和缓存。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [live_block_cache.dart](live_block_cache.dart)：按内存预算保存一次实时翻译会话的段落块译文与失败记录。
3. [live_region_session.dart](live_region_session.dart)：维护实时翻译的段落块、批次调度、失败处理和结果快照。
