import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart';

import 'src/capture/capture_app.dart';
import 'src/speech/speech_coordinator.dart';
import 'src/speech/caption_app.dart';
import 'src/speech/meeting_app.dart';
import 'src/history/recordings/meeting_store.dart';
import 'src/common/constants/speech.dart';
import 'src/translation/document/document_session.dart';
import 'src/translation/document/document_app.dart';
import 'src/common/constants/protocol/channel_names.dart';
import 'src/common/constants/translation/live_region.dart';
import 'src/common/constants/protocol/method_names.dart';
import 'src/common/constants/protocol/platform_capabilities.dart';
import 'src/common/constants/protocol/preference_keys.dart';
import 'src/common/utils/mcp_geometry.dart';
import 'src/common/widgets/feedback/focus_visibility.dart';
import 'src/history/history_app.dart';
import 'src/history/history_requests.dart';
import 'src/history/screenshot/screenshot_history.dart';
import 'src/history/translation/translation_history.dart';
import 'src/history/vocabulary/vocabulary.dart';
import 'src/platform/app_updates.dart';
import 'src/platform/channel_platform_bridge.dart';
import 'src/screenshot/screenshot_app.dart';
import 'src/translation/selection/paste_target.dart';
import 'src/translation/selection/selection_context.dart';
import 'src/translation/selection/selection_gestures.dart';
import 'src/translation/selection/selection_session.dart';
import 'src/translation/selection/selection_translation_app.dart';
import 'src/common/preferences/app_settings.dart';
import 'src/settings/general/permission_wizard_app.dart';
import 'src/settings/settings_app.dart';
import 'src/tutorial/tutorial_app.dart';
import 'src/tutorial/tutorial_host.dart';
import 'src/common/preferences/service_config.dart';
import 'src/settings/settings_controller.dart';
import 'src/common/utils/language_detection.dart';
import 'src/translation/live/live_region_session.dart';
import 'src/translation/providers/provider_selection.dart';
import 'src/common/fonts/font_library.dart';
import 'src/translation/providers/service_verifier.dart';
import 'src/translation/providers/translation_http.dart';
import 'src/common/constants/translation/text_mode.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FocusVisibility.install();
  final bridge = ChannelPlatformBridge();
  try {
    await _startApplication(bridge);
  } catch (error) {
    await bridge.appStartFailed('$error');
    rethrow;
  }
}

