import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/protocol/payload_keys.dart';
import '../../common/constants/protocol/preference_keys.dart';
import '../../common/constants/screenshot/screenshot_actions.dart';
import '../../common/constants/screenshot/screenshot_enums.dart';
import '../../common/constants/screenshot/toolbar_grid.dart';
import '../../common/constants/protocol/platform_capabilities.dart';
import '../../common/constants/style/drawing_metrics.dart';
import '../../common/preferences/drawing_preferences.dart';
import '../../common/preferences/drawing_style.dart';
import '../../common/preferences/screenshot_toolbar_preferences.dart';
import '../../common/preferences/stickers.dart';
import '../../common/utils/color_hex.dart';
import '../../common/utils/geometry.dart';
import '../../common/utils/screenshot_filename.dart';
import '../../common/widgets/feedback/toolbar_feedback.dart';
import '../drawing/draft_annotations.dart';
import '../editor/annotation_hits.dart';
import '../editor/beautify.dart';
import '../editor/box_transform.dart';
import '../editor/crop_rules.dart';
import '../editor/edit_document.dart';
import '../../common/widgets/recognition/ocr_overlay.dart';
import '../editor/text_box_rules.dart';
import '../recording/recording_rules.dart';
import '../stickers/sticker_panel.dart';
import '../stickers/sticker_placement.dart';
import '../toolbar/toolbar_feedback_rules.dart';
import '../toolbar/toolbar_layout.dart';
import '../toolbar/toolbar_rules.dart';
import 'screenshot_pixels.dart';

part 'export.dart';
part 'gestures.dart';
part 'load.dart';
part 'recording.dart';
part 'style.dart';
part 'text.dart';
part 'toolbar.dart';

typedef ScreenshotViewHooks = ({
  VoidCallback focusText,
  VoidCallback focusEditor,
  VoidCallback closeDialog,
  VoidCallback resetToolbarMotion,
  ValueChanged<bool> prepareToolbarMotion,
  ValueChanged<bool> editDrawingStyle,
  VoidCallback openStickerPanel,
  Future<bool> Function() confirmDiscard,
});

typedef DrawingStyleEdit = ({
  Object? captureId,
  bool editingText,
  EditAnnotation? selected,
  ScreenshotTool tool,
  ColorFill initialFill,
  double initialWidth,
});

typedef BeautifyEdit = ({
  Object? captureId,
  BeautifyStyle? current,
  ColorFill initial,
  bool shadow,
});

class ScreenshotSession extends ChangeNotifier {
  ScreenshotSession({
    required this.channel,
    required this.textController,
    required this.hooks,
  }) {
    document.addListener(_changed);
    HardwareKeyboard.instance.addHandler(_onModifierKey);
    channel.setMethodCallHandler(_handleCall);
    unawaited(_load());
    textController.addListener(_fitEditingText);
  }

  final MethodChannel channel;
  final TextEditingController textController;
  final ScreenshotViewHooks hooks;
  late final EditDocument document = EditDocument(
    onHistoryNavigation: () {
      final selection = _shapeSelection;
      if (selection != null) {
        _shapeSelection = (id: selection.id, automatic: false);
      }
    },
  );
  final ValueNotifier<Offset?> picker = ValueNotifier(null);
  double pixelRatio = 1;
  bool _disposed = false;

