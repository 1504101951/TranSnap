# lib/src/screenshot/editor目录索引

编辑文档、画布、变换、美化、标尺与编辑光标。

1. [beautify.dart](beautify.dart)：定义截图美化参数，并提供预览与导出共用的背景、阴影与圆角绘制。
2. [box_transform.dart](box_transform.dart)：可拖动矩形的控制点命中与移动、拉伸、比例、旋转变换，裁剪框、文字框与贴纸共用。
3. [edit_document.dart](edit_document.dart)：维护截图裁剪、标注、编辑历史及统一图片渲染。
4. [editor_surface.dart](editor_surface.dart)：截图画布：选区遮罩、标注与贴纸绘制、手势光标、缩放与工具栏避让定位，以及截图翻译覆盖层。
5. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
6. [measure_layer.dart](measure_layer.dart)：显示取色标签与标尺测量线，并提供色值与测量文字格式化；不进入导出与撤销。
7. [native_brush_cursor.dart](native_brush_cursor.dart)：通过截图通道设置与画笔粗细、颜色一致的原生圆点光标。
8. [native_resize_cursor.dart](native_resize_cursor.dart)：通过截图通道为四角拉伸设置AppKit原生对角光标。
9. [screenshot_editor_layout.dart](screenshot_editor_layout.dart)：计算工具栏避让布局并保持截图画布位置与比例。
