import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../common/widgets/icon/line_icon.dart';
import '../../common/constants/style/app_colors.dart';
import '../../common/constants/style/appearance_modes.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/style/interaction_metrics.dart';
import '../../common/constants/style/motion_metrics.dart';
import '../../common/constants/translation/text_mode.dart';

import 'package:material_ui/material_ui.dart';

import '../../common/widgets/recognition/recognized_code_row.dart';
import '../../common/widgets/recognition/markdown_view.dart';

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../common/widgets/motion/app_motion.dart';
import '../../common/widgets/feedback/app_tooltip.dart';
import '../../common/widgets/glass/glass_icon_button.dart';
import '../../common/widgets/glass/native_glass.dart';

import '../selection/selection_session.dart';
import '../language/readings.dart';
import 'reading_text.dart';
import '../../common/preferences/app_settings.dart';
import '../../common/widgets/dictionary/dictionary_definition.dart';
import '../engine/translation_types.dart';

class TranslationOverlay extends StatefulWidget {
  const TranslationOverlay({
    super.key,
    required this.session,
    required this.onActivate,
    required this.onDismiss,
    required this.onDrag,
    required this.onMode,
    required this.onService,
    required this.onLanguages,
    required this.onSwapLanguages,
    required this.onSpeak,
    required this.onAddVocabulary,
    this.onTogglePinned,
    this.onReplace,
    this.replaceFailure,
    this.onAddModelService,
    this.onOpenCodeLink,
    this.onCollapse,
    this.onExpand,
    this.speakingSource,
  });

  static const triggerSize = Size(72, 28);
  static Size get triggerWindowSize =>
      GlassAppearance.current.value.material == GlassMaterials.native
      ? Size(triggerSize.width, GlassMetrics.hitSize)
      : triggerSize;
  final SelectionSession session;
  final VoidCallback onActivate;
  final VoidCallback onDismiss;
  final VoidCallback onDrag;
  final Future<bool> Function(String url)? onOpenCodeLink;
  final VoidCallback? onCollapse;
  final VoidCallback? onExpand;
  final ValueChanged<TextMode> onMode;

  final ValueChanged<String> onService;
  final void Function(String? source, String target) onLanguages;
  final VoidCallback onSwapLanguages;

  final ValueChanged<bool> onSpeak;

  final VoidCallback onAddVocabulary;

  final VoidCallback? onTogglePinned;
  final VoidCallback? onReplace;
  final String? replaceFailure;
  final VoidCallback? onAddModelService;

  final bool? speakingSource;

  static const modeLabels = {
    TextMode.translate: '翻译',
    TextMode.polish: '润色',
    TextMode.correct: '纠错',
    TextMode.explain: '解释',
  };

  static const cardSize = Size(720, 420);
  static const autoLanguage = 'auto';

  static const sourceStyle = TextStyle(
    fontSize: GlassMetrics.headingFont,
    height: 23 / GlassMetrics.headingFont,
  );
  static const sentenceStyle = TextStyle(
    fontSize: GlassMetrics.sentenceFont,
    height: 26 / GlassMetrics.sentenceFont,
  );
  static const wordStyle = TextStyle(
    fontSize: GlassMetrics.wordFont,
    height: 34 / GlassMetrics.wordFont,
    fontWeight: FontWeight.w600,
  );

  @override
  State<TranslationOverlay> createState() => _TranslationOverlayState();
}

