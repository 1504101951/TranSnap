import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/history/recordings/meeting_store.dart';
import 'package:transnap/src/platform/channel_platform_bridge.dart';
import 'package:transnap/src/speech/speech_coordinator.dart';
import 'package:transnap/src/translation/live/live_region_session.dart';
import 'package:transnap/src/translation/providers/provider_selection.dart';

import '../support/mock_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late Database database;
  late MeetingStore store;
  late SpeechCoordinator voice;
  late AppSettings settings;
  var accept = false;
  late Completer<String> interrupted;
  Future<Object?> command(SpeechAction action) => voice.handle(
    MethodCall(MethodNames.speechCommand, {'action': action.name}),
  );

  setUp(() {
    folder = Directory.systemTemp.createTempSync('voice-session-');
    database = sqlite3.openInMemory();
    store = MeetingStore(database, Directory('${folder.path}/Recordings'));
    settings = AppSettings(primaryLanguage: 'zh-CN', secondaryLanguage: 'ja');
    settings.speech.engine = SpeechEngine.local;
    final platform = ChannelPlatformBridge();
    voice = SpeechCoordinator(
      store: store,
      settings: () => settings,
      settingsPlatform: platform,
      updateSpeech: (change) async => change(settings),
      platform: {PlatformCapability.speech, PlatformCapability.sherpaOnnx},
      modelDirectory: Directory('${folder.path}/SpeechModels'),
      translator: LiveRegionSession(
        providerFor: (value) => providerForSettings(value, platform),
        detectLanguage: (_) async => 'zh-CN',
        clock: SystemLiveRegionClock(),
      ),
    );
    accept = false;
    interrupted = Completer<String>();
    mockChannel(const MethodChannel(ChannelNames.platform), (call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case MethodNames.meetingPrompt:
          if (args['prompt'] == 'error') {
            interrupted.complete(args['message'] as String);
          }
          return {'accepted': accept, 'skip': accept};
        case MethodNames.beginSpeech:
          File(args['path'] as String).writeAsBytesSync([1, 3, 5]);
          return DateTime(2026, 12, 17, 14, 15).millisecondsSinceEpoch;
        case MethodNames.endSpeech:
          return 1500;
        default:
          return null;
      }
    });
  });
  tearDown(() {
    database.close();
    folder.deleteSync(recursive: true);
  });

  test('Windows 未安装模型时字幕给出下载入口，拒绝录音不产生文件，采集中断保存已录内容', () async {
    await command(SpeechAction.captions);
    Future<Map> caption() async =>
        (await voice.handle(
              const MethodCall(DartEngineMethodNames.captionView),
            ))!
            as Map;
    expect((await caption())['needsModel'], isTrue);
    expect((await caption())['language'], 'ja');
    await command(SpeechAction.meeting);
    expect(voice.recording.active, isFalse);
    expect(store.directory.listSync(), isEmpty);
    accept = true;
    await command(SpeechAction.meeting);
    expect(settings.speech.skipRecordingConsent, isTrue);
    final id = voice.recording.id!;
    await voice.handle(
      MethodCall(MethodNames.speechEvent, {
        'id': id,
        'event': SpeechEvent.error.name,
        'error': '音频设备已断开',
      }),
    );
    expect(await interrupted.future, contains('音频设备已断开'));
    expect(voice.recording.active, isFalse);
    expect(store.audio(id).readAsBytesSync(), [1, 3, 5]);
    expect(store.get(id)!.info.status, MeetingStatus.audio);
    expect((await caption())['error'], SpeechDefaults.needsModel);
    await command(SpeechAction.captions);
  });

  test('录音暂停时取消退出保留现场，确认退出后保存并停止后台任务', () async {
    settings.speech.autoTranscribe = false;
    accept = true;
    await command(SpeechAction.meeting);
    await command(SpeechAction.pauseMeeting);
    accept = false;
    expect(await command(SpeechAction.exit), isFalse);
    expect(voice.recording.paused, isTrue);
    expect(voice.jobs.closing, isFalse);
    expect(store.list(), isEmpty);
    accept = true;
    expect(await command(SpeechAction.exit), isTrue);
    expect(voice.recording.active, isFalse);
    expect(voice.jobs.closing, isTrue);
    expect(store.list().single.duration, 1500);
  });
}
