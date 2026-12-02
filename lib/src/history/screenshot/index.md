# lib/src/history/screenshot目录索引

截图历史的存储、页面与多图处理弹窗。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [screenshot_compose_dialogs.dart](screenshot_compose_dialogs.dart)：截图拼接方向、拆分段数与并排差异比较的弹窗。
3. [screenshot_history.dart](screenshot_history.dart)：定义截图历史记录，管理历史图片目录与SQLite元数据的写入、清理、删除及请求处理。
4. [screenshot_history_page.dart](screenshot_history_page.dart)：历史窗口的截图历史分段，展示缩略图并提供开关、勾选、打开、复制、在 Finder 中显示、删除及拼接、拆分与比较入口。
