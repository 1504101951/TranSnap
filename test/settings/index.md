# test/settings目录索引

设置窗口、自动保存与各设置子页的测试。

1. [click_effect_player_test.dart](click_effect_player_test.dart)：验证录制点击特效播放器的时间轴映射、自动循环高亮、单一动作循环、暂停与减少动态效果时只播放一次。
2. [font_set_picker_test.dart](font_set_picker_test.dart)：验证字体下拉框列出 8 套组合、菜单高 360 与触发器可见表面高 28，并按自身字体显示名称、按下载状态显示内置/已下载/缺失体积与卸载按钮，选择、下载与卸载请求，下载进度行与取消，以及下载失败时显示原因。
3. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
4. [mcp_platforms_test.dart](mcp_platforms_test.dart)：用模拟 CLI 与临时主目录验证接入平台的检测、安装、重复安装、路径变化、删除、配置备份与隔离属性清除；只在 macOS 上运行。
5. [mcp_settings_page_test.dart](mcp_settings_page_test.dart)：验证设置 MCP 页的侧边栏行、「允许操控电脑」单开关自动保存、helper 路径与配置复制、平台状态与按钮可用性、安装失败原文及删除二次确认。
6. [permission_wizard_app_test.dart](permission_wizard_app_test.dart)：验证权限向导显示、状态刷新与完成行为。
7. [permission_wizard_test.dart](permission_wizard_test.dart)：验证两项权限齐备后的进入条件。
8. [settings_app_test.dart](settings_app_test.dart)：验证设置页面侧边栏切换子页与保留草稿、默认翻译服务含Apple系统翻译、通用页语言包状态与窗口重新获得焦点时复查、无系统权限项时的子页名、服务显示、术语表增删改、提示词弹窗的四个字段、恢复默认与空值校验、思考开关随提示词保存、翻译语言分段只改输入翻译一组、贴纸添加与删除、确认截图动作、长截图滚动方式及配置更新，以及无预设快捷键平台的「未设置」与「清除」。
9. [settings_autosave_test.dart](settings_autosave_test.dart)：验证后台自动保存的串行、冲突和失败处理。
10. [settings_controller_test.dart](settings_controller_test.dart)：验证配置快照隔离、设置提交顺序、真实文件存储失败恢复、过期修订拒绝、录制选项保存与延时校验、Apple系统翻译语言包检查，以及快捷键与截图工具栏格位的互斥只在有截图能力时生效。
11. [settings_spec_test.dart](settings_spec_test.dart)：验证设置界面是否符合数值、密度与交互规格，含侧边栏固定、权限卡片下方的离线翻译语言入口和新建服务四类且不含Apple。
12. [settings_sub_editors_test.dart](settings_sub_editors_test.dart)：验证设置子编辑器（提示词、贴纸上传、翻译服务、术语管理）的表单布局、内联报错、忙碌状态与破坏性确认交互。
13. [settings_test.dart](settings_test.dart)：验证设置数据往返与配置校验，含模型服务 API Key 可留空、四种模式提示词的默认值和空值拒绝、思考开关缺省全关与往返，以及输入翻译语言的复制、隔离与往返，Apple系统翻译作为内置默认服务的校验，以及快捷键记录的往返、名称列表存储、未设置往返与组合校验。