class _TranslationOverlayState extends State<TranslationOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: MotionMetrics.overlayExpandContent,
    reverseDuration: MotionMetrics.overlayCollapseContent,
  );
  late final CurvedAnimation _cardReveal = CurvedAnimation(
    parent: _morph,
    curve: MotionMetrics.overlayCardIn,
    reverseCurve: MotionMetrics.overlayCardOut,
  );
  late final CurvedAnimation _labelConceal = CurvedAnimation(
    parent: _morph,
    curve: MotionMetrics.overlayLabelOut,
    reverseCurve: MotionMetrics.overlayLabelIn,
  );
  (String?, int)? _hoveredParagraph;
  TranslationPhase? _lastPhase;
  String? _lastSessionId;
  int _sweepCount = 0;
  String? _codeFeedback;
  final Map<String, int> _copyTriggers = {};
  final ScrollController _sourceScroll = ScrollController();
  final ScrollController _resultScroll = ScrollController();
  bool _alignPairs = false;
  bool _linkingScroll = false;

  @override
  void initState() {
    super.initState();
    _sourceScroll.addListener(() => _linkScroll(_sourceScroll, _resultScroll));
    _resultScroll.addListener(() => _linkScroll(_resultScroll, _sourceScroll));
    _syncSessionState(animate: false);
    widget.session.addListener(_onSessionChanged);
  }

  @override
  void didUpdateWidget(TranslationOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_onSessionChanged);
      widget.session.addListener(_onSessionChanged);
      _syncSessionState(animate: false);
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChanged);
    _cardReveal.dispose();
    _labelConceal.dispose();
    _morph.dispose();
    _sourceScroll.dispose();
    _resultScroll.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    setState(() => _syncSessionState(animate: !AppMotion.reduced(context)));
  }

  bool get _expanded =>
      widget.session.isExpanded && !widget.session.isCollapsed;

  void _syncMorph({required bool animate}) {
    if (!animate) {
      _morph.value = _expanded ? 1 : 0;
      return;
    }
    if (_expanded) {
      _morph.forward();
    } else {
      _morph.reverse();
    }
  }

  void _syncSessionState({required bool animate}) {
    final phase = widget.session.snapshot.phase;
    final id = widget.session.sessionId;
    _syncMorph(animate: animate && _lastSessionId == id);
    if (_lastSessionId != id || phase == TranslationPhase.idle) {
      _codeFeedback = null;
      _lastSessionId = id;
      _copyTriggers.clear();
      _hoveredParagraph = null;
      Tooltip.dismissAllToolTips();
      if (_sourceScroll.hasClients) _sourceScroll.jumpTo(0);
      if (_resultScroll.hasClients) _resultScroll.jumpTo(0);
    }
    if (_lastPhase != phase) {
      _lastPhase = phase;
      if (phase == TranslationPhase.completed) {
        _sweepCount += 1;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.session.snapshot.phase == TranslationPhase.idle) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: _morph,
      child: widget.session.isExpanded ? _card(context) : null,
      builder: (context, card) => LayoutBuilder(
        builder: (context, constraints) =>
            _shell(context, constraints.biggest, card),
      ),
    );
  }

  Widget _shell(BuildContext context, Size window, Widget? card) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final appearance = GlassAppearance.current.value;
    final expanded = _expanded;
    final extent = TranslationOverlay.cardSize;
    final triggerHeight = TranslationOverlay.triggerWindowSize.height;
    final growth =
        ((window.height - triggerHeight) / (extent.height - triggerHeight))
            .clamp(0.0, 1.0);
    final slop =
        (triggerHeight - TranslationOverlay.triggerSize.height) /
        2 *
        (1 - growth);
    final radius = ui.lerpDouble(
      appearance.overlayRadius(GlassMetrics.controlRadius),
      appearance.overlayRadius(GlassMetrics.panelRadius),
      growth,
    )!;
    final activate = widget.session.isCollapsed
        ? (widget.onExpand ?? widget.session.expand)
        : widget.onActivate;
    return BouncyPresence(
      key: ValueKey('overlay-${widget.session.sessionId}'),
      fromScale: ui.lerpDouble(0.88, 0.94, growth)!,
      quick: true,
      child: GestureDetector(
        excludeFromSemantics: true,
        behavior: expanded
            ? HitTestBehavior.deferToChild
            : HitTestBehavior.opaque,
        onPanStart: expanded ? null : (_) => widget.onDrag(),
        onTap: expanded ? null : activate,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: slop),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_morph.value > 0)
                IgnorePointer(
                  key: const ValueKey('overlay-material'),
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(radius),
                    child: NativeGlassSurface(
                      material: true,
                      windowTint: true,
                      radius: appearance.overlayRadius(
                        GlassMetrics.panelRadius,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              IgnorePointer(
                ignoring: expanded,
                child: NativeGlassButtonFeedback(
                  radius: radius,
                  enabled: !expanded,
                  child: DecoratedBox(
                    key: const ValueKey('overlay-shell'),
                    decoration: ShapeDecoration(
                      color: Color.lerp(
                        AppColors.panel(dark),
                        AppColors.panel(dark).withValues(alpha: 0),
                        _morph.value,
                      ),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(radius),
                        side: BorderSide(
                          color: Color.lerp(
                            AppColors.trayEdge(dark),
                            AppColors.edge(dark),
                            _morph.value,
                          )!,
                          width: GlassMetrics.groupBorderWidth,
                        ),
                      ),
                    ),
                    child: SizedBox.expand(
                      child: Visibility(
                        visible: _labelConceal.value < 1,
                        child: Opacity(
                          opacity: (1 - _labelConceal.value) * (1 - growth),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: _trigger(colors, activate),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (card != null)
                IgnorePointer(
                  ignoring: !expanded,
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(radius),
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          width: math.max(window.width, extent.width),
                          height: math.max(window.height, extent.height),
                          child: Visibility(
                            visible: _cardReveal.value > 0,
                            maintainState: true,
                            child: Opacity(
                              opacity: _cardReveal.value,
                              child: FittedBox(
                                fit: BoxFit.fill,
                                child: SizedBox.fromSize(
                                  size: extent,
                                  child: card,
                                ),
                              ),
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
      ),
    );
  }

  Widget _trigger(ColorScheme colors, VoidCallback activate) => FilledButton(
    key: const ValueKey('overlay-trigger'),
    onPressed: activate,
    style: FilledButton.styleFrom(
      foregroundColor: colors.onSurface,
      backgroundColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      padding: EdgeInsets.zero,
      minimumSize: TranslationOverlay.triggerSize,
      fixedSize: TranslationOverlay.triggerSize,
      alignment: Alignment.center,
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
        fontSize: GlassMetrics.bodyFont,
        fontWeight: FontWeight.w500,
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LineIcon(
          LucideIcons.languages,
          size: GlassMetrics.iconButtonIcon,
          color: colors.primary,
        ),
        const SizedBox(width: GlassMetrics.iconGap),
        const Text('翻译'),
      ],
    ),
  );

  Widget _card(BuildContext context) {
    final session = widget.session;
    if (!session.pronunciation.enabled(
          SelectionSession.isDictionaryTerm(session.snapshot.sourceText),
        ) ||
        ![session.snapshot.detectedLanguage, session.outputLanguage].any(
          (language) => const {'en', 'zh'}.contains(language?.split('-').first),
        )) {
      return _cardBody(context, null);
    }
    return FutureBuilder(
      future: Readings.shared,
      builder: (context, snapshot) => _cardBody(context, snapshot.data),
    );
  }

  Widget _cardBody(BuildContext context, Readings? readings) {
    final snap = widget.session.snapshot;
    final definition = widget.session.definition;
    final pairs = snap.pairs.isEmpty
        ? [TranslationPair(snap.sourceText, snap.translatedText)]
        : snap.pairs;
    final appearance = GlassAppearance.current.value;
    final cardRadius = appearance.overlayRadius(GlassMetrics.panelRadius);
    final busy = snap.phase == TranslationPhase.translating;
    final failed =
        snap.phase == TranslationPhase.failed ||
        snap.phase == TranslationPhase.sizeLimited;
    final mode = widget.session.mode;
    final modeLabel = TranslationOverlay.modeLabels[mode]!;
    final status = switch (snap.phase) {
      TranslationPhase.translating => '$modeLabel中…',
      TranslationPhase.failed => '$modeLabel失败',
      TranslationPhase.sizeLimited => '选区过长',
      _ => null,
    };
    final resultLabel = mode == TextMode.translate ? '译文' : modeLabel;
    final skeleton = busy && snap.translatedText.isEmpty;
    final (String, VoidCallback?)? failureAction;
    if (widget.session.needsModelService) {
      final model = widget.session
          .serviceChoices()
          .where((choice) => choice.isModel)
          .firstOrNull;
      failureAction = model == null
          ? ('添加模型服务', widget.onAddModelService)
          : ('换用${model.name}', () => widget.onService(model.id));
    } else {
      failureAction = widget.session.canRetry
          ? ('重试', widget.onActivate)
          : null;
    }
    final recognized = widget.session.captureId != null;
    final codesOnly = widget.session.codesOnly;
    final sourceOnly = widget.session.sourceIsTarget || codesOnly;
    _alignPairs =
        !recognized &&
        pairs.length > 1 &&
        definition == null &&
        !sourceOnly &&
        snap.translatedText.isNotEmpty;
    final sourceStyle = _paragraphStyle(
      translated: false,
      style: sourceOnly
          ? TranslationOverlay.sentenceStyle
          : TranslationOverlay.sourceStyle,
      lead: sourceOnly,
    );
    final resultStyle = _paragraphStyle(
      translated: true,
      style: definition == null
          ? TranslationOverlay.sentenceStyle
          : TranslationOverlay.wordStyle,
    );
    ReadingText annotated(String text, TextStyle style, bool translated) =>
        ReadingText(
          context,
          text,
          style,
          readings,
          translated ? widget.session.outputLanguage : snap.detectedLanguage,
        );
    late final sources = [
      for (final pair in pairs) annotated(pair.source, sourceStyle, false),
    ];
    late final results = [
      for (final pair in pairs) annotated(pair.translation, resultStyle, true),
    ];
    Widget resultBody(List<double>? heights) => skeleton
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: GentleShimmerSkeleton(lines: definition == null ? 3 : 1),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: GlassMetrics.space8,
            children: [
              if (!failed || snap.translatedText.isNotEmpty)
                if (recognized)
                  SelectionArea(
                    child: MarkdownView(
                      source: snap.translatedText,
                      textBuilder: (text, style) =>
                          annotated(text, style, true).build(),
                    ),
                  )
                else
                  _paragraphs(
                    pairs,
                    translated: true,
                    paragraphs: results,
                    failed: failed,
                    heights: heights,
                  ),
              if (failed)
                NativeGlassBanner(
                  message: snap.message ?? status!,
                  tone: snap.phase == TranslationPhase.sizeLimited
                      ? NativeGlassBannerTone.warning
                      : NativeGlassBannerTone.error,
                  actionLabel: failureAction?.$1,
                  onAction: failureAction?.$2,
                ),
              if (widget.replaceFailure case final failure?)
                NativeGlassBanner(message: failure),
            ],
          );
    Widget revealedResult([List<double>? heights]) => AnimatedSwitcher(
      duration: AppMotion.reduced(context)
          ? Duration.zero
          : MotionMetrics.skeletonFadeDuration,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topLeft,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(skeleton), child: resultBody(heights)),
    );
    Widget sourceBody([List<double>? heights]) => recognized
        ? SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final code in widget.session.codes)
                  RecognizedCodeRow(
                    code: code,
                    copyTrigger: _copyTriggers['code-${code.payload}'] ?? 0,
                    onCopy: () => _copy(
                      'code-${code.payload}',
                      code.payload,
                      feedback: '已复制内容',
                    ),
                    onOpen:
                        isOpenableLink(code.payload) &&
                            widget.onOpenCodeLink != null
                        ? () => _openCode(code.payload)
                        : null,
                  ),
                if (_codeFeedback != null) Text(_codeFeedback!),
                if (!codesOnly)
                  MarkdownView(
                    source: snap.sourceText,
                    textBuilder: (text, style) =>
                        annotated(text, style, false).build(),
                  ),
              ],
            ),
          )
        : _paragraphs(
            pairs,
            translated: false,
            paragraphs: sources,
            failed: false,
            heights: heights,
          );
    final sourceActions = [
      GlassIconButton(
        key: sourceOnly
            ? const ValueKey('card-copy')
            : const ValueKey('card-copy-source'),
        tooltip: '复制原文',
        icon: CopyConfirmIcon(
          trigger: _copyTriggers[sourceOnly ? 'result' : 'source'] ?? 0,
          size: GlassMetrics.iconButtonIcon,
        ),
        onPressed: snap.sourceText.isEmpty
            ? null
            : () => _copy(sourceOnly ? 'result' : 'source', snap.sourceText),
      ),
      GlassIconButton(
        key: sourceOnly
            ? const ValueKey('card-speak')
            : const ValueKey('card-speak-source'),
        tooltip: widget.speakingSource == true ? '停止朗读' : '朗读原文',
        icon: SpeechWaveIcon(
          speaking: widget.speakingSource == true,
          size: GlassMetrics.iconButtonIcon,
        ),
        onPressed: snap.sourceText.isEmpty ? null : () => widget.onSpeak(true),
      ),
    ];
    final resultActions = [
      GlassIconButton(
        key: const ValueKey('card-copy'),
        tooltip: '复制$resultLabel',
        icon: CopyConfirmIcon(
          trigger: _copyTriggers['result'] ?? 0,
          size: GlassMetrics.iconButtonIcon,
        ),
        onPressed: snap.translatedText.isEmpty
            ? null
            : () => _copy('result', snap.translatedText),
      ),
      GlassIconButton(
        key: const ValueKey('card-speak'),
        tooltip: widget.speakingSource == false ? '停止朗读' : '朗读$resultLabel',
        icon: SpeechWaveIcon(
          speaking: widget.speakingSource == false,
          size: GlassMetrics.iconButtonIcon,
        ),
        onPressed: snap.translatedText.isEmpty
            ? null
            : () => widget.onSpeak(false),
      ),
      if (widget.onReplace != null &&
          snap.phase == TranslationPhase.completed &&
          (mode == TextMode.polish || mode == TextMode.correct))
        GlassIconButton(
          key: const ValueKey('card-replace'),
          tooltip: '替换原文',
          icon: const LineIcon(LucideIcons.replace),
          onPressed: snap.translatedText.isEmpty ? null : widget.onReplace,
        ),
    ];
    final faceRadius = appearance.overlayRadius(GlassMetrics.readingFaceRadius);
    final List<Widget> panes;
    if (definition != null) {
      panes = [
        SizedBox(
          width: GlassMetrics.cardWordPaneWidth,
          child: _pane(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4.5),
                        child: sourceBody(),
                      ),
                    ),
                    const SizedBox(width: GlassMetrics.space8),
                    ...sourceActions,
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(
                    top: GlassMetrics.space4 - _hitOutset,
                    right: _hitOutset,
                  ),
                  child: revealedResult(),
                ),
              ],
            ),
            footerActions: resultActions,
            scrollController: _resultScroll,
          ),
        ),
        Expanded(
          child: _pane(
            title: '词典',
            faceRadius: faceRadius,
            body: DictionaryDefinitionView(definition: definition),
            headerActions: [
              if (snap.phase == TranslationPhase.completed)
                GlassIconButton(
                  key: const ValueKey('card-vocabulary'),
                  tooltip: widget.session.savedToVocabulary
                      ? '已加入生词本'
                      : '加入生词本',
                  icon: VocabularyBookmarkIcon(
                    saved: widget.session.savedToVocabulary,
                    size: GlassMetrics.iconButtonIcon,
                  ),
                  onPressed: widget.session.savedToVocabulary
                      ? null
                      : widget.onAddVocabulary,
                ),
              GlassIconButton(
                tooltip: '复制词典',
                icon: CopyConfirmIcon(
                  trigger: _copyTriggers['dictionary'] ?? 0,
                  size: GlassMetrics.iconButtonIcon,
                ),
                onPressed: () => _copy('dictionary', definition),
              ),
            ],
          ),
        ),
      ];
    } else {
      panes = [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final paneWidth = sourceOnly
                  ? constraints.maxWidth
                  : (constraints.maxWidth - GlassMetrics.cardInset) / 2;
              final heights = _alignPairs
                  ? _pairHeights(
                      context,
                      pairs,
                      width: paneWidth - GlassMetrics.cardPanePaddingX * 2,
                      source: sources,
                      translated: results,
                    )
                  : null;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: GlassMetrics.cardInset,
                children: [
                  Expanded(
                    child: _pane(
                      title: '原文',
                      faceRadius: sourceOnly ? faceRadius : null,
                      body: sourceBody(heights),
                      footerActions: codesOnly ? [] : sourceActions,
                      scrollController: _sourceScroll,
                    ),
                  ),
                  if (!sourceOnly)
                    Expanded(
                      child: _pane(
                        title: resultLabel,
                        faceRadius: faceRadius,
                        body: revealedResult(heights),
                        footerActions: resultActions,
                        scrollController: _resultScroll,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ];
    }
    return OpticalPrismOverlay(
      radius: cardRadius,
      sweepTrigger: _sweepCount,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (codesOnly)
              Align(
                alignment: Alignment.centerRight,
                child: GlassIconButton(
                  tooltip: '关闭',
                  onPressed: widget.onDismiss,
                  icon: const LineIcon(LucideIcons.x),
                ),
              )
            else
              _titleBar(context, busy: busy, status: status),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  GlassMetrics.cardInset,
                  0,
                  GlassMetrics.cardInset,
                  GlassMetrics.cardInset,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: GlassMetrics.cardInset,
                  children: panes,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCode(String url) async {
    final id = widget.session.sessionId;
    bool opened;
    try {
      opened = await widget.onOpenCodeLink!(url);
    } on PlatformException {
      opened = false;
    }
    if (!mounted || widget.session.sessionId != id) return;
    if (opened) {
      widget.onDismiss();
    } else {
      setState(() => _codeFeedback = '无法打开链接');
    }
  }

  Future<void> _copy(String paneKey, String text, {String? feedback}) async {
    final id = widget.session.sessionId;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted || widget.session.sessionId != id) return;
    setState(() {
      _copyTriggers[paneKey] = (_copyTriggers[paneKey] ?? 0) + 1;
      if (feedback != null) _codeFeedback = feedback;
    });
  }

  void _linkScroll(ScrollController from, ScrollController to) {
    if (!_alignPairs || _linkingScroll) return;
    if (!from.hasClients || !to.hasClients) return;
    final target = from.offset.clamp(
      to.position.minScrollExtent,
      to.position.maxScrollExtent,
    );
    if (target == to.offset) return;
    _linkingScroll = true;
    to.jumpTo(target);
    _linkingScroll = false;
  }

  List<double> _pairHeights(
    BuildContext context,
    List<TranslationPair> pairs, {
    required double width,
    required List<ReadingText> source,
    required List<ReadingText> translated,
  }) {
    final defaults = DefaultTextStyle.of(context);
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      textHeightBehavior:
          defaults.textHeightBehavior ??
          DefaultTextHeightBehavior.maybeOf(context),
    );
    double measure(ReadingText paragraph) {
      painter
        ..text = TextSpan(style: defaults.style, children: [paragraph.span])
        ..layout(maxWidth: width);
      return painter.height;
    }

    final heights = [
      for (var index = 0; index < pairs.length; index++)
        math.max(measure(source[index]), measure(translated[index])),
    ];
    painter.dispose();
    return heights;
  }

  static const _hitOutset =
      (GlassMetrics.hitSize - GlassMetrics.iconButton) / 2;

  Color? _statusColor(TranslationPhase phase) => switch (phase) {
    TranslationPhase.failed => Theme.of(context).colorScheme.error,
    TranslationPhase.sizeLimited => AppColors.warning(
      Theme.of(context).brightness == Brightness.dark,
    ),
    _ => null,
  };

  Widget _pane({
    required Widget body,
    String? title,
    double? faceRadius,
    List<Widget> headerActions = const [],
    List<Widget> footerActions = const [],
    ScrollController? scrollController,
  }) {
    const paddingX = GlassMetrics.cardPanePaddingX;
    final titleOnly = headerActions.isEmpty;
    final scrollView = SingleChildScrollView(
      controller: scrollController,
      primary: false,
      padding: EdgeInsets.only(
        left: paddingX,
        top: title == null ? GlassMetrics.cardPaneTop - _hitOutset : 0,
        right: title == null ? paddingX - _hitOutset : paddingX,
        bottom: footerActions.isEmpty ? GlassMetrics.cardPaneBottom : 0,
      ),
      child: body,
    );
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: EdgeInsets.only(
              left: paddingX,
              top: GlassMetrics.cardPaneTop - (titleOnly ? 0 : _hitOutset),
              right: paddingX - (titleOnly ? 0 : _hitOutset),
            ),
            child: SizedBox(
              height: titleOnly
                  ? GlassMetrics.cardPaneTitle
                  : GlassMetrics.hitSize,
              child: Row(
                children: [
                  Expanded(child: GlassText.caption(title)),
                  ...headerActions,
                ],
              ),
            ),
          ),
        Expanded(child: scrollView),
        if (footerActions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(
              left:
                  paddingX -
                  (GlassMetrics.hitSize - GlassMetrics.iconButtonIcon) / 2,
              top: GlassMetrics.space8 - _hitOutset,
              bottom: GlassMetrics.cardPaneBottom - _hitOutset,
            ),
            child: Row(children: footerActions),
          ),
      ],
    );
    if (faceRadius == null) return column;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: AppColors.face(dark),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(faceRadius),
          side: BorderSide(
            color: AppColors.hairline(dark),
            width: GlassMetrics.groupBorderWidth,
          ),
        ),
      ),
      child: column,
    );
  }

  Widget _titleBar(
    BuildContext context, {
    required bool busy,
    required String? status,
  }) {
    final mode = widget.session.mode;
    final phase = widget.session.snapshot.phase;
    final choices = widget.session.serviceChoices();
    final currentService =
        widget.session.serviceOverride ??
        choices.firstWhere((choice) => choice.isDefault).id;
    final (source, swap, target) = _languageMenus(busy);
    final modeMenu = NativeGlassMenuButton<TextMode>(
      key: const ValueKey('card-mode-menu'),
      quiet: true,
      quietTextStyle: TextStyle(
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurface,
      ),
      value: mode,
      items: TranslationOverlay.modeLabels,
      onChanged: busy ? null : widget.onMode,
    );
    final serviceMenu = NativeGlassMenuButton<String>(
      quiet: true,
      value: currentService,
      items: {
        for (final choice in choices)
          if (mode == TextMode.translate ||
              choice.isModel ||
              choice.id == currentService)
            choice.id: choice.name,
      },
      onChanged: busy ? null : widget.onService,
    );
    final statusLabel = status == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: GlassMetrics.space4,
            children: [
              TranslationStatusIcon(
                phase: phase,
                size: GlassMetrics.statusIcon,
              ),
              Flexible(
                child: AppTooltip(
                  message: status,
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall!
                        .copyWith(color: _statusColor(phase)),
                  ),
                ),
              ),
            ],
          );

    Widget menuSpace(Widget? left, Widget right) => Expanded(
      child: Row(
        mainAxisAlignment: left == null
            ? MainAxisAlignment.end
            : MainAxisAlignment.spaceBetween,
        spacing: GlassMetrics.space8,
        children: [
          if (left != null) Flexible(child: left),
          Flexible(child: right),
        ],
      ),
    );

    return SizedBox(
      key: const ValueKey('card-title-bar'),
      height: GlassMetrics.rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: GlassMetrics.space8),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: GestureDetector(
                  key: const ValueKey('result-drag-area'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => widget.onDrag(),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      _CardDragHandle(
                        onDrag: widget.onDrag,
                        onCollapse:
                            widget.onCollapse ?? widget.session.collapse,
                      ),
                      const SizedBox(width: GlassMetrics.space4),
                      modeMenu,
                      const SizedBox(width: GlassMetrics.space8),
                      menuSpace(statusLabel, source),
                    ],
                  ),
                ),
                swap,
                Expanded(
                  child: Row(
                    children: [
                      menuSpace(target, serviceMenu),
                      const SizedBox(width: GlassMetrics.space4),
                      if (widget.session.captureId == null)
                        Semantics(
                          selected: widget.session.isPinned,
                          child: GlassIconButton(
                            key: const ValueKey('card-pin'),
                            tooltip: widget.session.isPinned ? '取消固定' : '固定卡片',
                            icon: LineIcon(
                              LucideIcons.pin,
                              color: widget.session.isPinned
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                            ),
                            onPressed: widget.onTogglePinned,
                            iconSize: GlassMetrics.icon,
                          ),
                        ),
                      GlassIconButton(
                        key: const ValueKey('overlay-close-button'),
                        tooltip: '关闭',
                        icon: const LineIcon(LucideIcons.x),
                        onPressed: widget.onDismiss,
                        iconSize: GlassMetrics.icon,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  (Widget, Widget, Widget) _languageMenus(bool busy) {
    final session = widget.session;
    final detected = session.snapshot.detectedLanguage;
    final detectedName = detected == null
        ? null
        : AppSettings.languages[detected] ?? detected;
    final target =
        session.outputLanguage ??
        session.targetOverride ??
        session.activeLanguage.resolve(detected).targetLanguage;
    final source = session.sourceOverride;
    final onChanged = busy || !session.isExpanded
        ? null
        : (String? source, String target) => widget.onLanguages(source, target);
    return (
      NativeGlassMenuButton<String>(
        key: const ValueKey('card-source-language'),
        quiet: true,
        value: source ?? TranslationOverlay.autoLanguage,
        items: {
          TranslationOverlay.autoLanguage:
              detectedName == null || source != null
              ? '自动检测'
              : '自动检测（$detectedName）',
          if (source != null && !AppSettings.languages.containsKey(source))
            source: source,
          ...AppSettings.languages,
        },
        onChanged: onChanged == null
            ? null
            : (value) => onChanged(
                value == TranslationOverlay.autoLanguage ? null : value,
                target,
              ),
      ),
      _LanguageSwapButton(
        swapped: session.areLanguagesSwapped,
        onPressed: session.canSwapLanguages ? widget.onSwapLanguages : null,
      ),
      NativeGlassMenuButton<String>(
        key: const ValueKey('card-target-language'),
        quiet: true,
        value: target,
        items: {
          if (!AppSettings.languages.containsKey(target)) target: target,
          ...AppSettings.languages,
        },
        onChanged: onChanged == null
            ? null
            : (value) => onChanged(session.sourceOverride, value),
      ),
    );
  }

  TextStyle _paragraphStyle({
    required bool translated,
    required TextStyle style,
    bool lead = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final session = widget.session;
    final detected = session.snapshot.detectedLanguage;
    final language = translated
        ? session.outputLanguage ??
              session.activeLanguage.resolve(detected).targetLanguage
        : detected;
    return GlassFonts.resolve(context)
        .bodyFor(language)
        .merge(
          style.copyWith(
            color: translated || lead
                ? colors.onSurface
                : colors.onSurfaceVariant,
          ),
        );
  }

  Widget _paragraphs(
    List<TranslationPair> pairs, {
    required bool translated,
    required List<ReadingText> paragraphs,
    required bool failed,
    List<double>? heights,
  }) => SelectionArea(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final (index, pair) in pairs.indexed)
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: heights?[index] ?? 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                translated
                    ? _translatedParagraph(
                        pair,
                        index,
                        paragraphs[index],
                        failed,
                      )
                    : _sourceParagraph(pairs, index, paragraphs[index]),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _translatedParagraph(
    TranslationPair pair,
    int index,
    ReadingText text,
    bool failed,
  ) {
    final sessionId = widget.session.sessionId;
    final paragraph = MouseRegion(
      key: ValueKey('$sessionId-reveal-$index'),
      onEnter: (_) => setState(() => _hoveredParagraph = (sessionId, index)),
      onExit: (_) => setState(() => _hoveredParagraph = null),
      child: failed
          ? text.build(key: ValueKey('translated-paragraph-$index'))
          : CharReveal(
              key: ValueKey('translated-paragraph-$index'),
              text: pair.translation,
              style: text.span.style!,
              builder: (context, span) => text.build(reveal: span),
            ),
    );
    if (!failed) return paragraph;
    return GentleReveal(
      key: ValueKey('$sessionId-t-$index-err'),
      staggerIndex: index.clamp(0, 6),
      shakeOnError: true,
      child: paragraph,
    );
  }

  Widget _sourceParagraph(
    List<TranslationPair> pairs,
    int index,
    ReadingText text,
  ) {
    final sessionId = widget.session.sessionId;
    final highlighted =
        pairs.length > 1 && _hoveredParagraph == (sessionId, index);
    return GentleReveal(
      key: ValueKey('$sessionId-s-$index-ok'),
      staggerIndex: index.clamp(0, 6),
      child: Container(
        key: ValueKey('source-paragraph-$index'),
        decoration: BoxDecoration(
          color: highlighted
              ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(GlassMetrics.smallRadius),
        ),
        child: text.build(),
      ),
    );
  }
}

class _LanguageSwapButton extends StatefulWidget {
  const _LanguageSwapButton({required this.swapped, required this.onPressed});

  final bool swapped;
  final VoidCallback? onPressed;

  @override
  State<_LanguageSwapButton> createState() => _LanguageSwapButtonState();
}

class _LanguageSwapButtonState extends State<_LanguageSwapButton>
    with SingleTickerProviderStateMixin {
  double get _target => widget.swapped ? 0.5 : 0;

  late final _rotation = AnimationController.unbounded(
    vsync: this,
    value: _target,
  );

  @override
  void didUpdateWidget(_LanguageSwapButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.swapped == widget.swapped) return;
    if (AppMotion.reduced(context)) {
      _rotation.value = _target;
      return;
    }
    _rotation.animateWith(
      SpringSimulation(
        AppMotion.bouncySpring,
        _rotation.value,
        _target,
        _rotation.velocity,
        snapToEnd: true,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) _rotation.value = _target;
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: GlassMetrics.space8),
      child: Opacity(
        opacity: enabled ? 1 : GlassMetrics.languageSwapDisabledOpacity,
        child: AppTooltip(
          message: enabled ? '交换语言' : '检测出语言后可交换',
          child: NativeGlassButtonFeedback(
            radius: GlassMetrics.iconButtonRadius,
            enabled: enabled,
            hoverFeedback: false,
            pressScale: 1,
            child: SizedBox.square(
              dimension: GlassMetrics.languageSwapSize,
              child: Semantics(
                label: '交换语言',
                child: TextButton(
                  key: const ValueKey('card-swap-languages'),
                  onPressed: widget.onPressed,
                  style:
                      TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: const RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.all(
                            Radius.circular(GlassMetrics.iconButtonRadius),
                          ),
                        ),
                      ).copyWith(
                        overlayColor: InteractionMetrics.languageSwapOverlay(
                          colors,
                        ),
                      ),
                  child: RotationTransition(
                    turns: _rotation,
                    child: LineIcon(
                      LucideIcons.arrowLeftRight,
                      color: colors.onSurfaceVariant,
                      size: GlassMetrics.iconButtonIcon,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CardDragHandle extends StatefulWidget {
  const _CardDragHandle({required this.onDrag, required this.onCollapse});

  final VoidCallback onDrag;
  final VoidCallback onCollapse;

  @override
  State<_CardDragHandle> createState() => _CardDragHandleState();
}

class _CardDragHandleState extends State<_CardDragHandle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AppTooltip(
      message: '拖动移动卡片，双击收起',
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          key: const ValueKey('card-drag-handle'),
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => widget.onDrag(),
          onDoubleTap: widget.onCollapse,
          child: SizedBox.square(
            dimension: GlassMetrics.hitSize,
            child: Center(
              child: AnimatedContainer(
                duration: AppMotion.reduced(context)
                    ? Duration.zero
                    : GlassMetrics.transition,
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: InteractionMetrics.layer(colors, hovered: _hovered),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(
                      GlassMetrics.controlRadius,
                    ),
                  ),
                ),
                child: LineIcon(
                  LucideIcons.gripVertical,
                  size: 14,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