  Map<Object?, Object?> _capture = {};
  ToolbarExpandedRow? _expandedRow;
  bool _liveTranslation = false;
  double? _cropRatio;
  BeautifyStyle? _beautify;
  CaptureTarget _recordingTarget = CaptureTarget.region;
  RecordingApplication? _recordingApplication;
  RecordingApplication? _otherDisplayPreview;
  List<RecordingApplication> _recordingApplications = [];
  bool _loadingApplications = false;
  int _applicationRequest = 0;
  int _recordingDelay = 0;
  bool _recordingClickEffectEnabled = false;
  List<StickerEntry> _stickers = const [];
  String? _stickerDirectory;
  bool _childrenRevealed = false;
  bool _toolbarExpanded = false;
  bool _toolbarLifted = false;
  ToolbarTrays _trays = (closing: null, open: null, lastActiveId: null);
  int _heldModifiers = 0;
  ScreenshotToolbarPreferences _toolbar = ScreenshotToolbarPreferences();
  Set<String> _highlightedActions = const {};
  ScreenshotConfirmAction _confirmAction = ScreenshotConfirmAction.copy;
  DrawingPreferences _drawing = DrawingPreferences();
  Future<void> _drawingSave = Future.value();
  ScreenshotTool _tool = ScreenshotTool.crop;
  bool _busy = false;
  String? _busyId;
  ToolbarFeedbackState _feedback = ToolbarFeedbackState.hidden;
  Timer? _feedbackTimer;
  bool _textInputOpen = false;
  bool _dialogOpen = false;
  String? _savedPath;
  List<EditAnnotation> _exportedAnnotations = const [];
  List<OcrOverlay> _ocrOverlays = [];
  Offset _translationOrigin = Offset.zero;
  ({Offset start, Offset end})? _ruler;
  ByteData? _sourcePixels;
  Future<void>? _pixelLoad;
  Offset? _dragStart;
  Offset? _dragCurrent;
  EditAnnotation? _previewAnnotation;
  Rect? _previewCrop;
  BoxHandle? _resizeHandle;
  ({EditAnnotation annotation, DragHandle handle})? _shapeDrag;
  final List<Offset> _strokePoints = [];
  Rect _strokeBounds = Rect.zero;
  DrawingStyle _textStyle = const DrawingStyle();
  double _fontSize = ScreenshotDefaults.fontSize;
  String? _selectedTextId;
  ({String id, bool automatic})? _shapeSelection;
  String? _editingTextId;
  String? _lastTextTapId;
  DateTime _lastTextTapAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _cropSelected = false;

  Map<Object?, Object?> get capture => _capture;
  bool supports(PlatformCapability capability) =>
      (_capture[MethodNames.capabilities] as List?)?.contains(
        capability.name,
      ) ??
      true;

  bool get isOpenedImage =>
      _capture['canCaptureMedia'] != true && _capture['imageScale'] != null;
  ToolbarExpandedRow? get expandedRow => _expandedRow;
  bool get recordingExpanded => _expandedRow == ToolbarExpandedRow.recording;
  bool get beautifyExpanded => _expandedRow == ToolbarExpandedRow.beautify;
  bool get liveTranslation => _liveTranslation;
  bool get liveExpanded => recordingExpanded && _liveTranslation;
  bool get recordingPreview =>
      _otherDisplayPreview != null ||
      recordingExpanded && _recordingTarget != CaptureTarget.region;
  Set<String> get highlightedActions => _highlightedActions;
  double? get cropRatio => _cropRatio;
  BeautifyStyle? get beautify => _beautify;
  CaptureTarget get recordingTarget => _recordingTarget;
  RecordingApplication? get recordingApplication => _recordingApplication;
  List<RecordingApplication> get recordingApplications =>
      _recordingApplications;
  bool get loadingApplications => _loadingApplications;
  int get recordingDelay => _recordingDelay;
  bool get recordingClickEffectEnabled => _recordingClickEffectEnabled;
  bool get canStartRecording => RecordingRules.canStart(
    target: _recordingTarget,
    application: _recordingApplication,
    loadingApplications: _loadingApplications,
  );
  List<StickerEntry> get stickers => _stickers;
  String? get stickerDirectory => _stickerDirectory;
  bool get toolbarExpanded => _toolbarExpanded;
  bool get toolbarLifted => _toolbarLifted;
  ToolbarTray? get closingTray => _trays.closing;
  int get heldModifiers => _heldModifiers;
  ScreenshotToolbarPreferences get toolbar => _toolbar;
  DrawingPreferences get drawing => _drawing;
  ShapeMode get shapeMode => _drawing.brushMode;
  ScreenshotTool get tool => _tool;
  bool get busy => _busy;
  String? get busyId => _busyId;
  ToolbarFeedbackState get feedback => _feedback;
  bool get textInputOpen => _textInputOpen;
  bool get dialogOpen => _dialogOpen;
  bool _peekOriginal = false;
  List<OcrOverlay> get ocrOverlays => _peekOriginal ? const [] : _ocrOverlays;

  bool showOriginal(bool held) {
    if (held && (_ocrOverlays.isEmpty || _textInputOpen || _dialogOpen)) {
      return false;
    }
    if (!held && !_peekOriginal) return false;
    if (held != _peekOriginal) {
      _peekOriginal = held;
      _changed();
    }
    return true;
  }

