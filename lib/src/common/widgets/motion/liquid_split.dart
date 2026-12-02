part of 'app_motion.dart';

class LiquidBlockSplit extends StatefulWidget {
  const LiquidBlockSplit({
    super.key,
    required this.origin,
    required this.order,
    required this.entering,
    required this.child,
  });

  final GlobalKey origin;
  final int order;
  final bool entering;
  final Widget child;

  @override
  State<LiquidBlockSplit> createState() => _LiquidBlockSplitState();
}

class _LiquidBlockSplitState extends State<LiquidBlockSplit>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController.unbounded(vsync: this);
  final _selfKey = GlobalKey();
  Offset? _delta;
  double _scaleX = 1;
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    _delay?.cancel();
    _progress.dispose();
    super.dispose();
  }

  void _measure() {
    if (!mounted) return;
    final origin = widget.origin.currentContext?.findRenderObject();
    final self = _selfKey.currentContext?.findRenderObject();
    if (!widget.entering ||
        AppMotion.reduced(context) ||
        origin is! RenderBox ||
        self is! RenderBox ||
        !origin.hasSize ||
        !self.hasSize) {
      _progress.value = 1;
      setState(() => _delta = Offset.zero);
      return;
    }
    final from = origin.localToGlobal(Offset.zero) & origin.size;
    final to = self.localToGlobal(Offset.zero) & self.size;
    _progress.value = 0;
    setState(() {
      _delta = Offset(from.center.dx - to.center.dx, from.top - to.top);
      _scaleX = from.width / to.width;
    });
    _delay = Timer(MotionMetrics.blockSplitStagger * widget.order, _expand);
  }

  void _expand() {
    _delay?.cancel();
    if (!mounted) return;
    _progress
        .animateWith(
          SpringSimulation(
            AppMotion.bouncySpring,
            _progress.value,
            1,
            _progress.velocity,
          ),
        )
        .then((_) {
          if (mounted) _progress.value = 1;
        });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _progress,
    child: KeyedSubtree(key: _selfKey, child: widget.child),
    builder: (context, child) {
      final delta = _delta;
      final rest = delta == null ? 0.0 : 1 - _progress.value;
      final blur = MotionMetrics.blockSplitBlur * rest.clamp(0.0, 1.0);
      final opacity = delta == null
          ? 0.0
          : (MotionMetrics.blockSplitOpacity +
                    (1 - MotionMetrics.blockSplitOpacity) * _progress.value)
                .clamp(0.0, 1.0);
      return Opacity(
        opacity: opacity,
        child: Transform(
          alignment: Alignment.topCenter,
          transform: Matrix4.translationValues(
            (delta?.dx ?? 0) * rest,
            (delta?.dy ?? 0) * rest,
            0,
          )..scaleByDouble(1 + (_scaleX - 1) * rest, 1, 1, 1),
          child: ImageFiltered(
            enabled: blur > 0.01,
            imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: child,
          ),
        ),
      );
    },
  );
}

class LiquidSplit extends StatefulWidget {
  const LiquidSplit({
    super.key,
    required this.flexKey,
    required this.axis,
    this.lead,
    this.spacing = 4,
    this.scrollable = false,
    required this.items,
    required this.anchor,
    required this.color,
    this.collapsing = false,
    this.onCollapsed,
  });

  final Key flexKey;
  final Axis axis;
  final Widget? lead;
  final double spacing;
  final bool scrollable;
  final List<Widget> items;
  final GlobalKey anchor;
  final Color color;
  final bool collapsing;
  final VoidCallback? onCollapsed;

  @override
  State<LiquidSplit> createState() => _LiquidSplitState();
}

