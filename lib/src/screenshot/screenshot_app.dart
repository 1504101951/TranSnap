import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/screenshot/screenshot_actions.dart';
import '../common/constants/screenshot/screenshot_enums.dart';
import '../common/constants/screenshot/toolbar_grid.dart';
import '../common/constants/style/app_colors.dart';
import '../common/constants/style/drawing_metrics.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/constants/style/motion_metrics.dart';
import '../common/widgets/feedback/app_tooltip.dart';
import '../common/widgets/feedback/toolbar_feedback.dart';
import '../common/widgets/glass/glass_icon_button.dart';
import '../common/widgets/glass/native_glass.dart';
import '../common/widgets/icon/line_icon.dart';
import '../common/widgets/motion/app_motion.dart';
import '../common/widgets/window/result_window.dart';
import 'drawing/drawing_controls.dart';
import 'editor/editor_surface.dart';
import 'editor/native_cursor.dart';
import 'session/screenshot_session.dart';
import 'stickers/sticker_panel.dart';
import 'toolbar/toolbar_layout.dart';
import 'toolbar/toolbar_motion.dart';
import 'toolbar/toolbar_rules.dart';

part 'editor/opened_image_controls.dart';
part 'toolbar/screenshot_toolbar.dart';

final _arrowDirections = <LogicalKeyboardKey, Offset>{
  LogicalKeyboardKey.arrowLeft: Offset(-1, 0),
  LogicalKeyboardKey.arrowRight: Offset(1, 0),
  LogicalKeyboardKey.arrowUp: Offset(0, -1),
  LogicalKeyboardKey.arrowDown: Offset(0, 1),
};

class ScreenshotApp extends StatefulWidget {
  const ScreenshotApp({
    super.key,
    this.channel = const MethodChannel(ChannelNames.screenshot),
  });

  final MethodChannel channel;

  @override
  State<ScreenshotApp> createState() => _ScreenshotAppState();
}

class _ScreenshotAppState extends State<ScreenshotApp> {
  final FocusNode _focusNode = FocusNode();
  final FocusNode _textFocus = FocusNode();
  final TextEditingController _textController = TextEditingController();
  final GlobalKey _editorKey = GlobalKey();
  final _toolbarMotion = GlobalKey<ToolbarMotionState>();
  final _stickerAnchor = GlobalKey();
  final _buttonKeys = <String, GlobalKey>{};
  final ValueNotifier<Rect> _toolbarRect = ValueNotifier(Rect.zero);
  late final ScreenshotSession _session;
  late final AppLifecycleListener _lifecycle;
  Offset? _doubleTapPoint;

