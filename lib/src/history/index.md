# lib/src/history目录索引

翻译记录、生词本与截图历史的SQLite存储、分页与历史窗口。

1. [screenshot/](screenshot/index.md)：截图历史的存储、页面与多图处理弹窗。
2. [translation/](translation/index.md)：翻译记录的存储与分页。
3. [vocabulary/](vocabulary/index.md)：生词本的存储与页面。
4. [history_app.dart](history_app.dart)：展示历史卡片、搜索筛选、分页、刷新、删除、保留期限与记录开关，并以分段切换生词本与截图历史。
5. [history_list_card.dart](history_list_card.dart)：历史与生词本共用的日期分组圆角卡片、悬停感知行容器与普通图标按钮。
6. [history_requests.dart](history_requests.dart)：处理主引擎历史查询、删除、保留期限与记录开关请求，不依赖设置提交队列。
7. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