class _LiquidSplitState extends State<LiquidSplit>
    with SingleTickerProviderStateMixin {
  late final _ticker = createTicker(_tick);
  final _stackKey = GlobalKey();
  late List<GlobalKey> _itemKeys = _keys(widget.items.length);

  List<Offset>? _deltas;

  Rect? _anchorRect;

  List<double> _from = const [];

  List<double> _progress = const [];

  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: math
        .pow(
          2 *
              math.pi /
              (MotionMetrics.liquidExpandDuration.inMicroseconds / 1e6),
          2,
        )
        .toDouble(),
    ratio: MotionMetrics.liquidExpandDampingRatio,
  );

  static final _collapseSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: math
        .pow(
          2 *
              math.pi /
              (MotionMetrics.liquidCollapseDuration.inMicroseconds / 1e6),
          2,
        )
        .toDouble(),
    ratio: 1.0,
  );

  static const _tolerance = Tolerance(distance: 0.01, velocity: 0.05);

  static List<GlobalKey> _keys(int count) =>
      List.generate(count, (_) => GlobalKey());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  void _notifyCollapsedAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.collapsing) widget.onCollapsed?.call();
    });
  }

  @override
  void didUpdateWidget(covariant LiquidSplit oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.axis != oldWidget.axis) {
      _ticker.stop();
      _anchorRect = null;
      _deltas = const [];
      _from = const [];
      _progress = const [];
      if (widget.collapsing) _notifyCollapsedAfterFrame();
      return;
    }
    if (widget.items.length != oldWidget.items.length) {
      _ticker.stop();
      _itemKeys = _keys(widget.items.length);
      _anchorRect = null;
      if (widget.collapsing) {
        _deltas = const [];
        _from = const [];
        _progress = const [];
        _notifyCollapsedAfterFrame();
        return;
      }
      if (_deltas != null) {
        _deltas = const [];
        _from = const [];
        _progress = const [];
      }
      return;
    }
    if (widget.anchor != oldWidget.anchor) {
      _ticker.stop();
      _anchorRect = null;
      if (widget.collapsing) {
        _deltas = const [];
        _from = const [];
        _progress = const [];
        _notifyCollapsedAfterFrame();
        return;
      }
      _deltas = null;
      _from = const [];
      _progress = const [];
      WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
      return;
    }
    if (widget.collapsing != oldWidget.collapsing) {
      final count = _itemKeys.length;
      if (AppMotion.reduced(context) || _deltas == null || _deltas!.isEmpty) {
        _ticker.stop();
        if (widget.collapsing) {
          _notifyCollapsedAfterFrame();
        } else if (_deltas != null) {
          _from = List.filled(count, 1.0);
          _progress = List.filled(count, 1.0);
        }
        return;
      }
      if (widget.collapsing) {
        final current = _progress.length == count
            ? List<double>.of(_progress)
            : List<double>.filled(count, 1.0);
        if (current.every((value) => value <= 0.001)) {
          _ticker.stop();
          _from = List.filled(count, 0.0);
          _progress = List.filled(count, 0.0);
          _notifyCollapsedAfterFrame();
          return;
        }
        _from = current;
        _ticker
          ..stop()
          ..start();
      } else {
        final current = _progress.length == count
            ? List<double>.of(_progress)
            : List<double>.filled(count, 0.0);
        _from = current;
        if (current.every((value) => value >= 0.999)) {
          _ticker.stop();
          _progress = List.filled(count, 1.0);
          return;
        }
        _ticker
          ..stop()
          ..start();
      }
    }
  }

  void _begin() {
    if (!mounted) return;
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final anchor =
        widget.anchor.currentContext?.findRenderObject() as RenderBox?;
    final boxes = <RenderBox>[
      for (final key in _itemKeys)
        if (key.currentContext?.findRenderObject() case final RenderBox box)
          if (box.hasSize) box,
    ];
    if (AppMotion.reduced(context) ||
        stack == null ||
        !stack.hasSize ||
        anchor == null ||
        !anchor.hasSize ||
        boxes.length != _itemKeys.length ||
        boxes.isEmpty) {
      setState(() {
        _anchorRect = null;
        _deltas = const [];
        _from = const [];
        _progress = const [];
      });
      if (widget.collapsing) _notifyCollapsedAfterFrame();
      return;
    }
    final anchorTopLeft = stack.globalToLocal(
      anchor.localToGlobal(Offset.zero),
    );
    final anchorRect = anchorTopLeft & anchor.size;
    final deltas = <Offset>[];
    for (final box in boxes) {
      final center = stack.globalToLocal(
        box.localToGlobal(box.size.center(Offset.zero)),
      );
      deltas.add(anchorRect.center - center);
    }
    final initial = widget.collapsing ? 1.0 : 0.0;
    setState(() {
      _anchorRect = anchorRect;
      _deltas = deltas;
      _from = List.filled(deltas.length, initial);
      _progress = List.filled(deltas.length, initial);
    });
    _ticker
      ..stop()
      ..start();
  }

  void _tick(Duration elapsed) {
    final count = _itemKeys.length;
    if (_deltas == null || _deltas!.length != count || count == 0) {
      _ticker.stop();
      if (widget.collapsing) widget.onCollapsed?.call();
      return;
    }
    final seconds = elapsed.inMicroseconds / 1e6;
    final collapsing = widget.collapsing;
    final stagger =
        (collapsing
                ? MotionMetrics.liquidCollapseStagger
                : MotionMetrics.liquidStagger)
            .inMicroseconds /
        1e6;
    final spring = collapsing ? _collapseSpring : _spring;
    final to = collapsing ? 0.0 : 1.0;
    final starts = _from.length == count
        ? _from
        : List<double>.filled(count, collapsing ? 1.0 : 0.0);
    var done = true;
    final progress = <double>[];
    for (var index = 0; index < count; index++) {
      final start = starts[index];
      if ((start - to).abs() < 0.001) {
        progress.add(to);
        continue;
      }
      final order = collapsing ? count - 1 - index : index;
      final time = math.max(0.0, seconds - order * stagger);
      final simulation = SpringSimulation(
        spring,
        start,
        to,
        0,
        tolerance: _tolerance,
      );
      progress.add(simulation.x(time));
      if (!simulation.isDone(time)) done = false;
    }
    setState(() => _progress = progress);
    if (!done) return;
    _ticker.stop();
    setState(() {
      _from = List<double>.filled(count, to);
      _progress = List<double>.filled(count, to);
    });
    if (collapsing) widget.onCollapsed?.call();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final deltas = _deltas;
    final count = _itemKeys.length;
    final validDeltas =
        deltas != null && deltas.length == count && _progress.length == count;
    final transformable = validDeltas && count > 0 && deltas.isNotEmpty;
    final moving = _ticker.isActive && transformable;
    final keepOffset = moving || (widget.collapsing && transformable);
    var blobFactor = 0.0;
    if (moving) {
      final peak = _progress.fold<double>(0.0, (best, value) {
        final remaining = widget.collapsing
            ? value.clamp(0.0, 1.0)
            : (1.0 - value).clamp(0.0, 1.0);
        return math.max(best, remaining);
      });
      blobFactor = widget.collapsing
          ? ((peak - 0.05) / 0.55).clamp(0.0, 1.0)
          : ((peak - 0.12) / 0.55).clamp(0.0, 1.0);
    }
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final flex = Flex(
      key: widget.scrollable ? null : widget.flexKey,
      direction: widget.axis,
      mainAxisSize: MainAxisSize.min,
      spacing: widget.spacing,
      children: [
        ?widget.lead,
        for (final (index, item) in widget.items.indexed)
          KeyedSubtree(
            key: _itemKeys[index],
            child: deltas == null
                ? Opacity(opacity: 0, child: item)
                : !keepOffset
                ? item
                : Transform.translate(
                    offset: deltas[index] * (1 - _progress[index]),
                    child: item,
                  ),
          ),
      ],
    );
    final layout = widget.scrollable
        ? SingleChildScrollView(
            key: widget.flexKey,
            scrollDirection: widget.axis,
            clipBehavior: moving ? Clip.none : Clip.hardEdge,
            child: flex,
          )
        : flex;
    return Stack(
      key: _stackKey,
      clipBehavior: Clip.none,
      children: [
        if (moving &&
            blobFactor > 0.001 &&
            stackBox != null &&
            stackBox.hasSize)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: MotionMetrics.liquidOpacity * blobFactor,
                child: ColorFiltered(
                  colorFilter: const ColorFilter.matrix([
                    1,
                    0,
                    0,
                    0,
                    0,
                    0,
                    1,
                    0,
                    0,
                    0,
                    0,
                    0,
                    1,
                    0,
                    0,
                    0,
                    0,
                    0,
                    22,
                    -9 * 255,
                  ]),
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: MotionMetrics.liquidBlur,
                      sigmaY: MotionMetrics.liquidBlur,
                    ),
                    child: CustomPaint(
                      painter: _LiquidPainter(
                        color: widget.color,
                        anchor: _anchorRect,
                        items: [
                          for (final (index, key) in _itemKeys.indexed)
                            if (key.currentContext?.findRenderObject()
                                case final RenderBox box)
                              if (box.hasSize)
                                stackBox.globalToLocal(
                                          box.localToGlobal(Offset.zero),
                                        ) +
                                        deltas[index] * (1 - _progress[index]) &
                                    box.size,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        IgnorePointer(ignoring: widget.collapsing, child: layout),
      ],
    );
  }
}

class _LiquidPainter extends CustomPainter {
  _LiquidPainter({
    required this.color,
    required this.anchor,
    required this.items,
  });

  final Color color;
  final Rect? anchor;
  final List<Rect> items;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final rect in [?anchor, ...items]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(8)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LiquidPainter oldDelegate) => true;
}
