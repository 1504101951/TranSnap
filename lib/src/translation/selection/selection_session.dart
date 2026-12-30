import 'dart:async';

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../common/constants/protocol/selection_gesture_types.dart';
import '../../common/constants/translation/text_limits.dart';
import '../../common/constants/translation/pronunciation.dart';
import '../../common/utils/han.dart';
import '../../common/constants/translation/text_mode.dart';
import '../../common/preferences/service_config.dart';
import '../../common/preferences/language_direction.dart';
import '../../common/constants/screenshot/screenshot_enums.dart';
import '../engine/segmented_translation.dart';
import '../engine/translation_types.dart';

class SelectionSession extends ChangeNotifier {
  SelectionSession({
    required this.provider,
    this.pronunciation = Pronunciation.words,
    required this.detectLanguage,
    LanguageDirection? language,
    LanguageDirection? inputLanguage,
    TranslationProvider? inputProvider,
    Future<String?> Function(String text)? lookupDefinition,
  }) : inputProvider = inputProvider ?? provider,
       language = language ?? LanguageDirection.systemDefault(),
       inputLanguage =
           inputLanguage ?? language ?? LanguageDirection.systemDefault(),
       lookupDefinition = lookupDefinition ?? _noDefinition;

  static Future<String?> _noDefinition(String text) async => null;

  static final _numericSelection = RegExp(
    r'^[+-]?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?%?$',
  );

  static final _latinTerm = RegExp(
    r"^\p{Script=Latin}+(?:['’-]\p{Script=Latin}+)*(?:[ \t]+\p{Script=Latin}+(?:['’-]\p{Script=Latin}+)*){0,2}$",
    unicode: true,
  );

  Pronunciation pronunciation;

  static bool isDictionaryTerm(String text) {
    final term = text.trim();
    return Han.term.hasMatch(term) ||
        (term.length <= 40 || term.runes.skip(40).isEmpty) &&
            _latinTerm.hasMatch(term);
  }

  static const selectionLimit = TextLimits.translationInput;

  TranslationProvider provider;
  LanguageDirection language;

  LanguageDirection inputLanguage;

  TranslationProvider inputProvider;

  bool _input = false;

  String? _readFailure;
  final Future<String?> Function(String text) detectLanguage;

  final Future<String?> Function(String text) lookupDefinition;

  String? definition;

  bool savedToVocabulary = false;

  TranslationSnapshot snapshot = TranslationSnapshot.idle;
  String? sessionId;
  String? captureId;
  List<RecognizedCode> codes = const [];
  bool get codesOnly =>
      captureId != null &&
      snapshot.sourceText.trim().isEmpty &&
      codes.isNotEmpty;

  TextMode mode = TextMode.translate;

  TranslationProvider? Function(TextMode mode) assistProviderFor = (_) => null;

  TranslationProvider? Function(String serviceId, TextMode mode)
  serviceProviderFor = (_, _) => null;

  List<ServiceChoice> Function() get serviceChoices => _serviceChoices;

  set serviceChoices(List<ServiceChoice> Function() value) {
    _serviceChoices = value;
    notifyListeners();
  }

  List<ServiceChoice> Function() _serviceChoices = () => const [
    (
      id: ServiceConfig.systemId,
      name: ServiceConfig.systemName,
      isModel: false,
      isDefault: true,
    ),
  ];

  String? serviceOverride;
  String? sourceOverride;
  String? targetOverride;
  ({String? source, String target})? _directionBeforeSwap;

  bool get areLanguagesSwapped => _directionBeforeSwap != null;

  bool get canSwapLanguages =>
      mode == TextMode.translate &&
      snapshot.phase == TranslationPhase.completed &&
      _progress?.request.detectedLanguage?.isNotEmpty == true;

  static const assistUnavailable =
      '润色、纠错与解释需要模型服务（OpenAI、DeepSeek 或 Anthropic）。';

  bool get needsModelService =>
      mode != TextMode.translate &&
      snapshot.phase == TranslationPhase.failed &&
      _activeProvider == null;

