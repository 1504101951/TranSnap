import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/utils/date_text.dart';
import 'package:transnap/src/common/constants/history.dart';
import 'package:transnap/src/history/history_session.dart';
import 'package:transnap/src/history/recordings/meeting.dart';
import 'package:transnap/src/history/recordings/meeting_store.dart';
import 'package:transnap/src/platform/channel_platform_bridge.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/speech/speech_coordinator.dart';
import 'package:transnap/src/translation/live/live_region_session.dart';
import 'package:transnap/src/translation/providers/provider_selection.dart';

import '../support/mock_channel.dart';
import '../support/settings_pages.dart';
import '../support/window_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late Database database;
  late MeetingStore store;
  late SpeechCoordinator voice;
  late AppSettings settings;
  var accept = false;
  late Completer<String> interrupted;
  Map? detail;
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
    detail = null;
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
        case MethodNames.showMeeting:
          detail = await voice.handle(
            MethodCall(DartEngineMethodNames.meetingView, {'id': args['id']}),
          ) as Map?;
          return null;
        default:
          return null;
      }
    });
  });
  tearDown(() {
    database.close();
    folder.deleteSync(recursive: true);
  });

  test('调整菜单复制本次全部字幕按定稿顺序包含强制断句，跳过暂停、未定稿和关闭后的旧事件', () async {
    settings.speech.engine = SpeechEngine.system;
    voice.platform
      ..remove(PlatformCapability.sherpaOnnx)
      ..add(PlatformCapability.systemRecognition);
    late String id;
    String? clipboard;
    mockChannel(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    mockChannel(const MethodChannel(ChannelNames.platform), (call) async {
      switch (call.method) {
        case MethodNames.speechCatalog:
          return {'ja': '日语'};
        case MethodNames.beginSpeech:
          id = (call.arguments as Map)['id'] as String;
          return 0;
        case MethodNames.captionMenu:
          return {'copy': 'true'};
        case MethodNames.endSpeech:
          return 0;
      }
      return null;
    });
    Future<Object?> text(String value, {bool finalized = false}) =>
        voice.handle(
          MethodCall(MethodNames.speechEvent, {
            'event': SpeechEvent.text.name,
            'id': id,
            'text': value,
            'final': finalized,
          }),
        );
    Future<Object?> action(CaptionAction value) => voice.handle(
      MethodCall(DartEngineMethodNames.captionAction, {'action': value.name}),
    );

    await command(SpeechAction.captions);
    await text('123');
    await voice.handle(
      MethodCall(DartEngineMethodNames.captionOverflow, {
        'draft': voice.captions.view['draft'],
      }),
    );
    await text('123 ，456', finalized: true);
    await action(CaptionAction.pause);
    await text('789', finalized: true);
    await action(CaptionAction.pause);
    await text('890', finalized: true);
    await text('999');
    await action(CaptionAction.adjust);
    expect(clipboard, '123\n\n456\n\n890');
    await action(CaptionAction.close);
    await text('999', finalized: true);
    expect(voice.captions.transcript, isEmpty);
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
    expect(detail, isNull);
    expect((await caption())['error'], SpeechDefaults.needsModel);
    await command(SpeechAction.captions);
  });

  testWidgets('最近录音从 0、1、2 到 3 条只展示最新两条，改名和删除刷新，点击进入详情和全部录音', (tester) async {
    setTestWindowSize(tester, const Size(960, 1060));
    const channel = MethodChannel(ChannelNames.settings);
    const history = MethodChannel('test/history-recordings');
    mockChannel(
      history,
      (call) async => switch (call.method) {
        DartEngineMethodNames.historyPage ||
        DartEngineMethodNames.historySources => [],
        DartEngineMethodNames.historyRetention => {
          'days': 30,
          'confirmed': true,
        },
        _ => null,
      },
    );
    final search = TextEditingController();
    final session = HistorySession(
      channel: history,
      search: search,
      confirm: ({
        required title,
        required message,
        destructive = false,
      }) async => false,
    );
    addTearDown(search.dispose);
    addTearDown(session.dispose);
    voice.platform.remove(PlatformCapability.sherpaOnnx);
    mockChannel(channel, (call) async {
      switch (call.method) {
        case DartEngineMethodNames.getSettings:
          return defaultSettingsSnapshot;
        case MethodNames.systemStatus:
          return <String, Object>{};
        case DartEngineMethodNames.speechState:
        case DartEngineMethodNames.openMeeting:
          return voice.handle(call);
        case MethodNames.showRecordings:
          await emitChannelCall(history, call.method);
      }
      return null;
    });
    await tester.pumpWidget(SettingsApp(capabilities: voice.platform));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '录音');
    expect(find.textContaining('条录音，占用'), findsNothing);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 9, 7);
    final writer = MeetingStore(
      database,
      store.directory,
      onChanged: (id) => unawaited(
        emitChannelCall(channel, MethodNames.recordingsChanged, {'id': ?id}),
      ),
    );

    void save(String id, int days) {
      writer.temporary(id).writeAsBytesSync([1, 2, 3]);
      writer.save(
        id: id,
        started: DateTime(
          now.year,
          now.month,
          now.day - days,
          9,
          7,
        ).millisecondsSinceEpoch,
        duration: 92000,
        source: MeetingSource.microphone,
        options: const RecognitionOptions(
          SpeechEngine.local,
          'zh',
          SpeechDefaults.model,
        ),
        segments: const [],
        identifySpeakers: false,
        autoSummary: false,
      );
      writer.rename(id, id);
    }

    save('最早一条', 3);
    await tester.pumpAndSettle();
    expect(find.textContaining('条录音，占用'), findsOneWidget);
    expect(find.text('最早一条'), findsOneWidget);
    expect(find.text('01:32 · 我'), findsOneWidget);
    save('昨日会议', 1);
    await tester.pumpAndSettle();
    expect(find.text('01:32 · 我'), findsNWidgets(2));
    expect(
      find.text(
        dateText(DateTime(today.year, today.month, today.day - 3)).substring(5),
      ),
      findsOneWidget,
    );
    expect(find.text('昨天 09:07'), findsOneWidget);
    save('今日会议', 0);
    await tester.pumpAndSettle();
    expect(find.text('最早一条'), findsNothing);
    expect(find.textContaining('共 3 条录音，占用'), findsOneWidget);
    expect(find.text('今天 09:07'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('今日会议')).dy,
      lessThan(tester.getTopLeft(find.text('昨日会议')).dy),
    );
    writer.rename('今日会议', '新标题');
    await tester.pumpAndSettle();
    expect(find.text('今日会议'), findsNothing);
    await tester.tap(find.text('新标题'));
    await tester.pumpAndSettle();
    expect(detail?['title'], '新标题');
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(session.section, HistorySection.meetings);
    writer.delete('昨日会议');
    await tester.pumpAndSettle();
    expect(find.text('昨日会议'), findsNothing);
    expect(find.text('最早一条'), findsOneWidget);
    writer.delete();
    await tester.pumpAndSettle();
    expect(find.textContaining('条录音，占用'), findsNothing);
    expect(find.text('查看全部'), findsNothing);
    expect(find.text('打开文件夹'), findsNothing);
  });

  test('暂停和继续保留同一段录音，主动停止后详情可以立即读取已保存文件', () async {
    settings.speech.autoTranscribe = false;
    accept = true;
    await command(SpeechAction.meeting);
    final id = voice.recording.id!;
    await command(SpeechAction.pauseMeeting);
    expect(voice.recording.paused, isTrue);
    expect(detail, isNull);
    await command(SpeechAction.pauseMeeting);
    expect(voice.recording.id, id);
    expect(voice.recording.paused, isFalse);
    await command(SpeechAction.meeting);
    expect(detail?['path'], store.audio(id).path);
    expect(File(detail!['path'] as String).readAsBytesSync(), [1, 3, 5]);
    expect(store.list().single.id, id);
  });

  test('说话人区分已开启但没有模型时，录音按来源标注，不等待区分也不报错', () async {
    settings.speech.autoTranscribe = false;
    settings.speech.identifySpeakers = true;
    accept = true;
    await command(SpeechAction.meeting);
    final id = voice.recording.id!;
    await command(SpeechAction.meeting);
    final meeting = store.get(id)!;
    expect(meeting.speakersPending, isFalse);
    expect(meeting.speakerError, isNull);
  });

  test('停止时录音文件为空，提示未录到音频，不打开空白详情', () async {
    settings.speech.autoTranscribe = false;
    accept = true;
    await command(SpeechAction.meeting);
    store.temporary(voice.recording.id!).writeAsBytesSync([]);
    await expectLater(
      command(SpeechAction.meeting),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.message,
          'message',
          contains('没有录到音频'),
        ),
      ),
    );
    expect(detail, isNull);
    expect(voice.recording.active, isFalse);
    expect(store.list(), isEmpty);
    expect(store.directory.listSync(), isEmpty);
  });

  test('放弃录音不展示详情或保留文件', () async {
    settings.speech.autoTranscribe = false;
    accept = true;
    await command(SpeechAction.meeting);
    await command(SpeechAction.discardMeeting);
    expect(detail, isNull);
    expect(store.directory.listSync(), isEmpty);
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
    expect(detail, isNull);
    expect(store.list().single.duration, 1500);
  });
}
