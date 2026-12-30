import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/constants/protocol/selection_gesture_types.dart';
import '../../common/constants/settings_page.dart';
import '../../common/constants/translation/text_mode.dart';
import '../../common/ports/history_sinks.dart';
import '../../common/widgets/feedback/app_tooltip.dart';
import '../../common/widgets/glass/native_glass.dart';
import '../overlay/translation_overlay.dart';
import '../../platform/platform_event.dart';
import '../../platform/channel_platform_bridge.dart';
import '../../common/preferences/language_direction.dart';
import '../providers/provider_selection.dart';
import '../engine/translation_types.dart';
import 'selection_session.dart';

class TranSnapApp extends StatefulWidget {
  const TranSnapApp({
    super.key,
    required this.bridge,
    required this.session,
    required this.history,
    required this.vocabulary,
  });

  final ChannelPlatformBridge bridge;
  final SelectionSession session;
  final TranslationHistorySink history;
  final VocabularySink vocabulary;

  @override
  State<TranSnapApp> createState() => _TranSnapAppState();
}

class _TranSnapAppState extends State<TranSnapApp> {
  Size get _triggerSize => TranslationOverlay.triggerWindowSize;
  late final StreamSubscription<PlatformEvent> _bridgeSubscription;

  (String, Size)? _sizedOverlay;

  String? _sourceAppName;

  String? _replaceSessionId;

  bool _fromSelection = false;
  bool _replacing = false;
  String? _replaceFailure;

  bool? _speakingSource;
  int _speechRequest = 0;

  @override
  void initState() {
    super.initState();
    _bridgeSubscription = widget.bridge.events.listen(_onBridgeEvent);
    widget.session.addListener(_syncOverlaySize);
  }

  @override
  void dispose() {
    _bridgeSubscription.cancel();
    widget.session.removeListener(_syncOverlaySize);
    super.dispose();
  }

  void _onBridgeEvent(PlatformEvent event) {
    switch (event) {
      case SelectionCaptured(
        :final sessionId,
        :final text,
        :final gesture,
        :final captureId,
        :final codes,
        :final readFailure,
        :final sourceAppName,
        :final x,
        :final y,
      ):
        final explicit =
            captureId != null ||
            gesture == SelectionGestureTypes.hotkey ||
            gesture == SelectionGestureTypes.inputHotkey ||
            gesture == SelectionGestureTypes.providedText;
        if (widget.session.isExpanded && !explicit) {
          return;
        }
        Tooltip.dismissAllToolTips();
        _sourceAppName = sourceAppName;
        _resetSpeech();
        _replaceSessionId = gesture == SelectionGestureTypes.inputHotkey
            ? sessionId
            : null;
        setState(() {
          _fromSelection =
              captureId == null &&
              gesture != SelectionGestureTypes.providedText;
          _replaceFailure = null;
        });
        widget.session.begin(
          sessionId: sessionId,
          text: text,
          captureId: captureId,
          codes: codes,
          input: gesture == SelectionGestureTypes.inputHotkey,
          readFailure: readFailure,
          awaitSelection:
              gesture == SelectionGestureTypes.selectAll ||
              gesture == SelectionGestureTypes.keyboard ||
              explicit,
        );
        if (widget.session.snapshot.phase == TranslationPhase.idle) {
          widget.bridge.hideOverlay(sessionId: sessionId);
          return;
        }
        final size = explicit ? _resultSize() : _triggerSize;
        if (widget.session.codesOnly) {
          unawaited(widget.bridge.retainOverlay(sessionId: sessionId));
        } else if (explicit) {
          final needsRead =
              gesture == SelectionGestureTypes.hotkey && text.trim().isEmpty;
          unawaited(_activate(readSelection: needsRead));
        }
        if (_replaceSessionId == sessionId) return;
        widget.bridge.showOverlay(
          sessionId: sessionId,
          x: x,
          y: y,
          width: size.width,
          height: size.height,
        );
      case SelectionInvalidated(:final sessionId):
        if (widget.session.isExpanded ||
            widget.session.sessionId != sessionId) {
          return;
        }
        _dismiss();
      case OutsidePressed(:final sessionId):
        final session = widget.session;
        if (session.sessionId != sessionId ||
            sessionId == _replaceSessionId ||
            session.captureId != null ||
            !session.isExpanded ||
            session.isCollapsed ||
            session.isPinned) {
          return;
        }
        _dismiss();
      case EscapePressed(:final sessionId):
        if (widget.session.sessionId != sessionId) return;
        _dismiss();
      case UnknownBridgeEvent():
        break;
    }
  }

  Size _resultSize() => TranslationOverlay.cardSize;