  bool _pinned = false;

  bool get isPinned => _pinned;

  void togglePinned() {
    _pinned = !_pinned;
    notifyListeners();
  }

  bool _collapsed = false;

  bool get isExpanded =>
      snapshot.phase != TranslationPhase.idle &&
      snapshot.phase != TranslationPhase.trigger;

  bool get isCollapsed => _collapsed && isExpanded;

  void collapse() {
    if (!isExpanded || _collapsed) return;
    _collapsed = true;
    notifyListeners();
  }

  void expand() {
    if (!_collapsed) return;
    _collapsed = false;
    notifyListeners();
  }

  TranslationProgress? _progress;
  TranslationProvider? _activeProvider;
  LanguageDirection? _activeLanguage;

  bool get canRetry =>
      snapshot.phase == TranslationPhase.failed && _progress != null;

  TranslationProvider get activeProvider => _activeProvider ?? provider;

  String? dismissIfServiceRemoved(Set<String> serviceIds) {
    if (!isExpanded) return null;
    final selected = serviceOverride ?? activeProvider.id;
    if (selected == ServiceConfig.builtinId ||
        selected == ServiceConfig.systemId ||
        serviceIds.contains(selected)) {
      return null;
    }
    final closedId = sessionId;
    dismiss();
    return closedId;
  }

  LanguageDirection get activeLanguage => _activeLanguage ?? language;

  String? get outputLanguage => _progress?.request.targetLanguage;

  bool get sourceIsTarget {
    final target = outputLanguage;
    return mode == TextMode.translate &&
        target != null &&
        LanguageDirection.isTarget(snapshot.detectedLanguage, target);
  }

  int _generation = 0;
  StreamSubscription<TranslationEvent>? _translation;
  Completer<void>? _completion;

  void begin({
    required String sessionId,
    required String? text,
    String? captureId,
    List<RecognizedCode> codes = const [],
    bool awaitSelection = false,
    bool input = false,
    String? readFailure,
  }) {
    this.sessionId = sessionId;
    this.captureId = captureId;
    this.codes = codes;
    _collapsed = false;
    _pinned = false;
    _input = input;
    _readFailure = readFailure;
    _cancelTranslation();
    mode = TextMode.translate;
    serviceOverride = null;
    sourceOverride = null;
    targetOverride = null;
    _directionBeforeSwap = null;
    final empty = text == null || text.trim().isEmpty;
    final onlyCodes = captureId != null && codes.isNotEmpty && empty;
    if (!awaitSelection && empty && !onlyCodes) {
      snapshot = TranslationSnapshot.idle;
      notifyListeners();
      return;
    }
    snapshot = TranslationSnapshot(
      phase: onlyCodes ? TranslationPhase.completed : TranslationPhase.trigger,
      sourceText: text ?? '',
      translatedText: '',
    );
    notifyListeners();
  }

  Future<void> activate({Future<String?> Function()? readSelection}) async {
    if (snapshot.phase != TranslationPhase.trigger) return;

    final generation = _generation;
    final activeProvider = _activeProvider = _input ? inputProvider : provider;
    final activeLanguage = _activeLanguage = _input ? inputLanguage : language;
    var source = snapshot.sourceText;
    snapshot = TranslationSnapshot(
      phase: TranslationPhase.translating,
      sourceText: source,
      translatedText: '',
    );
    notifyListeners();

    try {
      if (readSelection != null) {
        final text = await readSelection();
        if (generation != _generation) return;
        source = text ?? '';
        snapshot = TranslationSnapshot(
          phase: TranslationPhase.translating,
          sourceText: source,
          translatedText: '',
        );
        notifyListeners();
      }
    } on PlatformException catch (error) {
      if (generation != _generation) return;
      snapshot = snapshot.copyWith(
        phase: TranslationPhase.failed,
        message: error.code == SelectionReadFailures.secureField
            ? '密码框中的文字不会被读取。'
            : '无法准备选区翻译：${error.message ?? error.code}',
      );
      notifyListeners();
      return;
    } catch (error) {
      if (generation != _generation) return;
      snapshot = snapshot.copyWith(
        phase: TranslationPhase.failed,
        message: '无法准备选区翻译：$error',
      );
      notifyListeners();
      return;
    }
    await _translateSource(source, generation, activeProvider, activeLanguage);
  }

