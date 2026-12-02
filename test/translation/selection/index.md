# test/translation/selection目录索引

选区手势、上下文、会话与历史写入的测试。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [paste_target_test.dart](paste_target_test.dart)：验证输入翻译直接粘贴的焦点条件、需要查找输入框的情形，以及候选为 0、1、多个时的粘贴判定。
3. [selection_context_test.dart](selection_context_test.dart)：验证复制兜底的触发条件、复制结果与读到文本的匹配规则、采用复制结果的条件，以及原生请求的分发。
4. [selection_gestures_test.dart](selection_gestures_test.dart)：验证按下到抬起位移的 4pt 拖选边界、双击与三击判定、抬起后清除按下位置，以及全选与 Shift 搭配导航键的键盘选区手势和原生请求分发。
5. [selection_history_test.dart](selection_history_test.dart)：验证选区翻译成功、失败和取消时的历史记录边界，以及输入翻译不显示卡片、替换成功结束会话与未替换原因交给失败气泡。
6. [selection_session_test.dart](selection_session_test.dart)：验证选区翻译生命周期、取消和状态变化，以及卡片服务菜单只影响本卡片、非模型服务的润色失败、输入翻译使用独立语言方向。
