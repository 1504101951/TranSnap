import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/error_codes.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/payload_keys.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/settings_page.dart';
import '../common/constants/speech.dart';
import '../common/preferences/speech_preferences.dart';
import '../history/recordings/meeting.dart';
import '../history/recordings/meeting_store.dart';
import '../common/preferences/app_settings.dart';
import '../platform/settings_platform.dart';
import '../translation/live/live_region_session.dart';
import 'captions.dart';
import 'meeting_jobs.dart';
import 'recording_session.dart';
import 'speech_models.dart';
import 'transcription.dart';

class SpeechCoordinator {
  SpeechCoordinator({
    required this.store,
    required this.settings,
    required this.updateSpeech,
    required SettingsPlatform settingsPlatform,
    required this.platform,
    required this.modelDirectory,
    required LiveRegionSession translator,
  }) {
    captions = CaptionSession(translator, _publishCaption);
    recording = RecordingSession(store);
    jobs = MeetingJobs(store, models, settings, settingsPlatform);
  }

  static const _native = MethodChannel(ChannelNames.platform);
  final MeetingStore store;
  final AppSettings Function() settings;
  final Future<void> Function(void Function(AppSettings) change) updateSpeech;
  final Set<PlatformCapability> platform;
  final Directory modelDirectory;
  final models = <SpeechModel, SpeechModels>{};
  late final RecordingSession recording;
  late final CaptionSession captions;
  late final MeetingJobs jobs;
  late final Future<void> _ready = _loadModels();
  Map<String, String> _languages = {};
  String? _captionId;
  String? _status;
  String? _captionError;
  double? _progress;
  bool _captionOpen = false;
  bool _openingSettings = false;
  SoundSource _source = SoundSource.system;
  late RecognitionOptions _captionOptions;
  late RecognitionOptions _meetingOptions;
  final _buffers = <(String, SoundSource), UtteranceBuffer>{};
  Future<void> _recognition = Future.value();
  Future<void> _commands = Future.value();

  Future<void> _loadModels() async {
    final windows = platform.contains(PlatformCapability.sherpaOnnx);
    for (final model in [
      if (windows || platform.contains(PlatformCapability.fluidAudio))
        SpeechModel.diarization,
      if (windows) SpeechModel.local,
    ]) {
      models[model] = await SpeechModels.load(
        Directory('${modelDirectory.path}/${model.name}'),
        model,
        _publishState,
        windows: windows,
      );
    }
  }

  Future<void> resume() async {
    final unfinished = store.unfinished;
    if (unfinished.isEmpty) return;
    await _ready;
    for (final id in unfinished) {
      if (jobs.closing) return;
      await _completeMeeting(id);
    }
  }

  Future<void> _completeMeeting(
    String id, {
    Map<SegmentKey, Future<TranscriptSegment>> pending = const {},
  }) async {
    try {
      await jobs.run(id, pending: pending);
    } catch (error) {
      if (!jobs.closing) await _confirm('error', speechError(error));
    }
  }

  Future<SpeechCapabilities> _catalog() async {
    await _ready;
    if (platform.contains(PlatformCapability.systemRecognition) &&
        _languages.isEmpty) {
      _languages =
          await _native.invokeMapMethod<String, String>(
            MethodNames.speechCatalog,
          ) ??
          {};
    }
    return SpeechCapabilities(
      platform,
      _languages,
      hasOpenAI: settings().transcriptionService != null,
      localInstalled: models[SpeechModel.local]?.installed == true,
    );
  }

  Map<String, Object> get _state {
    final current = settings();
    return {
      'languages': _languages,
      'openAI': current.transcriptionService != null,
      'summary': current.summaryService != null,
      'models': {
        for (final entry in models.entries) entry.key.name: entry.value.state,
      },
    };
  }

  void _publishState() {
    unawaited(
      _native.invokeMethod<void>(MethodNames.publishSpeechState, _state),
    );
  }

  RecognitionOptions _selection(SpeechCapabilities catalog) {
    final current = settings();
    final engine = current.speech.engine;
    return RecognitionOptions(
      engine,
      catalog.language(engine, current.speechLanguage),
      current.speech.model,
    );
  }

  Map<String, Object> get _view => {
    ...captions.view,
    'status': ?_status,
    'progress': ?_progress,
    'error': ?_captionError,
    'needsModel': _captionError == SpeechDefaults.needsModel,
    'source': _source.name,
    'language': _captionOptions.language,
  };

  void _publishCaption() {
    if (_captionOpen) {
      unawaited(_native.invokeMethod<void>(MethodNames.publishCaption, _view));
    }
  }