  Future<void> switchMode(TextMode mode) => _reprocess(mode, serviceOverride);

  Future<void> switchService(String serviceId) => _reprocess(mode, serviceId);

  Future<void> switchLanguages({
    required String? source,
    required String target,
  }) {
    if (codesOnly ||
        !isExpanded ||
        snapshot.phase == TranslationPhase.translating) {
      return Future.value();
    }
    sourceOverride = source;
    targetOverride = target;
    _directionBeforeSwap = null;
    return _reprocess(mode, serviceOverride);
  }

  Future<void> swapLanguages() {
    if (!canSwapLanguages) return Future.value();
    final previous = _directionBeforeSwap;
    if (previous == null) {
      final request = _progress!.request;
      _directionBeforeSwap = (
        source: sourceOverride,
        target: request.targetLanguage,
      );
      sourceOverride = request.targetLanguage;
      targetOverride = request.detectedLanguage;
    } else {
      sourceOverride = previous.source;
      targetOverride = previous.target;
      _directionBeforeSwap = null;
    }
    return _reprocess(mode, serviceOverride, selectedProvider: activeProvider);
  }

  Future<void> _reprocess(
    TextMode mode,
    String? serviceId, {
    TranslationProvider? selectedProvider,
  }) async {
    if (codesOnly ||
        !isExpanded ||
        snapshot.phase == TranslationPhase.translating) {
      return;
    }
    final source = snapshot.sourceText;
    final language = activeLanguage;
    _cancelTranslation();
    this.mode = mode;
    serviceOverride = serviceId;
    final generation = _generation;
    final provider =
        selectedProvider ??
        (serviceId != null
            ? serviceProviderFor(serviceId, mode)
            : mode == TextMode.translate
            ? this.provider
            : assistProviderFor(mode));
    if (provider == null) {
      snapshot = TranslationSnapshot(
        phase: TranslationPhase.failed,
        sourceText: source,
        translatedText: '',
        message: assistUnavailable,
      );
      notifyListeners();
      return;
    }
    _activeProvider = provider;
    _activeLanguage = language;
    snapshot = TranslationSnapshot(
      phase: TranslationPhase.translating,
      sourceText: source,
      translatedText: '',
    );
    notifyListeners();
    await _translateSource(source, generation, provider, language);
  }

  Future<void> _translateSource(
    String source,
    int generation,
    TranslationProvider provider,
    LanguageDirection language,
  ) async {
    if (source.trim().isEmpty) {
      snapshot = snapshot.copyWith(
        phase: TranslationPhase.failed,
        message: _readFailure == SelectionReadFailures.secureField
            ? '密码框中的文字不会被读取。'
            : '未读取到选中文字，请重新选择后使用翻译快捷键。',
      );
      notifyListeners();
      return;
    }
    if (source.characters.length > selectionLimit) {
      snapshot = TranslationSnapshot(
        phase: TranslationPhase.sizeLimited,
        sourceText: source,
        translatedText: '',
        message: '选区超过 50,000 个字符，未发送翻译请求。',
      );
      notifyListeners();
      return;
    }
    if (!_input &&
        mode == TextMode.translate &&
        _numericSelection.hasMatch(source.trim())) {
      snapshot = snapshot.copyWith(
        phase: TranslationPhase.completed,
        translatedText: source,
        pairs: [TranslationPair(source, source)],
      );
      notifyListeners();
      return;
    }
    final String? detected;
    try {
      detected = sourceOverride ?? await detectLanguage(source);
    } catch (error) {
      if (generation != _generation) return;
      snapshot = snapshot.copyWith(
        phase: TranslationPhase.failed,
        message: '无法准备选区翻译：$error',
      );
      notifyListeners();
      return;
    }
    if (generation != _generation) return;
    final direction = language.resolve(detected);
    snapshot = snapshot.copyWith(detectedLanguage: direction.detectedLanguage);
    final request = TranslationRequest(
      sourceText: source,
      detectedLanguage: direction.detectedLanguage,
      targetLanguage: switch (mode) {
        TextMode.translate => targetOverride ?? direction.targetLanguage,
        TextMode.explain => language.primaryCode,
        TextMode.polish || TextMode.correct =>
          direction.detectedLanguage ??
              LanguageDirection.normalize(language.primaryCode),
      },
    );

    if (mode == TextMode.translate && isDictionaryTerm(source)) {
      unawaited(_lookup(source.trim(), generation));
    }
    _progress = TranslationProgress(request);
    await _runTranslation(provider, _progress!);
  }

