# lib/src/common/constants/style目录索引

界面尺寸、颜色、动效、图标字重与字体组合的数值。

1. [app_colors.dart](app_colors.dart)：定义跨模块复用的界面颜色：系统色相，以及面板、托盘、卡片、深色文字、错误与警示色。
2. [appearance_modes.dart](appearance_modes.dart)：定义跟随系统、浅色和深色的外观模式标识，外观快照中系统强调色、字体与玻璃材质的键，以及原生、亚克力、不透明三种玻璃材质标识。
3. [drawing_metrics.dart](drawing_metrics.dart)：集中定义调色盘、线宽、马赛克及预设色的规格数值。
4. [font_sets.dart](font_sets.dart)：定义界面字体文件（下载地址、字节数、SHA-256）与 8 套字体组合的名称、组成及界面、正文、标题三个角色的字体。
5. [glass_metrics.dart](glass_metrics.dart)：集中定义共享玻璃控件的尺寸、间距与非原生材质的色调比例。
6. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
7. [interaction_metrics.dart](interaction_metrics.dart)：统一定义悬停与按下的叠层颜色和缩放比例。
8. [line_icon_weights.dart](line_icon_weights.dart)：列出用到的 Lucide 图标在各字重下的常量，由 scripts/generate-line-icon-weights.py 生成。
9. [motion_metrics.dart](motion_metrics.dart)：定义界面物理弹簧、舒缓链式入场、光学棱镜高光与矢量状态机的规格数值。