Future<void> _startApplication(ChannelPlatformBridge bridge) async {
  final total = Stopwatch()..start();
  final stage = Stopwatch()..start();
  final capabilities = await bridge.capabilities();
  final stored = await bridge.loadSettings();
  final initial = AppSettings.fromMap({
    PreferenceKeys.defaultServiceId: ServiceConfig.builtins(capabilities)
        .keys
        .first,
    ...stored,
  });
  var userLanguages = LanguageDetection.preferred(stored);
  Future<String?> detectLanguage(String text) =>
      LanguageDetection.detect(text, userLanguages, bridge.languageCandidates);
  unawaited(bridge.perfMark('launch-dart-settings', stage));
  stage.reset();
  final support = await bridge.applicationSupportPath();
  Directory(support).createSync(recursive: true);
  final database = sqlite3.open('$support/translation_history.sqlite')
    ..execute('PRAGMA journal_mode=WAL');
  unawaited(bridge.perfMark('launch-dart-database', stage));
  final history = TranslationHistoryStore(
    database,
    onChanged: () => unawaited(bridge.notifyHistoryChanged()),
  );
  final screenshots = ScreenshotHistoryStore(
    database,
    Directory('$support/ScreenshotHistory'),
    onChanged: () => unawaited(bridge.notifyHistoryChanged()),
  );
  final vocabulary = VocabularyStore(
    database,
    onChanged: () => unawaited(bridge.notifyHistoryChanged()),
  );
  final session = SelectionSession(
    pronunciation: initial.pronunciation,
    provider: providerForSettings(initial, bridge),
    inputProvider: providerForInput(initial, bridge),
    detectLanguage: detectLanguage,
    language: initial.direction,
    inputLanguage: initial.inputDirection,
    lookupDefinition: capabilities.contains(PlatformCapability.dictionary)
        ? bridge.lookupDefinition
        : null,
  );
  final live = LiveRegionSession(
    providerFor: (settings) => providerForSettings(settings, bridge),
    detectLanguage: detectLanguage,
    clock: SystemLiveRegionClock(),
    onView: (view) {
      unawaited(bridge.publishLiveRegion(view.toMap()));
    },
  );
  late final FontLibrary fonts;
  late final SpeechCoordinator? speech;
  final updates = AppUpdates(bridge);
  final settings = SettingsController(
    initial: initial,
    platform: bridge,
    verifier: const DefaultTranslationServiceVerifier(),
    onSaved: (candidate) {
      updates.schedule(candidate.automaticUpdates);
      final closedId = session.dismissIfServiceRemoved({
        for (final service in candidate.services) service.id,
      });
      if (closedId != null) {
        unawaited(bridge.stopSpeech());
        unawaited(bridge.hideOverlay(sessionId: closedId));
      }
      if (!session.isExpanded) session.dismiss();
      session.pronunciation = candidate.pronunciation;
      session.language = candidate.direction;
      session.inputLanguage = candidate.inputDirection;
      session.provider = providerForSettings(candidate, bridge);
      session.inputProvider = providerForInput(candidate, bridge);
      session.serviceChoices = () => serviceChoices(candidate, capabilities);
      live.noteSettings(candidate);
      speech?.captions.noteSettings(candidate);
      userLanguages = LanguageDetection.preferred(candidate.toMap());
      unawaited(fonts.noteSelection(candidate.fontSet));
    },
  );
  fonts = FontLibrary(
    directory: Directory('$support/Fonts'),
    publish: bridge.publishFontState,
    select: (set) => settings.handle(
      MethodCall(DartEngineMethodNames.selectFontSet, set.name),
    ),
    selected: () => settings.current.fontSet,
  );
  unawaited(fonts.start());
  session.assistProviderFor = (mode) =>
      assistProviderForSettings(settings.current, bridge, mode);
  session.serviceProviderFor = (serviceId, mode) => mode == TextMode.translate
      ? providerForService(settings.current, bridge, serviceId)
      : assistProviderForService(settings.current, bridge, mode, serviceId);
  session.serviceChoices = () => serviceChoices(initial, capabilities);

  void prewarm() {
    final origin = translationOrigin(settings.current);
    if (origin != null) unawaited(prewarmTranslationConnection(origin));
  }

  String? screenshotCapture;
  var screenshotGeneration = 0;
  final screenshotTranslation = LiveRegionSession(
    providerFor: (settings) => providerForSettings(settings, bridge),
    detectLanguage: detectLanguage,
    clock: SystemLiveRegionClock(),
    onView: (view) {
      final id = screenshotCapture;
      if (id == null) return;
      unawaited(
        bridge.publishScreenshotTranslation({'id': id, ...view.toMap()}),
      );
    },
  );

  final documents = DocumentTranslator(
    LiveRegionSession(
      providerFor: (settings) => providerForSettings(settings, bridge),
      detectLanguage: detectLanguage,
      clock: SystemLiveRegionClock(),
    ),
  );
  const native = MethodChannel(ChannelNames.platform);
  speech = capabilities.contains(PlatformCapability.speech)
      ? SpeechCoordinator(
          store: MeetingStore(
            database,
            Directory('$support/Recordings'),
            onChanged: (id) => unawaited(
              native.invokeMethod<void>(MethodNames.recordingsChanged, {
                'id': ?id,
              }),
            ),
          ),
          modelDirectory: Directory(
            '$support/${SpeechDefaults.modelDirectory}',
          ),
          settings: () => settings.current,
          updateSpeech: settings.updateSpeech,
          settingsPlatform: settings.platform,
          platform: capabilities,
          translator: LiveRegionSession(
            providerFor: (settings) => providerForSettings(settings, bridge),
            detectLanguage: detectLanguage,
            clock: SystemLiveRegionClock(),
          ),
        )
      : null;
  final gestures = SelectionGestureDetector();
  bridge.handleApplicationRequests((call) async {
    switch (call.method) {
      case MethodNames.speechCommand:
      case MethodNames.speechEvent:
      case DartEngineMethodNames.speechState:
      case DartEngineMethodNames.speechModel:
      case DartEngineMethodNames.captionOverflow:
      case DartEngineMethodNames.captionView:
      case DartEngineMethodNames.meetingList:
      case DartEngineMethodNames.meetingView:
      case DartEngineMethodNames.meetingEdit:
      case DartEngineMethodNames.removeMeetings:
      case DartEngineMethodNames.retryTranscript:
      case DartEngineMethodNames.transcribeMeeting:
      case DartEngineMethodNames.summarizeMeeting:
      case DartEngineMethodNames.retrySpeakers:
      case DartEngineMethodNames.openMeeting:
      case DartEngineMethodNames.captionAction:
        return speech?.handle(call);
      case DartEngineMethodNames.prepareDocument:
      case DartEngineMethodNames.translateDocumentPage:
      case DartEngineMethodNames.pauseDocument:
      case MethodNames.cancelDocument:
        return documents.handle(call, settings.current);
      case MethodNames.checkForUpdates:
        await updates.check();
        return null;
      case DartEngineMethodNames.getSettings:
      case DartEngineMethodNames.saveSettings:
      case MethodNames.saveDrawingPreferences:
      case MethodNames.saveRecordingOptions:
      case MethodNames.toggleAutomatic:
      case DartEngineMethodNames.testService:
      case DartEngineMethodNames.checkSystemTranslation:
        return settings.handle(call);
      case DartEngineMethodNames.downloadFontSet:
      case DartEngineMethodNames.cancelFontDownload:
      case DartEngineMethodNames.uninstallFontSet:
        return fonts.handle(call);
      case MethodNames.selectionPointer:
      case MethodNames.selectionKey:
        return gestures.handle(call);
      case MethodNames.prepareMcpGeometry:
        return McpGeometry.plan(call.arguments as Map);
      case MethodNames.pasteTarget:
        return PasteTarget.handle(call);
      case MethodNames.shouldCopySelection:
      case MethodNames.acceptsCopiedSelection:
        return handleSelectionContextRequest(call);
      case DartEngineMethodNames.historyPage:
      case DartEngineMethodNames.historyRecording:
      case DartEngineMethodNames.setHistoryRecording:
      case DartEngineMethodNames.historySources:
      case DartEngineMethodNames.historyRetention:
      case DartEngineMethodNames.setHistoryRetention:
      case DartEngineMethodNames.deleteHistory:
      case DartEngineMethodNames.clearHistory:
        return handleHistoryRequest(history, call);
      case DartEngineMethodNames.vocabularyList:
      case DartEngineMethodNames.deleteVocabulary:
      case DartEngineMethodNames.vocabularyCsv:
        return handleVocabularyRequest(vocabulary, call);
      case MethodNames.recordScreenshotHistory:
      case DartEngineMethodNames.screenshotHistoryList:
      case DartEngineMethodNames.deleteScreenshotHistory:
      case DartEngineMethodNames.clearScreenshotHistory:
      case MethodNames.screenshotHistoryRecording:
      case DartEngineMethodNames.setScreenshotHistoryRecording:
      case DartEngineMethodNames.addScreenshotHistory:
        return handleScreenshotHistoryRequest(
          screenshots,
          call,
          DateTime.now().millisecondsSinceEpoch,
        );
      case MethodNames.liveRegionCommand:
        final command = Map<Object?, Object?>.from(call.arguments as Map);
        final generation = command['generation'] as int;
        final action = LiveRegionAction.values.byName(
          command['action'] as String,
        );
        switch (action) {
          case LiveRegionAction.start:
            prewarm();
            live.start(settings.current, generation);
          case LiveRegionAction.pause:
            live.pause(generation);
          case LiveRegionAction.resume:
            live.resume(generation);
          case LiveRegionAction.end:
            live.end(generation);
          case LiveRegionAction.discard:
            live.discard(generation);
          case LiveRegionAction.captureFailed:
            live.captureUnavailable(generation, command['failure'] as String);
        }
        return null;
      case MethodNames.liveRegionOcr:
        final sample = Map<Object?, Object?>.from(call.arguments as Map);
        await live.onOcr(
          LiveOcrSample(
            generation: sample['generation'] as int,
            failure: sample['failure'] as String?,
            blocks: [
              for (final item in sample['blocks'] as List? ?? const [])
                LiveTextBlock.fromMap(item as Map),
            ],
          ),
        );
        return null;
      case MethodNames.cancelScreenshotTranslation:
        final map = Map<Object?, Object?>.from(call.arguments as Map);
        if (session.captureId == map['id'] && session.sessionId != null) {
          final id = session.sessionId!;
          session.dismiss();
          await bridge.stopSpeech();
          await bridge.hideOverlay(sessionId: id);
        }
        if (screenshotCapture != map['id']) return null;
        screenshotCapture = null;
        screenshotGeneration += 1;
        screenshotTranslation.end(screenshotGeneration);
        return null;
      case MethodNames.prewarmTranslation:
        prewarm();
        return null;
      case MethodNames.translateScreenshotBlocks:
        final map = Map<Object?, Object?>.from(call.arguments as Map);
        screenshotCapture = map['id'] as String;
        screenshotGeneration += 1;
        screenshotTranslation.start(settings.current, screenshotGeneration);
        await screenshotTranslation.onOcr(
          LiveOcrSample(
            generation: screenshotGeneration,
            blocks: [
              for (final item in map['blocks'] as List)
                LiveTextBlock.fromMap(item as Map),
            ],
          ),
        );
        return null;
      default:
        final handled = await TutorialHost.tryHandle(
          call,
          currentSettings: () => settings.current,
          platform: bridge,
          detectLanguage: detectLanguage,
        );
        if (handled.handled) return handled.result;
        throw MissingPluginException('未知应用操作：${call.method}');
    }
  });

  stage.reset();
  try {
    await bridge.applySettings(initial.toMap());
  } on PlatformException catch (error) {
    settings.error = error.message;
  }
  unawaited(bridge.perfMark('launch-dart-apply', stage));
  runApp(
    TranSnapApp(
      bridge: bridge,
      session: session,
      history: history,
      vocabulary: vocabulary,
    ),
  );
  await bridge.appReady();
  unawaited(speech?.resume());
  updates.schedule(settings.current.automaticUpdates);
  unawaited(bridge.perfMark('launch-dart-ready', total));
}