  void markSavedToVocabulary() {
    savedToVocabulary = true;
    notifyListeners();
  }

  Future<void> _lookup(String term, int generation) async {
    try {
      final found = await lookupDefinition(term);
      if (generation != _generation || found == null) return;
      definition = found;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> retry() async {
    if (!canRetry) return;
    final progress = _progress!;
    snapshot = snapshot.copyWith(
      phase: TranslationPhase.translating,
      translatedText: progress.completedText,
      pairs: List.unmodifiable(progress.pairs),
    );
    notifyListeners();
    await _translation?.cancel();
    if (!identical(progress, _progress)) return;
    await _runTranslation(_activeProvider!, progress);
  }

  Future<void> _runTranslation(
    TranslationProvider activeProvider,
    TranslationProgress progress,
  ) async {
    final generation = _generation;
    final completion = Completer<void>();
    _completion = completion;
    _translation =
        translateSegmented(
          activeProvider.translate,
          progress.request,
          progress: progress,
          usesSlidingContext: activeProvider.usesSlidingContext,
        ).listen(
          (event) {
            if (generation != _generation) return;
            switch (event) {
              case TranslationUpdate(:final addition):
                snapshot = snapshot.copyWith(
                  phase: TranslationPhase.translating,
                  translatedText: snapshot.translatedText + addition,
                  pairs: const [],
                  message: null,
                );
              case TranslationCompleted(:final pairs):
                snapshot = snapshot.copyWith(
                  phase: TranslationPhase.completed,
                  pairs: pairs,
                  message: null,
                );
              case TranslationFailure(:final message):
                snapshot = snapshot.copyWith(
                  phase: TranslationPhase.failed,
                  translatedText: progress.completedText,
                  pairs: List.unmodifiable(progress.pairs),
                  message: message,
                );
            }
            notifyListeners();
            if ((event is TranslationCompleted ||
                    event is TranslationFailure) &&
                !completion.isCompleted) {
              completion.complete();
            }
          },
          onDone: () {
            if (!completion.isCompleted) completion.complete();
            if (generation == _generation) {
              _translation = null;
              _completion = null;
            }
          },
        );
    await completion.future;
  }

  void dismiss() {
    captureId = null;
    codes = const [];
    _cancelTranslation();
    _collapsed = false;
    _pinned = false;
    sessionId = null;
    serviceOverride = null;
    sourceOverride = null;
    targetOverride = null;
    _directionBeforeSwap = null;
    snapshot = TranslationSnapshot.idle;
    notifyListeners();
  }

  void _cancelTranslation() {
    _generation += 1;
    definition = null;
    savedToVocabulary = false;
    _progress = null;
    _activeProvider = null;
    _activeLanguage = null;
    unawaited(_translation?.cancel());
    _translation = null;
    final completion = _completion;
    _completion = null;
    if (completion != null && !completion.isCompleted) completion.complete();
  }

  @override
  void dispose() {
    _cancelTranslation();
    super.dispose();
  }
}