  void _syncOverlaySize() {
    final id = widget.session.sessionId;
    if (id == null || id == _replaceSessionId) return;
    final phase = widget.session.snapshot.phase;
    if (phase == TranslationPhase.idle) {
      widget.bridge.hideOverlay(sessionId: id);
      return;
    }
    final size = phase == TranslationPhase.trigger || widget.session.isCollapsed
        ? _triggerSize
        : _resultSize();
    if (_sizedOverlay == (id, size)) return;
    _sizedOverlay = (id, size);
    widget.bridge.setOverlaySize(
      sessionId: id,
      width: size.width,
      height: size.height,
    );
  }

  Future<void> _activate({bool readSelection = true}) async {
    final id = widget.session.sessionId;
    final retry = widget.session.canRetry;
    if (id == null ||
        (!retry && widget.session.snapshot.phase != TranslationPhase.trigger)) {
      return;
    }
    await widget.bridge.retainOverlay(sessionId: id);
    if (widget.session.sessionId != id ||
        (retry
            ? !widget.session.canRetry
            : widget.session.snapshot.phase != TranslationPhase.trigger)) {
      return;
    }
    final activeProvider = retry
        ? widget.session.activeProvider
        : _replaceSessionId == id
        ? widget.session.inputProvider
        : widget.session.provider;
    final activeLanguage = retry
        ? widget.session.activeLanguage
        : _replaceSessionId == id
        ? widget.session.inputLanguage
        : widget.session.language;
    final sourceLabel = _sourceAppName;
    final watch = _replaceSessionId == id ? (Stopwatch()..start()) : null;
    void markFirstToken() {
      if (widget.session.snapshot.translatedText.isEmpty) return;
      widget.session.removeListener(markFirstToken);
      unawaited(widget.bridge.perfMark('input-first-token', watch!));
    }

    if (watch != null) widget.session.addListener(markFirstToken);
    if (retry) {
      await widget.session.retry();
    } else {
      await widget.session.activate(
        readSelection: readSelection
            ? () => widget.bridge.readSelectionForTranslation(sessionId: id)
            : null,
      );
    }
    if (watch != null) {
      widget.session.removeListener(markFirstToken);
      if (widget.session.sessionId == id &&
          widget.session.snapshot.phase == TranslationPhase.completed) {
        unawaited(widget.bridge.perfMark('input-complete', watch));
      }
    }
    _record(id, activeProvider, activeLanguage, sourceLabel);
    if (_replaceSessionId == id) await _finishInput(id);
  }

  Future<void> _finishInput(String id) async {
    if (widget.session.sessionId != id) return;
    final snapshot = widget.session.snapshot;
    final String? failure;
    if (snapshot.phase == TranslationPhase.completed) {
      final replace = Stopwatch()..start();
      failure = await widget.bridge.replaceSelection(
        sessionId: id,
        text: snapshot.translatedText,
      );
      unawaited(widget.bridge.perfMark('input-replace', replace));
    } else {
      failure = snapshot.message ?? '翻译失败';
    }
    if (widget.session.sessionId != id) return;
    if (failure != null) {
      await widget.bridge.showInputFailure(sessionId: id, message: failure);
    }
    _dismiss();
  }

  Future<void> _replaceSource() async {
    final session = widget.session;
    final id = session.sessionId;
    if (id == null || _replacing) return;
    setState(() {
      _replacing = true;
      _replaceFailure = null;
    });
    final text = session.snapshot.translatedText;
    final source = session.snapshot.sourceText.trim();
    String? failure;
    try {
      final selected = await widget.bridge.readSelectionForTranslation(
        sessionId: id,
      );
      if (session.sessionId == id) {
        failure = selected?.trim() == source
            ? await widget.bridge.replaceSelection(
                sessionId: id,
                text: text,
                focusedOnly: true,
              )
            : '选区已变化，未替换原文。';
      }
    } on PlatformException catch (error) {
      failure = error.message ?? error.code;
    }
    _replacing = false;
    if (!mounted || session.sessionId != id) return;
    if (failure == null) {
      _dismiss();
    } else {
      setState(() => _replaceFailure = failure);
    }
  }

  void _addVocabulary() {
    final session = widget.session;
    final definition = session.definition;
    if (definition == null) return;
    try {
      widget.vocabulary.addWord(
        word: session.snapshot.sourceText.trim(),
        translation: session.snapshot.translatedText,
        definition: definition,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );
      session.markSavedToVocabulary();
    } catch (error) {
      debugPrint('保存生词失败: $error');
    }
  }