  Future<void> _startCaption({bool reset = true}) async {
    final catalog = await _catalog();
    final current = settings();
    if (reset) {
      captions.start(current);
      _source = current.speech.captionSource;
      _captionOptions = _selection(catalog);
      _captionOpen = true;
      await _native.invokeMethod<void>(MethodNames.showCaption, {'open': true});
    }
    captions.clearLine();
    _progress = null;
    _status = null;
    _captionError = catalog.unavailable(_captionOptions.engine);
    _publishCaption();
    if (_captionError != null) return;
    final id = _captionId = store.newId();
    try {
      await _native.invokeMethod<void>(MethodNames.beginSpeech, {
        'id': id,
        'use': SpeechUse.caption.name,
        'sources': [_source.name],
        'recognize': true,
        ..._captionOptions.toMap(),
        'models': ?models[SpeechModel.local]?.directory.path,
      });
      if (captions.paused && id == _captionId) await _pause(id, true);
    } catch (error) {
      if (_captionId != id) return;
      _captionId = null;
      _captionError = speechError(error);
      _status = null;
      _progress = null;
      _publishCaption();
    }
  }

  Future<void> _stopCaption({bool close = true}) async {
    final id = _captionId;
    _captionId = null;
    _recognition = Future.value();
    _buffers.removeWhere((key, _) => key.$1 == id);
    if (!close) captions.clearLine();
    if (close) {
      _captionOpen = false;
      _openingSettings = false;
      captions.close();
      await _native.invokeMethod<void>(MethodNames.showCaption, {
        'open': false,
      });
    }
    if (id != null) {
      await _native.invokeMethod<int>(MethodNames.endSpeech, {
        'id': id,
        'discard': true,
      });
    }
  }

  Future<void> _pause(String id, bool paused) => _native.invokeMethod<void>(
    MethodNames.pauseSpeech,
    {'id': id, 'paused': paused},
  );