@pragma('vm:entry-point')
Future<void> settingsMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final capabilities = await _windowCapabilities();
  final windowState = PlatformCapability.readsSettingsWindowState
      ? await const MethodChannel(ChannelNames.settings)
            .invokeMapMethod<String, Object?>(MethodNames.settingsWindowState)
      : null;
  await _runWindow(
    SettingsApp(
      capabilities: capabilities,
      windowState: windowState,
      extraSidebarFooters: TutorialHost.settingsFooters(capabilities),
    ),
  );
}

@pragma('vm:entry-point')
Future<void> screenshotMain() async {
  await _runWindow(const ScreenshotApp());
}

@pragma('vm:entry-point')
Future<void> captureMain() async {
  await _runWindow(const CaptureApp());
}

@pragma('vm:entry-point')
Future<void> permissionWizardMain() async {
  await _runWindow(const PermissionWizardApp());
}

@pragma('vm:entry-point')
Future<void> tutorialMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _runWindow(TutorialApp(capabilities: await _windowCapabilities()));
}

@pragma('vm:entry-point')
Future<void> captionMain() async {
  await _runWindow(const CaptionApp());
}

@pragma('vm:entry-point')
Future<void> meetingMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _runWindow(MeetingApp(capabilities: await _windowCapabilities()));
}

@pragma('vm:entry-point')
Future<void> documentMain() async {
  await _runWindow(const DocumentApp());
}

@pragma('vm:entry-point')
Future<void> historyMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _runWindow(HistoryApp(capabilities: await _windowCapabilities()));
}

Future<Set<PlatformCapability>> _windowCapabilities() async =>
    PlatformCapability.parse(
      (await const MethodChannel(ChannelNames.settings)
          .invokeListMethod<Object?>(MethodNames.capabilities))!,
    );

Future<void> _runWindow(Widget app) async {
  WidgetsFlutterBinding.ensureInitialized();
  FocusVisibility.install();
  runApp(app);
  const startup = MethodChannel(ChannelNames.windowStartup);
  await startup.invokeMethod<void>(MethodNames.windowReady);
}
