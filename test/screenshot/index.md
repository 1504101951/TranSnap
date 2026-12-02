# test/screenshot目录索引

截图编辑、标注、工具栏、贴纸与识别文字的测试。

1. [beautify_test.dart](beautify_test.dart)：按像素验证截图美化的导出尺寸、背景、圆角与阴影，以及不美化时与原图一致。
2. [box_transform_test.dart](box_transform_test.dart)：验证可拖动矩形的命中优先级、旋转后命中、移动限制、自由与比例拉伸、旋转吸附与旋转后拉伸保持对角。
3. [drawing_style_test.dart](drawing_style_test.dart)：验证马赛克像素、样式隔离、撤销及调色盘与粗细的提交边界，以及调色盘渐变页签、渐变像素与渐变偏好往返。
4. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
5. [markdown_view_test.dart](markdown_view_test.dart)：验证识别结果 Markdown 的块拆分、表格分隔行与转义竖线、块间距及宽表格横向滚动。
6. [screenshot_app_test.dart](screenshot_app_test.dart)：验证无屏幕权限的导入图片编辑、OCR/翻译及屏幕采集禁用，截图标注、导出与识别结果中的二维码、条码及链接打开行为，以及美化行背景调色盘、「无背景」与下拉可用状态，贴纸下拉框的 Emoji 段放置、两段「管理贴纸」与下拉框高度不变，贴纸经美化子级放置、导出与 Delete 删除。
7. [screenshot_controls_test.dart](screenshot_controls_test.dart)：验证截图工具快捷键、选择、拉伸、方向键微调、固定比例及确认行为，以及常用与完整工具栏切换、再点回到光标和液态分裂动效。
8. [screenshot_measure_confirm_test.dart](screenshot_measure_confirm_test.dart)：验证截图编辑器取色复制源像素色值、标尺测量与不进入导出，以及确认截图动作。
9. [screenshot_toolbar_preferences_test.dart](screenshot_toolbar_preferences_test.dart)：验证截图工具栏网格与常用组的默认布局与格位快捷键、保存往返、旧配置重置、缺失功能补位、组合与格数校验、全局与系统快捷键的格位换算和互斥，以及网格编辑器的拖动交换、增删列、列顺序拖动、子级拖入拖出、隐藏与方向键移动和常用组与网格之间的移动、常用内交换与方向键排序。
10. [step_highlighter_test.dart](step_highlighter_test.dart)：验证步骤编号的顺序推导、撤销重做、空心圆与同色数字及缩小、连续单击放置，箭头尖端不被线身盖住，以及荧光笔的半透明叠加与默认样式。
11. [sticker_test.dart](sticker_test.dart)：按像素验证贴纸位图按范围绘制、旋转后的占位，开启美化时可画在背景留白区、不美化时裁到截图范围，以及贴纸默认大小的计算、往返与校验。
12. [toolbar_layout_test.dart](toolbar_layout_test.dart)：验证截图工具栏行布局：收起与展开的分组、子级托盘缩进对准锚点、忙碌状态组的追加条件。