  Future<void> _captionAction(Map args) async {
    if (!_captionOpen) return;
    switch (CaptionAction.values.byName(args['action'] as String)) {
      case CaptionAction.close:
        await _stopCaption();
      case CaptionAction.pause:
        if (_captionId case final id?) await _pause(id, !captions.paused);
        captions.paused = !captions.paused;
        _publishCaption();
      case CaptionAction.copy:
        if (captions.transcript.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: captions.transcript));
        }
      case CaptionAction.retry:
        if (_captionError == SpeechDefaults.needsModel &&
            models[SpeechModel.local]?.installed != true) {
          _openingSettings = true;
          await _native.invokeMethod<void>(MethodNames.openSettings, {
            'page': SettingsPage.speechRecognition.name,
          });
          return;
        }
        await _stopCaption(close: false);
        if (_captionOptions.engine == SpeechEngine.openAI) {
          _captionOptions = RecognitionOptions(
            SpeechEngine.openAI,
            _captionOptions.language,
            settings().speech.model,
          );
        }
        await _startCaption(reset: false);
      case CaptionAction.adjust:
        final catalog = await _catalog();
        final choice = await _native.invokeMapMethod<String, String>(
          MethodNames.captionMenu,
          {
            ..._view,
            'languages': catalog.languages(_captionOptions.engine),
            'sources': {
              for (final item in [SoundSource.system, SoundSource.microphone])
                item.name: item.label,
            },
            'modes': {
              for (final item in CaptionMode.values) item.name: item.label,
            },
          },
        );
        if (choice == null || !_captionOpen) return;
        if (choice.containsKey('copy')) {
          if (captions.transcript.isNotEmpty) {
            await Clipboard.setData(ClipboardData(text: captions.transcript));
          }
          return;
        }
        if (choice['mode'] case final mode?) {
          captions.mode = CaptionMode.values.byName(mode);
          _publishCaption();
          return;
        }
        if (choice['source'] case final source?) {
          _source = SoundSource.values.byName(source);
        }
        if (choice['language'] case final language?) {
          _captionOptions = RecognitionOptions(
            _captionOptions.engine,
            language,
            _captionOptions.model,
          );
        }
        await _stopCaption(close: false);
        await _startCaption(reset: false);
    }
  }

  Future<bool> _confirm(String prompt, String message) async {
    final reply = await _native.invokeMapMethod<String, bool>(
      MethodNames.meetingPrompt,
      {'prompt': prompt, 'message': message},
    );
    if (reply?['accepted'] != true) return false;
    if (prompt == 'consent' && reply?['skip'] == true) {
      await updateSpeech(
        (candidate) => candidate.speech.skipRecordingConsent = true,
      );
    }
    return true;
  }

  Future<void> _beginMeeting() async {
    final catalog = await _catalog();
    final prefs = settings().speech;
    if (!prefs.skipRecordingConsent &&
        !await _confirm('consent', '录音前请确认已获得在场人员同意')) {
      return;
    }
    _meetingOptions = _selection(catalog);
    var automatic = prefs.autoTranscribe;
    final reason = catalog.unavailable(_meetingOptions.engine);
    if (automatic && reason != null) {
      if (!await _confirm('audio', '$reason\n本次仅保存音频，之后可在录音详情中转文字。')) return;
      automatic = false;
    }
    final id = recording.prepare(
      source: prefs.meetingSource,
      options: _meetingOptions,
      autoTranscribe: automatic,
      identifySpeakers: jobs.identifiesSpeakers,
      autoSummary: settings().autoSummarize,
    );
    try {
      final started = await _native.invokeMethod<int>(MethodNames.beginSpeech, {
        'id': id,
        'use': SpeechUse.meeting.name,
        'path': store.temporary(id).path,
        'sources': prefs.meetingSource.channels
            .map((source) => source.name)
            .toList(),
        'recognize': automatic,
        ..._meetingOptions.toMap(),
        'models': ?models[SpeechModel.local]?.directory.path,
      });
      recording.started(started!);
    } catch (_) {
      recording.discard();
      rethrow;
    }
  }

  Future<void> _endMeeting({bool discard = false, bool exiting = false}) async {
    final id = recording.id;
    if (id == null) return;
    recording.finish();
    int? duration;
    try {
      duration = await _native.invokeMethod<int>(MethodNames.endSpeech, {
        'id': id,
        'discard': discard,
      });
    } catch (_) {
      _buffers.removeWhere((key, _) => key.$1 == id);
      recording.discard();
      rethrow;
    }
    for (final key in _buffers.keys.where((key) => key.$1 == id).toList()) {
      final last = _buffers.remove(key)!.finish();
      if (last != null && !discard) _clip(id, last);
    }
    if (discard) {
      recording.discard();
      return;
    }
    final pending = recording.save(duration!);
    if (!exiting) unawaited(_completeMeeting(id, pending: pending));
  }

  Future<void> _showMeeting(String id) => _native.invokeMethod<void>(
    MethodNames.showMeeting,
    {'id': id, 'path': store.audio(id).path},
  );

  Future<bool> _command(Map args) async {
    switch (SpeechAction.values.byName(args['action'] as String)) {
      case SpeechAction.captions:
        if (_captionOpen) {
          await _stopCaption();
        } else {
          await _startCaption();
        }
      case SpeechAction.meeting:
        if (recording.id case final id?) {
          await _endMeeting();
          await _showMeeting(id);
        } else {
          await _beginMeeting();
        }
      case SpeechAction.pauseMeeting:
        if (recording.id case final id?) {
          await _pause(id, !recording.paused);
          recording.setPaused(!recording.paused);
        }
      case SpeechAction.discardMeeting:
        if (recording.active &&
            await _confirm('discard', '放弃录音后将不会保存音频和转写文字。')) {
          await _endMeeting(discard: true);
        }
      case SpeechAction.source:
        final source = MeetingSource.values.byName(args['source'] as String);
        await updateSpeech(
          (candidate) => candidate.speech.meetingSource = source,
        );
      case SpeechAction.exit:
        if (recording.active) {
          if (!await _confirm('exit', '正在录音，退出将保存已录内容，下次启动后继续转写。')) {
            return false;
          }
          await _endMeeting(exiting: true);
        }
        jobs.closing = true;
        if (_captionOpen) await _stopCaption();
    }
    return true;
  }

  void _clip(String id, SpeechClip clip) {
    if (id == recording.id) {
      final options = _meetingOptions;
      recording.add(clip, () => jobs.recognize(options, clip.pcm));
    } else if (id == _captionId) {
      _recognition = _recognition.then((_) async {
        if (_captionId != id) return;
        try {
          final text = await jobs.recognize(_captionOptions, clip.pcm);
          if (_captionId != id) return;
          _captionError = null;
          unawaited(captions.accept(text, finalized: true));
        } catch (error) {
          if (_captionId == id) {
            _captionError = speechError(error);
            _publishCaption();
          }
        }
      });
    }
  }

  Future<void> _interrupted(String id, String reason) async {
    if (id != recording.id || recording.phase == RecordingPhase.finishing) {
      return;
    }
    try {
      await _endMeeting();
    } catch (error) {
      await _confirm('error', speechError(error));
      return;
    }
    await _confirm('error', '录音已中断，已保存录制的内容。\n$reason');
  }

  void _event(Map event) {
    final id = event['id'] as String;
    if (id != _captionId && id != recording.id) return;
    switch (SpeechEvent.values.byName(event['event'] as String)) {
      case SpeechEvent.samples:
        final source = SoundSource.values.byName(event['source'] as String);
        final buffer = _buffers.putIfAbsent((
          id,
          source,
        ), () => UtteranceBuffer(source));
        for (final clip in buffer.add(event['pcm'] as Uint8List)) {
          _clip(id, clip);
        }
      case SpeechEvent.segment:
        _clip(id, (
          segment: TranscriptSegment.fromMap(event),
          pcm: event['pcm'] as Uint8List,
        ));
      case SpeechEvent.text:
        if (id == _captionId) {
          _status = null;
          _progress = null;
          unawaited(
            captions.accept(
              event['text'] as String,
              finalized: event['final'] as bool,
            ),
          );
        }
      case SpeechEvent.status:
        if (id == _captionId) {
          _status = event['status'] as String?;
          _progress = (event['progress'] as num?)?.toDouble();
          _publishCaption();
        }
      case SpeechEvent.error:
        final reason = event['error'] as String;
        if (id == _captionId) {
          _captionError = reason;
          _progress = null;
          _status = null;
          _publishCaption();
        } else {
          _commands = _commands.then((_) => _interrupted(id, reason));
        }
    }
  }

  Future<Object?> _model(Map args) async {
    final kind = SpeechModel.values.byName(args['kind'] as String);
    final model = models[kind]!;
    switch (ModelAction.values.byName(args['action'] as String)) {
      case ModelAction.install:
        final source = args['source'] as String?;
        final installed = await model.install(
          source: source == null ? null : Directory(source),
        );
        if (installed &&
            _openingSettings &&
            _captionOpen &&
            kind == SpeechModel.local) {
          _openingSettings = false;
          await _startCaption(reset: false);
        }
        return installed;
      case ModelAction.cancel:
        model.cancel();
      case ModelAction.uninstall:
        if (jobs.busy ||
            recording.active ||
            (kind == SpeechModel.local && _captionId != null)) {
          throw const FormatException('请先结束正在进行的识别或录音。');
        }
        model.uninstall();
    }
    return null;
  }

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments as Map? ?? const {};
    try {
      if (call.method == MethodNames.speechEvent) {
        _event(args);
        return null;
      }
      if (call.method == MethodNames.speechCommand ||
          call.method == DartEngineMethodNames.captionAction) {
        final result = _commands.then<Object?>((_) async {
          if (call.method == MethodNames.speechCommand) return _command(args);
          await _captionAction(args);
          return null;
        });
        _commands = result.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        );
        return await result;
      }
      if (call.method == DartEngineMethodNames.captionView) return _view;
      if (call.method == DartEngineMethodNames.captionOverflow) {
        if (_captionOpen) unawaited(captions.cut(args['draft'] as int));
        return null;
      }
      await _ready;
      final id = args['id'] as String?;
      switch (call.method) {
        case DartEngineMethodNames.speechState:
          await _catalog();
          final usage = store.usage;
          return {
            ..._state,
            'count': usage.count,
            'bytes': usage.bytes,
            'recent': [for (final item in store.recent) item.toMap()],
          };
        case DartEngineMethodNames.speechModel:
          return await _model(args);
        case DartEngineMethodNames.meetingList:
          return [
            for (final row in store.list(args['query'] as String? ?? ''))
              row.toMap(),
          ];
        case DartEngineMethodNames.meetingView:
          final item = store.get(id!);
          if (item == null) return null;
          final catalog = await _catalog();
          return {
            ...item.toMap(),
            PayloadKeys.meetingSpeech: _state,
            'recognition': _selection(catalog).toMap(),
          };
        case DartEngineMethodNames.openMeeting:
          if (store.contains(id!)) await _showMeeting(id);
        case DartEngineMethodNames.meetingEdit:
          store.rename(
            id!,
            args['name'] as String,
            speaker: args['speaker'] as int?,
            source: args['source'] == null
                ? null
                : SoundSource.values.byName(args['source'] as String),
          );
        case DartEngineMethodNames.removeMeetings:
          await _native.invokeMethod<void>(MethodNames.closeMeeting, {
            'id': ?id,
          });
          jobs.remove(id);
        case DartEngineMethodNames.retryTranscript:
          await jobs.run(
            id!,
            retry: (
              source: SoundSource.values.byName(args['source'] as String),
              start: args['start'] as int,
            ),
          );
        case DartEngineMethodNames.transcribeMeeting:
          final options = RecognitionOptions.fromMap(args);
          final reason = (await _catalog()).unavailable(options.engine);
          if (reason != null) throw FormatException(reason);
          await jobs.run(id!, replacement: options);
        case DartEngineMethodNames.summarizeMeeting:
          await jobs.run(id!, summary: true);
        case DartEngineMethodNames.retrySpeakers:
          await jobs.run(id!, speakers: true);
        default:
          throw MissingPluginException('未知语音操作。');
      }
    } on PlatformException {
      rethrow;
    } catch (error) {
      throw PlatformException(
        code: ErrorCodes.speech,
        message: speechError(error),
      );
    }
    return null;
  }
}
