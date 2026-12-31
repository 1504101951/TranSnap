import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/constants/style/app_colors.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/utils/geometry.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../../common/widgets/motion/app_motion.dart';
import 'document_images.dart';
import 'document_session.dart';

class DocumentView extends StatefulWidget {
  const DocumentView({
    super.key,
    required this.pages,
    required this.index,
    required this.zoom,
    required this.edge,
    required this.images,
    required this.retry,
  });

  final List<DocumentPage> pages;
  final int index;
  final double zoom;
  final int edge;
  final DocumentImages images;
  final VoidCallback retry;

  @override
  State<DocumentView> createState() => _DocumentViewState();
}

class _DocumentViewState extends State<DocumentView> {
  late final _numbers = [for (final page in widget.pages) page.number];
  final _hovered = ValueNotifier<int?>(null);
  final _pan = ValueNotifier(Offset.zero);

  List<DocumentChanges?> _shown = const [];

  List<DocumentChanges?> _changes() => [
    for (final (index, page) in widget.pages.indexed)
      (index - widget.index).abs() <= 1 ? page.changes : null,
  ];

  void _show() => widget.images.show(
    _numbers,
    widget.index,
    widget.edge,
    widget.zoom,
    _shown = _changes(),
  );

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void didUpdateWidget(covariant DocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _pan.value = Offset.zero;
      _hovered.value = null;
    } else if (oldWidget.zoom != widget.zoom) {
      _pan.value *= widget.zoom / oldWidget.zoom;
    }
    if (widget.zoom == 1) _pan.value = Offset.zero;
    if (oldWidget.index != widget.index ||
        oldWidget.zoom != widget.zoom ||
        oldWidget.edge != widget.edge ||
        !listEquals(_shown, _changes())) {
      _show();
    }
  }

  @override
  void dispose() {
    _pan.dispose();
    _hovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.images,
    builder: (context, _) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final page = widget.pages[widget.index];
      final error = widget.images.error ?? page.error;
      final labelStyle = TextStyle(
        fontSize: GlassMetrics.captionFont,
        fontWeight: FontWeight.w600,
        color: AppColors.onSurfaceTertiary(dark),
      );
      return Column(
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              Expanded(child: Text('原文', style: labelStyle)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('译文', style: labelStyle),
                    if (error != null)
                      NativeGlassBanner(
                        message: error,
                        actionLabel: '重试',
                        onAction: widget.images.error != null
                            ? () => setState(_show)
                            : widget.retry,
                      )
                    else if (page.result?.alreadyTarget == true)
                      const NativeGlassBanner(
                        message: '本页已是目标语言',
                        tone: NativeGlassBannerTone.info,
                      ),
                  ],
                ),
              ),
            ],
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(
                  (constraints.maxWidth - 16) / 2,
                  constraints.maxHeight,
                );
                final image = widget.images.image;
                final translation = widget.images.translated;
                final content = image == null
                    ? Size.zero
                    : applyBoxFit(
                            BoxFit.contain,
                            Size(
                              image.width.toDouble(),
                              image.height.toDouble(),
                            ),
                            size,
                          ).destination *
                          widget.zoom;
                final limit = Offset(
                  math.max(0, content.width - size.width) / 2,
                  math.max(0, content.height - size.height) / 2,
                );
                Offset clamp(Offset offset) => Offset(
                  offset.dx.clamp(-limit.dx, limit.dx),
                  offset.dy.clamp(-limit.dy, limit.dy),
                );
                void move(Offset delta) {
                  _pan.value = clamp(clamp(_pan.value) + delta);
                }

                Widget pane(bool translated) => Expanded(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerSignal: (event) {
                      if (event is PointerScrollEvent) move(-event.scrollDelta);
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (details) => move(details.delta),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (image != null)
                            ValueListenableBuilder(
                              valueListenable: _pan,
                              child: _surface(
                                translated ? translation ?? image : image,
                                page,
                                content,
                                dark,
                                translated: translated,
                              ),
                              builder: (_, pan, child) => Positioned.fromRect(
                                rect: Rect.fromCenter(
                                  center: size.center(Offset.zero) + clamp(pan),
                                  width: content.width,
                                  height: content.height,
                                ),
                                child: child!,
                              ),
                            ),
                          if (translated)
                            Center(
                              child: IgnorePointer(
                                child: BusyRing(
                                  key: ValueKey(page.number),
                                  active:
                                      error == null &&
                                      (page.pending ||
                                          (page.changes != null &&
                                              translation == null)),
                                  color: NativeGlassTheme.accentOf(context),
                                  child: const SizedBox.square(
                                    dimension: GlassMetrics.hitSize,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
                return Row(spacing: 16, children: [pane(false), pane(true)]);
              },
            ),
          ),
        ],
      );
    },
  );

  Widget _surface(
    ui.Image image,
    DocumentPage page,
    Size size,
    bool dark, {
    required bool translated,
  }) {
    final radius = BorderRadius.circular(4);
    final accent = NativeGlassTheme.accentOf(context);
    final bounds = Offset.zero & size;
    final layout = page.layout;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: AppColors.hairline(dark), width: 0.5),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RawImage(image: image, fit: BoxFit.fill),
            if (layout != null)
              for (final rect in page.marks(translated: translated))
                Positioned.fromRect(
                  rect: mapRectToFitted(rect, layout.size, bounds),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.2),
                      borderRadius: radius,
                    ),
                  ),
                ),
            if (layout != null)
              for (var index = 0; index < layout.blocks.length; index++)
                Positioned.fromRect(
                  key: ValueKey((page.number, index)),
                  rect: mapRectToFitted(
                    page.area(index, translated: translated),
                    layout.size,
                    bounds,
                  ),
                  child: MouseRegion(
                    onEnter: (_) => _hovered.value = index,
                    onExit: (_) {
                      if (_hovered.value == index) _hovered.value = null;
                    },
                    child: const SizedBox.expand(),
                  ),
                ),
            if (layout != null)
              ValueListenableBuilder(
                valueListenable: _hovered,
                builder: (_, hovered, _) => IgnorePointer(
                  child: Stack(
                    children: [
                      if (hovered != null)
                        Positioned.fromRect(
                          rect: mapRectToFitted(
                            page.area(hovered, translated: translated),
                            layout.size,
                            bounds,
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              border: Border.all(color: accent),
                              borderRadius: radius,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
