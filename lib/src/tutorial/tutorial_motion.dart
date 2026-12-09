import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common/constants/style/app_colors.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/widgets/glass/native_glass.dart';
import '../common/widgets/motion/app_motion.dart';
import 'tutorial_constants.dart';

class SimulatedSelectionText extends StatefulWidget {
  const SimulatedSelectionText({
    super.key,
    required this.text,
    required this.animating,
    required this.selected,
    required this.onSelected,
  });

  final String text;
  final bool animating;
  final bool selected;
  final VoidCallback onSelected;

  @override
  State<SimulatedSelectionText> createState() => _SimulatedSelectionTextState();
}

class _SimulatedSelectionTextState extends State<SimulatedSelectionText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: TutorialMotionMetrics.selectSweepDuration,
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant SimulatedSelectionText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animating != widget.animating) _sync();
  }

  void _sync() {
    if (widget.animating) {
      _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = NativeGlassTheme.accentOf(context);
    final reduced = AppMotion.reduced(context);
    final style =
        theme.textTheme.titleMedium ??
        const TextStyle(fontSize: 16, fontWeight: FontWeight.w500);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.animating ? widget.onSelected : null,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (widget.selected)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
                ),
              ),
            )
          else if (widget.animating && reduced)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
                  border: Border.all(color: accent, width: 1),
                ),
              ),
            )
          else if (widget.animating)
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final raw = _controller.value;
                  final progress = raw <= 0.62
                      ? Curves.easeOutCubic.transform(raw / 0.62)
                      : raw <= 0.86
                      ? 1.0
                      : math.max(0.0, 1.0 - (raw - 0.86) / 0.14);
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth * progress;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: width,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.24),
                                borderRadius: BorderRadius.circular(
                                  GlassMetrics.smallRadius,
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: math.max(0.0, width - 1),
                            top: -2,
                            bottom: -2,
                            width: 2,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(1),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: SelectableText(
              widget.text,
              style: style.copyWith(color: theme.colorScheme.onSurface),
              onSelectionChanged: (selection, _) {
                if (widget.animating && !selection.isCollapsed) {
                  widget.onSelected();
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

class ScrollingLiveSampleBox extends StatefulWidget {
  const ScrollingLiveSampleBox({super.key});

  @override
  State<ScrollingLiveSampleBox> createState() => _ScrollingLiveSampleBoxState();
}

class _ScrollingLiveSampleBoxState extends State<ScrollingLiveSampleBox> {
  static const _lines = [
    'Welcome to TranSnap Live Region Translation.',
    'Subtitles and scrolling feeds translate continuously.',
    'Keep working normally beneath the click-through overlay.',
    'Frame this scrolling box to preview live translation.',
  ];

  final _scrollController = ScrollController();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || AppMotion.reduced(context)) return;
      _timer = Timer.periodic(const Duration(milliseconds: 32), (_) {
        if (!mounted || !_scrollController.hasClients) return;
        final max = _scrollController.position.maxScrollExtent;
        if (max <= 0) return;
        final next = _scrollController.offset + 0.65;
        _scrollController.jumpTo(next >= max * 0.5 ? 0 : next);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = [..._lines, ..._lines];
    final theme = Theme.of(context);
    return SizedBox(
      height: 112,
      child: ListView.separated(
        controller: _scrollController,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: items.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          thickness: GlassMetrics.groupDividerThickness,
          color: theme.dividerColor,
        ),
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space8),
          child: Text(items[index], style: theme.textTheme.bodyMedium),
        ),
      ),
    );
  }
}

class TutorialMcpDemo extends StatelessWidget {
  const TutorialMcpDemo({super.key});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(TutorialMotionMetrics.mcpDemoRadius);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: radius,
          side: BorderSide(
            color: AppColors.hairline(
              Theme.of(context).brightness == Brightness.dark,
            ),
            width: GlassMetrics.groupBorderWidth,
          ),
        ),
      ),
      child: ClipRSuperellipse(
        borderRadius: radius,
        child: Image(
          image: AppMotion.reduced(context)
              ? const _McpDemoFirstFrame()
              : const AssetImage(TutorialMotionMetrics.mcpDemoAsset),
          width: double.infinity,
          fit: BoxFit.fitWidth,
          semanticLabel: 'AI 客户端通过 TranSnap MCP 操作文本编辑',
        ),
      ),
    );
  }
}

typedef _StillAssetKey = ({AssetBundle bundle, String firstFrameOf});

class _McpDemoFirstFrame extends ImageProvider<_StillAssetKey> {
  const _McpDemoFirstFrame();

  @override
  Future<_StillAssetKey> obtainKey(ImageConfiguration configuration) async => (
    bundle: configuration.bundle ?? rootBundle,
    firstFrameOf: TutorialMotionMetrics.mcpDemoAsset,
  );

  @override
  ImageStreamCompleter loadImage(
    _StillAssetKey key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(_load(key));

  Future<ImageInfo> _load(_StillAssetKey key) async {
    final data = await key.bundle.load(key.firstFrameOf);
    return ImageInfo(
      image: await decodeImageFromList(Uint8List.sublistView(data)),
    );
  }
}
