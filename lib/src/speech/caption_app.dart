import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/speech.dart';
import '../common/constants/style/app_colors.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/constants/style/motion_metrics.dart';
import '../common/widgets/feedback/app_tooltip.dart';
import '../common/widgets/glass/native_glass.dart';
import '../common/widgets/icon/line_icon.dart';

class CaptionApp extends StatelessWidget {
  const CaptionApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const NativeGlassApp(title: '实时字幕', transparent: true, home: _Caption());
}

class _Caption extends StatefulWidget {
  const _Caption();
  @override
  State<_Caption> createState() => _CaptionState();
}

class _CaptionState extends State<_Caption> {
  static const _channel = MethodChannel(ChannelNames.settings);
  static const _glyph = 13.0;
  static const _gap = 6.0;
  static const _outset = (GlassMetrics.hitSize - _glyph) / 2;
  final _content = GlobalKey();
  final _draftText = GlobalKey();
  Map _view = const {};
  Size? _size;
  double? _limit;
  Timer? _leave;
  bool _controls = false;
  bool _visible = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == MethodNames.publishCaption) {
        _show(call.arguments as Map);
      }
      if (call.method == MethodNames.positionCaption) await _position();
    });
    unawaited(_initial());
  }

  Future<void> _initial() async {
    await _position();
    if (!mounted || _view.isNotEmpty) return;
    final initial = await _channel.invokeMapMethod<String, Object?>(
      DartEngineMethodNames.captionView,
    );
    if (mounted && _view.isEmpty && initial != null) _show(initial);
  }

  Future<void> _position() async {
    final width = await _channel.invokeMethod<double>(
      MethodNames.positionCaption,
    );
    if (!mounted || width == null) return;
    setState(() {
      _limit = width;
      _size = null;
    });
  }

  void _show(Map value) {
    setState(() {
      if (value['failure'] != _view['failure'] ||
          value['index'] != _view['index']) {
        _hint = null;
      }
      _view = value;
    });
  }

  @override
  void dispose() {
    _leave?.cancel();
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  void _checkWidth(int draft) {
    if (!mounted || draft != _view['draft']) return;
    final paragraph =
        _draftText.currentContext?.findRenderObject() as RenderParagraph?;
    if (paragraph == null || !paragraph.didExceedMaxLines) return;
    if (_controls &&
        paragraph.getMaxIntrinsicWidth(double.infinity) <=
            _limit! - 2 * _outset) {
      return;
    }
    unawaited(
      _channel.invokeMethod<void>(DartEngineMethodNames.captionOverflow, {
        'draft': draft,
      }),
    );
  }

  void _resize(Duration _) {
    final size = _content.currentContext?.size;
    if (size == null || size == _size || size.isEmpty) return;
    _size = size;
    unawaited(
      _channel.invokeMethod<double>(MethodNames.positionCaption, {
        'width': size.width,
        'height': size.height,
        'bottomInset': _outset,
      }),
    );
  }

  Future<void> _action(CaptionAction action) async {
    try {
      await _channel.invokeMethod<void>(DartEngineMethodNames.captionAction, {
        'action': action.name,
      });
    } on PlatformException catch (error) {
      if (mounted) _show({..._view, 'error': error.message ?? error.code});
    }
  }

  void _hover(bool active) {
    _leave?.cancel();
    if (active) {
      if (!_visible) {
        setState(() {
          _visible = true;
          _controls = true;
        });
      }
      return;
    }
    _leave = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  Widget _line(
    String text, {
    bool original = false,
    bool last = false,
    bool retry = false,
    String? failure,
  }) {
    final tools = last && _controls;
    final paused = _view['paused'] == true;
    final buttons = [
      (
        CaptionAction.pause,
        paused ? LucideIcons.play : LucideIcons.pause,
        paused ? '继续' : '暂停',
      ),
      (CaptionAction.adjust, LucideIcons.slidersHorizontal, '调整'),
      (CaptionAction.close, LucideIcons.x, '关闭'),
    ];
    final style = TextStyle(
      color: Colors.white.withValues(alpha: original ? 0.75 : 1),
      fontSize: original ? 11 : 15,
    );
    return Stack(
      alignment: Alignment.centerRight,
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: last ? _outset - _gap : 0,
            right: last ? _outset - _gap : 0,
            bottom: last ? _outset : 0,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: _gap, vertical: 1),
            decoration: BoxDecoration(
              color: AppColors.scrim,
              borderRadius: BorderRadius.circular(3),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    text,
                    key: last && original && _view['draft'] != null
                        ? _draftText
                        : null,
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (retry) ...[
                  const SizedBox(width: 8),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => _action(CaptionAction.retry),
                      child: Text(
                        _view['needsModel'] == true ? '打开设置' : '重试',
                        style: style,
                      ),
                    ),
                  ),
                ],
                if (failure != null) ...[
                  const SizedBox(width: 8),
                  AppTooltip(
                    message: failure,
                    child: LineIcon(
                      LucideIcons.circleAlert,
                      size: _glyph,
                      color: AppColors.error(true),
                    ),
                  ),
                ],
                if (tools)
                  AnimatedOpacity(
                    opacity: _visible ? 1 : 0,
                    duration: MotionMetrics.iconSwitchDuration,
                    onEnd: () {
                      if (!_visible && mounted) {
                        setState(() => _controls = false);
                      }
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(width: 8),
                        Container(
                          width: 0.5,
                          height: _glyph,
                          color: Colors.white.withValues(alpha: 0.3),
                        ),
                        for (final button in buttons) ...[
                          const SizedBox(width: _gap),
                          LineIcon(
                            button.$2,
                            size: _glyph,
                            color: Colors.white,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (tools)
          for (final (index, button) in buttons.indexed)
            Positioned(
              right: (buttons.length - 1 - index) * (_glyph + _gap),
              bottom: 0,
              child: Semantics(
                label: button.$3,
                button: true,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _action(button.$1),
                    child: const SizedBox.square(
                      dimension: GlassMetrics.hitSize,
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  Widget _sentence(Map line, CaptionMode mode, {required bool current}) {
    final original = line['original'] as String;
    final translation = line['translation'] as String;
    final showTranslation =
        mode != CaptionMode.original && translation.isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        if (showTranslation && mode == CaptionMode.bilingual)
          _line(original, original: true),
        _line(
          showTranslation ? translation : original,
          original: !showTranslation,
          last: current,
          failure: line['failure'] as String?,
        ),
      ],
    );
  }

  Widget _sentences(CaptionMode mode) {
    final current = _sentence(_view, mode, current: true);
    final previous = _view['previous'] as Map?;
    if (previous == null) return current;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Opacity(
          opacity: 0.45,
          child: _sentence(previous, mode, current: false),
        ),
        TweenAnimationBuilder<double>(
          key: ValueKey(_view['index']),
          duration: reduced ? Duration.zero : const Duration(milliseconds: 350),
          tween: Tween(begin: reduced ? 1 : 0, end: 1),
          builder: (context, progress, child) {
            WidgetsBinding.instance.addPostFrameCallback(_resize);
            return Padding(
              padding: EdgeInsets.only(bottom: _outset * (1 - progress)),
              child: ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  widthFactor: 1,
                  heightFactor: progress,
                  child: child,
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.only(top: _gap),
            child: current,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_limit == null || _view.isEmpty) return const SizedBox.shrink();
    WidgetsBinding.instance.addPostFrameCallback(_resize);
    final original = _view['original'] as String? ?? '';
    if (_view['draft'] case final int draft) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkWidth(draft));
    }
    final mode = CaptionMode.values.byName(_view['mode'] as String);
    final error = _view['error'] as String?;
    final status = _view['status'] as String?;
    final progress = _view['progress'] as double?;
    return Material(
      type: MaterialType.transparency,
      child: OverflowBox(
        alignment: Alignment.bottomCenter,
        minWidth: 0,
        minHeight: 0,
        maxWidth: _limit,
        maxHeight: double.infinity,
        child: MouseRegion(
          key: _content,
          onEnter: (_) => _hover(true),
          onExit: (_) => _hover(false),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) =>
                _channel.invokeMethod<void>(MethodNames.startWindowDrag),
            child: AppTooltipScope(
              onShow: (message, _) => setState(() => _hint = message),
              onHide: () {
                if (mounted && _hint != null) setState(() => _hint = null);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  if (_hint != null) _line(_hint!, original: true),
                  if (error != null)
                    _line(error, last: true, retry: true)
                  else if (status != null)
                    _line(
                      progress == null
                          ? status
                          : '$status ${(progress * 100).round()}%',
                      last: true,
                    )
                  else if (original.isEmpty)
                    _line(_view['paused'] == true ? '已暂停' : '实时字幕', last: true)
                  else
                    _sentences(mode),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