  void _resetSpeech({bool rebuild = true}) {
    _speechRequest++;
    unawaited(widget.bridge.stopSpeech());
    if (_speakingSource == null) return;
    if (rebuild && mounted) {
      setState(() => _speakingSource = null);
    } else {
      _speakingSource = null;
    }
  }

  Future<void> _speak(bool source) async {
    if (_speakingSource == source) {
      _resetSpeech();
      return;
    }
    final snapshot = widget.session.snapshot;
    final primary = widget.session.activeLanguage.primaryCode;
    final language = source
        ? snapshot.detectedLanguage ?? primary
        : widget.session.outputLanguage ?? primary;
    final request = ++_speechRequest;
    setState(() => _speakingSource = source);
    try {
      await widget.bridge.speak(
        text: source ? snapshot.sourceText : snapshot.translatedText,
        language: language,
      );
    } on PlatformException catch (error) {
      debugPrint('朗读失败: ${error.code}');
    } finally {
      if (mounted && _speechRequest == request) {
        setState(() => _speakingSource = null);
      }
    }
  }

  Future<void> _switchAndRecord(Future<void> Function() action) async {
    final id = widget.session.sessionId;
    if (id == null) return;
    _resetSpeech();
    setState(() => _replaceFailure = null);
    final sourceLabel = _sourceAppName;
    await action();
    _record(
      id,
      widget.session.activeProvider,
      widget.session.activeLanguage,
      sourceLabel,
    );
  }

  Future<void> _switchMode(TextMode mode) =>
      _switchAndRecord(() => widget.session.switchMode(mode));

  Future<void> _switchService(String serviceId) =>
      _switchAndRecord(() => widget.session.switchService(serviceId));

  Future<void> _switchLanguages(String? source, String target) =>
      _switchAndRecord(
        () => widget.session.switchLanguages(source: source, target: target),
      );

  Future<void> _swapLanguages() =>
      _switchAndRecord(widget.session.swapLanguages);

  void _record(
    String id,
    TranslationProvider provider,
    LanguageDirection language,
    String? sourceLabel,
  ) {
    if (widget.session.sessionId != id ||
        widget.session.captureId != null ||
        widget.session.mode != TextMode.translate ||
        widget.session.snapshot.phase != TranslationPhase.completed) {
      return;
    }
    widget.history.insert(
      sourceText: widget.session.snapshot.sourceText,
      translatedText: widget.session.snapshot.translatedText,
      detectedLanguage: widget.session.snapshot.detectedLanguage ?? '',
      targetLanguage:
          widget.session.outputLanguage ??
          language
              .resolve(widget.session.snapshot.detectedLanguage)
              .targetLanguage,
      providerId: provider.id,
      model: translationHistoryModel(provider),
      sourceLabel: sourceLabel,
      completedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _dismiss() {
    Tooltip.dismissAllToolTips();
    unawaited(widget.bridge.hideOverlayTooltip());
    final id = widget.session.sessionId;
    _resetSpeech(rebuild: false);
    widget.session.dismiss();
    if (id != null) {
      widget.bridge.hideOverlay(sessionId: id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return NativeGlassApp(
      title: 'TranSnap',
      home: AppTooltipScope(
        onShow: (message, anchor) {
          final id = widget.session.sessionId;
          if (id == null) return;
          unawaited(
            widget.bridge.showOverlayTooltip(
              sessionId: id,
              message: message,
              x: anchor.left,
              y: anchor.top,
              width: anchor.width,
              height: anchor.height,
            ),
          );
        },
        onHide: () => unawaited(widget.bridge.hideOverlayTooltip()),
        child: TranslationOverlay(
          session: widget.session,
          speakingSource: _speakingSource,
          onActivate: _activate,
          onDismiss: _dismiss,
          onCollapse: widget.session.collapse,
          onExpand: widget.session.expand,
          onMode: (mode) => unawaited(_switchMode(mode)),
          onService: (serviceId) => unawaited(_switchService(serviceId)),
          onLanguages: (source, target) =>
              unawaited(_switchLanguages(source, target)),
          onSwapLanguages: () => unawaited(_swapLanguages()),
          onSpeak: (source) => unawaited(_speak(source)),
          onAddVocabulary: _addVocabulary,
          onTogglePinned: widget.session.togglePinned,
          onReplace: _fromSelection ? () => unawaited(_replaceSource()) : null,
          replaceFailure: _replaceFailure,
          onAddModelService: () =>
              unawaited(widget.bridge.openSettings(SettingsPage.services)),
          onOpenCodeLink: (url) =>
              widget.bridge.openRecognizedLink(widget.session.captureId!, url),
          onDrag: () {
            final id = widget.session.sessionId;
            if (id != null) widget.bridge.dragOverlay(sessionId: id);
          },
        ),
      ),
    );
  }
}
