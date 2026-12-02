# lib/src/translation/engine目录索引

翻译数据契约、分段、编号批次与段落对照流程。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [numbered_batch.dart](numbered_batch.dart)：为批次内段落编号，并把模型的流式输出按编号归属到段落。
3. [paragraph_translation.dart](paragraph_translation.dart)：按原文段落组织翻译并保留分隔结构，普通接口按段落分批调用批量接口。
4. [segmented_translation.dart](segmented_translation.dart)：切分长文并管理串行翻译、滑动上下文和失败恢复。
5. [translation_types.dart](translation_types.dart)：定义单篇与批量翻译的请求、结果事件及服务契约。
