# test/common/widgets目录索引

公共界面组件的测试。

1. [app_motion_test.dart](app_motion_test.dart)：验证界面动效公共组件的无障碍降级、光学棱镜着色器回退、五组纯 Dart 矢量状态机及侧边栏物理弹簧滑块。
2. [dictionary_definition_test.dart](dictionary_definition_test.dart)：验证词典释义按词条与音标、词性、义项、例句及分节标题拆行，汉语词典与未识别格式保留原文。
3. [glass_appearance_test.dart](glass_appearance_test.dart)：验证玻璃主题和跨窗口外观设置，以及外观快照玻璃材质的解析、非原生材质下玻璃表面与窗口根部的 Flutter 底色绘制。
4. [glass_typography_test.dart](glass_typography_test.dart)：验证 `GlassTextStyles`、`GlassText` 与 `NativeGlassCardHeader` 按规格映射字阶、字重与三角色字体族，以及设置页快捷键行字重与开关行一致且卡片首行统一走 `NativeGlassCardHeader`。
5. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
6. [native_glass_controls_test.dart](native_glass_controls_test.dart)：验证共享玻璃控件的输入、布局与命中行为。
7. [result_window_test.dart](result_window_test.dart)：验证结果窗口上弹托盘三角按托盘实际宽度对准锚点。
8. [toolbar_feedback_test.dart](toolbar_feedback_test.dart)：验证工具栏反馈气泡的错误语义图标、悬停保活回调、关闭按钮、极窄视口安全夹紧及 liveRegion 开关。