  ({Offset start, Offset end})? get ruler => _ruler;
  Offset? get dragStart => _dragStart;
  Offset? get dragCurrent => _dragCurrent;
  EditAnnotation? get previewAnnotation => _previewAnnotation;
  Rect? get previewCrop => _previewCrop;
  DragHandle? get resizeHandle => _shapeDrag?.handle ?? _resizeHandle;
  String? get selectedShapeId => _shapeSelection?.id;
  bool get cropSelected => _cropSelected;

  String get activeId => ToolbarRules.activeId(_expandedRow, _tool);
  bool returnsToSelection(String id) =>
      id == activeId &&
      _tool != ScreenshotTool.cursor &&
      ToolbarRules.toolIds.containsKey(id) &&
      (_childrenRevealed ||
          ToolbarRules.visibleChildrenOf(_toolbar, id).isEmpty);
  String? get group => ToolbarRules.group(_toolbar, activeId);
  List<String> get _visibleChildren => _childrenRevealed
      ? ToolbarRules.visibleChildrenOf(_toolbar, group)
      : const [];

  EditAnnotation? get styleSelection => document.annotations
      .where((a) => a.id == (selectedShapeId ?? _selectedTextId))
      .firstOrNull;
  EditAnnotation? get selectedText =>
      document.annotations.where((a) => a.id == _selectedTextId).firstOrNull;
  ScreenshotTool get styleTool {
    final selected = styleSelection;
    if (selected == null) return _tool;
    return switch (selected.kind) {
      AnnotationKind.rectangle || AnnotationKind.mask => ScreenshotTool.rect,
      AnnotationKind.arrow => ScreenshotTool.arrow,
      AnnotationKind.stroke => ScreenshotTool.brush,
      AnnotationKind.text => ScreenshotTool.text,
      AnnotationKind.step => ScreenshotTool.step,
      AnnotationKind.sticker => ScreenshotTool.cursor,
    };
  }

  ShapeVariant get styleShape => switch (styleSelection?.kind) {
    AnnotationKind.arrow => ShapeVariant.arrow,
    AnnotationKind.step => ShapeVariant.step,
    _ => styleSelection?.shape ?? _drawing.shape,
  };
  ShapeMode get styleBrushMode => styleSelection?.shapeMode ?? shapeMode;
  DrawingStyle get _nextStyle => _drawing.styleFor(styleTool);
  set _nextStyle(DrawingStyle value) =>
      _drawing = _drawing.copyWith(tool: styleTool, style: value);

  List<Rect>? get recordingWindows {
    final application =
        _otherDisplayPreview ??
        (recordingExpanded && _recordingTarget == CaptureTarget.application
            ? _recordingApplication
            : null);
    if (application == null || application['windows'] == null) return null;
    return RecordingRules.windows(_capture, application);
  }

  Map<String, ToolbarStrip> get strips => ToolbarRules.strips(
    row: _expandedRow,
    tool: _tool,
    recordingTarget: _recordingTarget,
    applicationCount: _recordingApplications.length,
  );

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  bool _isCurrent(Object? id) => !_disposed && _capture['id'] == id;

  bool _onModifierKey(KeyEvent event) {
    final held = ToolbarModifiers.held;
    if (held != _heldModifiers && !_disposed) {
      _heldModifiers = held;
      _changed();
    }
    return false;
  }

  bool _acceptsKey(Object? id) =>
      _capture['id'] != null &&
      _capture['id'] == id &&
      !_dialogOpen &&
      !_textInputOpen;

  void _fitEditingText() {
    final preview = _previewAnnotation;
    if (!_textInputOpen || preview == null) return;
    final bounds = TextBoxRules.withTextHeight(
      preview.bounds,
      textController.text,
      preview.fontSize,
    );
    if (bounds.height == preview.bounds.height) return;
    _previewAnnotation = preview.copyWith(bounds: bounds);
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    HardwareKeyboard.instance.removeHandler(_onModifierKey);
    _feedbackTimer?.cancel();
    textController.removeListener(_fitEditingText);
    channel.setMethodCallHandler(null);
    document.removeListener(_changed);
    document.dispose();
    picker.dispose();
    super.dispose();
  }
}