  @override
  void initState() {
    super.initState();
    _session = ScreenshotSession(
      channel: widget.channel,
      textController: _textController,
      hooks: (
        focusText: _textFocus.requestFocus,
        focusEditor: _focusNode.requestFocus,
        closeDialog: () => Navigator.of(_editorKey.currentContext!).pop(),
        resetToolbarMotion: () => _toolbarMotion.currentState?.reset(),
        prepareToolbarMotion: (expand) => _toolbarMotion.currentState?.prepare(
          expand: expand,
          grid: ToolbarLayout.grid(_session.toolbar),
        ),
        editDrawingStyle: (color) => _editDrawingStyle(color: color),
        openStickerPanel: _openStickerPanel,
        confirmDiscard: () => NativeGlassDialog.confirm(
          context: _editorKey.currentContext!,
          title: '放弃标注？',
          message: '打开设置会关闭这张截图，尚未导出的标注不会保留。',
          confirmLabel: '放弃标注',
          destructive: true,
        ),
      ),
    )..addListener(_rebuild);
    _lifecycle = AppLifecycleListener(
      onInactive: () => _session.showOriginal(false),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _session
      ..removeListener(_rebuild)
      ..dispose();
    _toolbarRect.dispose();
    _focusNode.dispose();
    _textFocus.dispose();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _editBeautifyBackground() async {
    final edit = _session.beginBeautifyEdit();
    var shadow = edit.shadow;
    final result = await NativeGlassDialog.show<Object>(
      context: _editorKey.currentContext!,
      builder: (dialogContext) => Dialog(
        child: ColorPicker(
          initial: edit.initial,
          onApply: (fill) => Navigator.pop(dialogContext, fill),
          onCancel: () => Navigator.pop(dialogContext),
          footer: StatefulBuilder(
            builder: (context, setLocal) => Row(
              children: [
                Checkbox(
                  key: const Key('beautify-shadow'),
                  value: shadow,
                  onChanged: (value) => setLocal(() => shadow = value!),
                ),
                const Text('阴影'),
                const Spacer(),
                GlassButton.text(
                  buttonKey: const Key('beautify-none'),
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('无背景'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    _session.finishBeautifyEdit(edit, result, shadow);
  }

  Future<void> _editDrawingStyle({required bool color}) async {
    final edit = _session.beginStyleEdit();
    final result = await NativeGlassDialog.show<Object>(
      context: _editorKey.currentContext!,
      builder: (dialogContext) => Dialog(
        child: color
            ? ColorPicker(
                initial: edit.initialFill,
                onApply: (value) => Navigator.pop(dialogContext, value),
                onCancel: () => Navigator.pop(dialogContext),
              )
            : StrokeWidthPicker(
                initial: edit.initialWidth,
                onApply: (value) => Navigator.pop(dialogContext, value),
                onCancel: () => Navigator.pop(dialogContext),
              ),
      ),
    );
    _session.finishStyleEdit(edit, result);
  }

  Future<void> _openStickerPanel() async {
    final anchorBox = _stickerAnchor.currentContext?.findRenderObject();
    final anchor = anchorBox is RenderBox && anchorBox.attached
        ? anchorBox.localToGlobal(Offset.zero) & anchorBox.size
        : null;
    final directory = _session.stickerDirectory;
    if (directory == null) return;
    final captureId = _session.beginStickerPanel();
    final choice = await NativeGlassDialog.show<StickerChoice>(
      context: _editorKey.currentContext!,
      barrierColor: Colors.transparent,
      useSafeArea: false,
      builder: (_) => CustomSingleChildLayout(
        delegate: StickerPanelLayout(anchor),
        child: StickerPanel(stickers: _session.stickers, directory: directory),
      ),
    );
    await _session.finishStickerPanel(captureId, choice);
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.space &&
        _session.showOriginal(event is! KeyUpEvent)) {
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final escape = event.logicalKey == LogicalKeyboardKey.escape;
    if (escape) {
      if (_session.collapseExpandedRow()) return KeyEventResult.handled;
      if (_session.textInputOpen) {
        _session.commitText();
      } else {
        _session.requestClose();
      }
      return KeyEventResult.handled;
    }
    if (_session.textInputOpen) return KeyEventResult.ignored;
    if ((event.logicalKey == LogicalKeyboardKey.delete ||
            event.logicalKey == LogicalKeyboardKey.backspace) &&
        _session.selectedShapeId != null) {
      _session.deleteSelection();
      return KeyEventResult.handled;
    }
    final direction = _arrowDirections[event.logicalKey];
    final keyboard = HardwareKeyboard.instance;
    if (direction != null &&
        !keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        _session.nudgeCrop(
          direction,
          large: keyboard.isShiftPressed,
          resize: keyboard.isAltPressed,
        )) {
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _session.confirm();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.tab &&
        ToolbarModifiers.pressed() == 0) {
      _session.toggleToolbarExpanded();
      return KeyEventResult.handled;
    }
    final redo =
        ToolbarModifiers.redoWithY &&
        event.logicalKey == LogicalKeyboardKey.keyY;
    if (redo ||
        (ToolbarModifiers.editingModifierPressed &&
            event.logicalKey == LogicalKeyboardKey.keyZ)) {
      final document = _session.document;
      if (redo || keyboard.isShiftPressed) {
        if (document.canRedo) document.redo();
      } else {
        if (document.canUndo) document.undo();
      }
      return KeyEventResult.handled;
    }
    final digit = ToolbarGrid.digits[event.physicalKey];
    if (digit == null) return KeyEventResult.ignored;
    return _session.runToolbarSlot(ToolbarModifiers.pressed(), digit)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  void _onDoubleTap() {
    final point = _doubleTapPoint;
    _doubleTapPoint = null;
    if (point != null) _session.doubleTap(point);
  }

  Widget _editorSurface(
    Map<String, VoidCallback?> actions, {
    required bool openedImage,
  }) {
    final session = _session;
    final renderedTool = session.tool;
    final capture = session.capture;
    final recordingPreview = !openedImage && session.recordingPreview;
    final brush = session.drawing.styleFor(ScreenshotTool.brush);
    return EditorSurface(
      key: ValueKey(capture['id']),
      openedImage: openedImage,
      imageScale: (capture['imageScale'] as num?)?.toDouble(),
      channel: widget.channel,
      document: session.document,
      tool: session.tool,
      dragStart: session.dragStart,
      dragCurrent: session.dragCurrent,
      previewAnnotation: session.previewAnnotation,
      previewCrop: recordingPreview
          ? Offset.zero & session.document.imageSize
          : session.previewCrop,
      recordingWindows: openedImage ? null : session.recordingWindows,
      recordingPreview: recordingPreview,
      pixelRatio: session.pixelRatio,
      brushCursor: NativeCursor.brush(
        diameter: math.max(
          NativeCursor.minimumBrushDiameter,
          brush.strokeWidth,
        ),
        color: session.shapeMode == ShapeMode.mosaic
            ? null
            : brush.color.toARGB32(),
        channel: widget.channel,
      ),
      busy: session.busy || recordingPreview,
      textInputOpen: session.textInputOpen && !session.dialogOpen,
      sourceImage: session.document.source,
      selectedShape: session.selectedShapeId == null
          ? null
          : session.styleSelection,
      textController: _textController,
      textFocus: _textFocus,
      selectedText: session.selectedText,
      onDragStart: session.startDrag,
      onDragUpdate: session.updateDrag,
      onDragEnd: session.endDrag,
      onDragCancel: session.cancelDrag,
      onTextTap: (point) {
        if (session.tool == renderedTool) session.textTap(point);
      },
      onCropTap: session.cropTap,
      onShapeTap: (point) {
        if (session.tool == renderedTool) session.shapeTap(point);
      },
      ruler: session.ruler,
      picker: session.picker,
      pickerColor: session.colorAt,
      onPickerHover: session.hoverPicker,
      onPickerTap: (point) {
        if (session.tool == renderedTool) unawaited(session.pickColor(point));
      },
      cropSelected: !openedImage && session.cropSelected && !recordingPreview,
      activeHandle: session.resizeHandle,
      onDoubleTapDown: (point) => _doubleTapPoint = point,
      onDoubleTap: _onDoubleTap,
      toolbarBuilder: _buildToolbar,
      toolbarSafeArea: openedImage || capture['toolbarSafeWidth'] == null
          ? null
          : Rect.fromLTWH(
              (capture['toolbarSafeX'] as num).toDouble(),
              (capture['toolbarSafeY'] as num).toDouble(),
              (capture['toolbarSafeWidth'] as num).toDouble(),
              (capture['toolbarSafeHeight'] as num).toDouble(),
            ),
      displaySize: openedImage || capture['displayWidth'] == null
          ? null
          : Size(
              (capture['displayWidth'] as num).toDouble(),
              (capture['displayHeight'] as num).toDouble(),
            ),
      lines: (perLine) => session.lineLengths(actions, perLine),
      beautify: session.beautify,
      toolbarRect: _toolbarRect,
      ocrOverlays: session.ocrOverlays,
    );
  }

  Widget _emptyState() {
    final session = _session;
    final capture = session.capture;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Material(
          color: AppColors.screenshotStatusBackground,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  session.feedback.message ??
                      (capture['screenAccess'] == false
                          ? '截图需要屏幕录制权限'
                          : '正在准备截图'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: GlassMetrics.headingFont,
                  ),
                ),
                if (capture['screenAccess'] == false &&
                    capture['imageScale'] == null) ...[
                  const SizedBox(height: 16),
                  GlassButton.primary(
                    onPressed: session.busy
                        ? null
                        : () =>
                              session.command(MethodNames.requestScreenAccess),
                    child: const Text('申请屏幕录制权限'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    session.pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final actions = session.toolbarActions();
    session.syncTrays(
      reduced: MediaQuery.disableAnimationsOf(context),
      actions: actions,
    );
    final hasImage = session.document.hasImage;
    final openedImage = hasImage && session.isOpenedImage;
    final feedback = session.feedback;
    return NativeGlassApp(
      title: 'TranSnap 截图',
      home: Focus(
        key: _editorKey,
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _onKeyEvent,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (openedImage)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ResultWindowCanvas(
                        child: _editorSurface(actions, openedImage: true),
                      ),
                    ),
                    _buildOpenedImageBar(context, actions),
                  ],
                )
              else if (hasImage)
                _editorSurface(actions, openedImage: false)
              else
                _emptyState(),
              if (!hasImage)
                Positioned(
                  right: 16,
                  top: 16,
                  child: GlassIconButton(
                    material: true,
                    visual: GlassMetrics.hitSize,
                    radius: GlassMetrics.controlRadius,
                    iconSize: GlassMetrics.icon,
                    buttonKey: const Key(ScreenshotActions.close),
                    tooltip: '关闭',
                    onPressed: session.busy ? null : session.close,
                    icon: const LineIcon(LucideIcons.x),
                  ),
                ),
              if (openedImage) ..._buildOpenedImageTray(context, actions),
              if (hasImage && feedback.message != null)
                ValueListenableBuilder<Rect>(
                  valueListenable: _toolbarRect,
                  builder: (context, toolbarRect, _) => ToolbarFeedback(
                    toolbar: session.isOpenedImage
                        ? Rect.fromLTWH(
                            0,
                            MediaQuery.sizeOf(context).height -
                                GlassMetrics.resultBarHeight,
                            MediaQuery.sizeOf(context).width,
                            GlassMetrics.resultBarHeight,
                          )
                        : toolbarRect,
                    message: feedback.message!,
                    tone: feedback.tone,
                    onHoverChanged: feedback.failed
                        ? session.hoverFeedback
                        : null,
                    onDismiss: feedback.failed ? session.dismissFeedback : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
