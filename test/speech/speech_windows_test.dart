import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/widgets/window/result_window.dart';
import 'package:transnap/src/history/recordings/meeting.dart';
import 'package:transnap/src/settings/general/permission_wizard_app.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/speech/caption_app.dart';
import 'package:transnap/src/speech/captions.dart';
import 'package:transnap/src/translation/engine/translation_types.dart';
import 'package:transnap/src/translation/live/live_region_session.dart';
import 'package:transnap/src/speech/meeting_app.dart';

import '../support/line_icons.dart';
import '../support/mock_channel.dart';
import '../support/settings_pages.dart';
import '../support/window_harness.dart';

class _SubtitleProvider implements BatchTranslationProvider {
  @override
  String get id => 'captions';
  @override
  bool get allowsParallelBatches => false;
  @override
  bool get usesSlidingContext => false;
  @override
  Stream<TranslationEvent> translate(TranslationRequest request) =>
      throw UnimplementedError();
  @override
  Stream<BatchTranslationEvent> translateBatch(
    BatchTranslationRequest request, {
    required HttpClient client,
  }) => Stream.fromIterable([
    BatchItemUpdate(0, '译${request.texts.single}'),
    const BatchCompleted(),
  ]);
}

CaptionSession _captions(void Function() publish) {
  final session = CaptionSession(
    LiveRegionSession(
      providerFor: (_) => _SubtitleProvider(),
      detectLanguage: (_) async => 'en',
      clock: SystemLiveRegionClock(),
    ),
    publish,
  )..start(AppSettings(primaryLanguage: 'zh-CN'));
  addTearDown(session.close);
  return session;
}

void main() {
  const channel = MethodChannel(ChannelNames.settings);
  const inputs = {
    'original': 'Hello',
    'translation': '你好',
    'mode': 'bilingual',
    'paused': false,
  };
  const windows = {PlatformCapability.speech, PlatformCapability.sherpaOnnx};
  const speech = {
    'languages': <String, String>{},
    'openAI': false,
    'summary': false,
    'models': {
      'local': {
        'installed': false,
        'total': 165000000,
        'engine': 'sherpa-onnx',
      },
      'diarization': {
        'installed': true,
        'total': 34000000,
        'engine': 'sherpa-onnx',
      },
    },
  };
  testWidgets('连续未定稿 4.9 秒不切、5 秒定稿翻译，改写前缀不回退，连续切句和自然定稿按顺序复制', (tester) async {
    final captions = _captions(() {});
    await captions.accept('he', finalized: false);
    final stale = captions.view['draft'] as int;
    await tester.pump(const Duration(milliseconds: 4900));
    await captions.accept('hello', finalized: false);
    await captions.cut(stale);
    expect(captions.transcript, isEmpty);
    expect(captions.original, 'hello');
    await tester.pump(const Duration(milliseconds: 100));
    expect(captions.transcript, 'hello\n译hello');
    await captions.accept('hello', finalized: false);
    expect(captions.view['previous'], isNull);
    await captions.accept('hallo world', finalized: false);
    expect(captions.original, 'world');
    expect(captions.view['previous'], {
      'original': 'hello',
      'translation': '译hello',
    });
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('Hallo World again', finalized: false);
    expect(captions.original, 'again');
    expect(captions.view['previous'], {
      'original': 'world',
      'translation': '译world',
    });
    await captions.accept('Hallo World again!', finalized: true);
    expect(
      captions.transcript,
      'hello\n译hello\n\nworld\n译world\n\nagain!\n译again!',
    );
    await captions.accept('new', finalized: true);
    expect(captions.original, 'new');
  });

  testWidgets('逐字增长的未定稿每 5 秒切句，逗号增删后立即显示后续字，整段定稿无缺字或重复', (tester) async {
    final captions = _captions(() {});
    for (final prefix in ['显', '显示', '显示方', '显示方式', '显示方式 ，因', '显示方式 ，因为']) {
      await captions.accept(prefix, finalized: false);
      expect(captions.original, prefix);
      await tester.pump(const Duration(milliseconds: 800));
    }
    expect(captions.transcript, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    await captions.accept('显示方式因为今', finalized: false);
    expect(captions.original, '今');
    await captions.accept('显示方式，因为今天', finalized: false);
    expect(captions.original, '今天');
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('显示方式因为今天 ，我', finalized: false);
    expect(captions.original, '我');
    await captions.accept('显示方式因为今天我们来讨论。', finalized: true);
    expect(captions.original, '我们来讨论。');
    expect(
      captions.transcript.split('\n\n').map((line) => line.split('\n').first),
      ['显示方式 ，因为', '今天', '我们来讨论。'],
    );
  });

  testWidgets('first 改为 1st 不重切，词内撇号属于同一单元，尾部只有标点不成句', (tester) async {
    final captions = _captions(() {});
    await captions.accept('first', finalized: false);
    await tester.pump(const Duration(seconds: 5));
    await captions.accept("1st don't", finalized: false);
    expect(captions.original, "don't");
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('1st don’t stop!', finalized: false);
    expect(captions.original, 'stop!');
    await captions.accept('1st dont stop!', finalized: false);
    expect(captions.original, 'stop!');
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('1st don’t stop ， 。', finalized: false);
    expect(captions.view['draft'], isNull);
    await captions.accept('1st don’t stop.', finalized: true);
    expect(
      captions.transcript,
      "first\n译first\n\ndon't\n译don't\n\nstop!\n译stop!",
    );
    await captions.accept('。', finalized: true);
    expect(captions.original, 'stop!');
    await captions.accept('next', finalized: true);
    expect(captions.original, 'next');
  });

  testWidgets('汉字和假名逐字计数，与相邻字母数字分开，短暂回退不改变断点', (tester) async {
    final captions = _captions(() {});
    await captions.accept('𠮷あアtest42', finalized: false);
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('𠮷あ', finalized: false);
    expect(captions.view['draft'], isNull);
    await captions.accept('𠮷あアA，次', finalized: false);
    expect(captions.original, '次');
    await captions.accept('𠮷あアA。', finalized: false);
    expect(captions.view['draft'], isNull);
    await captions.accept('𠮷あアA次へ', finalized: true);
    expect(captions.original, '次へ');
    await captions.accept('あいカキ', finalized: false);
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('あいカキクけ', finalized: true);
    expect(captions.original, 'クけ');
  });

  testWidgets('暂停中定稿只翻译暂停前的末句，继续后新段从第一个词开始', (tester) async {
    final captions = _captions(() {});
    await captions.accept('one two three four', finalized: false);
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('one two three four five', finalized: false);
    expect(captions.original, 'five');
    captions.paused = true;
    await captions.accept('one two three four five six', finalized: false);
    await tester.pump(const Duration(seconds: 10));
    expect(captions.original, 'five');
    expect(captions.transcript, 'one two three four\n译one two three four');
    await captions.accept('one two three four five six!', finalized: true);
    expect(captions.paused, isTrue);
    expect(captions.translation, '译five');
    await captions.accept('ignored', finalized: true);
    captions.paused = false;
    await captions.accept('alpha beta gamma delta epsilon', finalized: true);
    expect(
      captions.transcript,
      'one two three four\n译one two three four\n\nfive\n译five\n\n'
      'alpha beta gamma delta epsilon\n译alpha beta gamma delta epsilon',
    );
  });

  testWidgets('暂停时没有草稿，收到定稿只清零断点，不追加字幕', (tester) async {
    final captions = _captions(() {});
    await captions.accept('one two', finalized: false);
    await tester.pump(const Duration(seconds: 5));
    captions.paused = true;
    await captions.accept('one two three', finalized: true);
    captions.paused = false;
    await captions.accept('new line', finalized: true);
    expect(captions.transcript, 'one two\n译one two\n\nnew line\n译new line');
  });

  testWidgets('暂停期间未定稿不切句，继续后重新计时，关闭后不带入新会话', (tester) async {
    final captions = _captions(() {});
    await captions.accept('first', finalized: true);
    await captions.accept('👩‍💻hello', finalized: false);
    await tester.pump(const Duration(seconds: 4));
    captions.paused = true;
    await captions.accept('ignored', finalized: false);
    await tester.pump(const Duration(seconds: 10));
    expect(captions.transcript, 'first\n译first');
    captions.paused = false;
    await tester.pump(const Duration(seconds: 5));
    await captions.accept('🧑hello next', finalized: false);
    expect(captions.original, 'next');
    expect(captions.transcript, 'first\n译first\n\n👩‍💻hello\n译👩‍💻hello');
    captions.close();
    await tester.pump(const Duration(seconds: 5));
    expect(captions.transcript, isEmpty);
    expect(captions.view['previous'], isNull);
    captions.start(AppSettings(primaryLanguage: 'zh-CN'));
    await captions.accept('next', finalized: true);
    expect(captions.transcript, 'next\n译next');
  });

  testWidgets('按原文实际排版宽度强制切句，切出的前缀不重复，两句上移 350ms 且仅当前句有控件', (tester) async {
    late CaptionSession captions;
    captions = _captions(() {
      emitChannelCall(channel, MethodNames.publishCaption, captions.view);
    });
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.positionCaption:
          return 480.0;
        case DartEngineMethodNames.captionView:
          return captions.view;
        case DartEngineMethodNames.captionOverflow:
          await captions.cut((call.arguments as Map)['draft'] as int);
      }
      return null;
    });
    await tester.pumpWidget(const CaptionApp());
    await tester.pumpAndSettle();
    await captions.accept('short', finalized: false);
    await tester.pumpAndSettle();
    expect(captions.transcript, isEmpty);
    final long = 'wide' * 32;
    await captions.accept(long, finalized: false);
    await tester.pumpAndSettle();
    expect(captions.transcript, '$long\n译$long');
    final y = tester.getTopLeft(find.text(long)).dy;
    await captions.accept('$long second', finalized: false);
    await tester.pump();
    expect(tester.getTopLeft(find.text(long)).dy, closeTo(y, 0.01));
    await tester.pump(const Duration(milliseconds: 175));
    final mid = tester.getTopLeft(find.text(long)).dy;
    final incoming = tester.getTopLeft(find.text('second')).dy;
    await tester.pump(const Duration(milliseconds: 175));
    final end = tester.getTopLeft(find.text(long)).dy;
    expect(mid, lessThan(y));
    expect(end, lessThan(mid));
    expect(tester.getTopLeft(find.text('second')).dy, lessThan(incoming));
    Finder block(String text) => find
        .ancestor(of: find.text(text), matching: find.byType(Container))
        .first;
    expect(
      tester.getBottomLeft(block('译$long')).dy + 6,
      closeTo(tester.getTopLeft(block('second')).dy, 0.01),
    );
    expect(
      find.ancestor(
        of: find.text(long),
        matching: find.byWidgetPredicate(
          (w) => w is Opacity && w.opacity == 0.45,
        ),
      ),
      findsOneWidget,
    );
    await captions.accept('$long second', finalized: true);
    await tester.pumpAndSettle();
    expect(find.text('译second'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.text('译second')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('调整'), findsOneWidget);
    expect(
      tester.getCenter(findLineIcon(LucideIcons.slidersHorizontal)).dy,
      closeTo(tester.getCenter(find.text('译second')).dy, 0.01),
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await captions.accept('third', finalized: false);
    await tester.pump();
    expect(find.text(long), findsNothing);
    expect(find.text('second'), findsOneWidget);
    expect(find.text('third').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('麦克风单独授权即可完成，不申请屏幕与辅助功能权限', (tester) async {
    var granted = false;
    mockChannel(channel, (call) async {
      if (call.method == MethodNames.permissionWizardStatus) {
        return {
          'speechPermissions': ['microphone'],
          'microphone': granted,
        };
      }
      if (call.method == MethodNames.requestMicrophoneAccess) granted = true;
      return null;
    });
    await tester.pumpWidget(const PermissionWizardApp());
    await tester.pumpAndSettle();
    expect(find.text('申请录屏权限'), findsNothing);
    expect(find.text('授权辅助功能'), findsNothing);
    final done = find.widgetWithText(FilledButton, '完成');
    expect(tester.widget<FilledButton>(done).onPressed, isNull);
    await tester.tap(find.text('申请麦克风权限'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(done).onPressed, isNotNull);
  });
  testWidgets('双语字幕、仅原文、只看译文时的未定稿和缺模型提示可切换', (tester) async {
    mockChannel(
      channel,
      (call) async => switch (call.method) {
        DartEngineMethodNames.captionView => inputs,
        MethodNames.positionCaption => 480.0,
        _ => null,
      },
    );
    await tester.pumpWidget(const CaptionApp());
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.text('你好')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('调整'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 999));
    expect(find.bySemanticsLabel('调整'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('调整'), findsNothing);
    await emitChannelCall(channel, MethodNames.publishCaption, {
      ...inputs,
      'mode': 'original',
    });
    await tester.pump();
    expect(find.text('你好'), findsNothing);
    final pending = '未定稿内容' * 90;
    await emitChannelCall(channel, MethodNames.publishCaption, {
      ...inputs,
      'mode': 'translated',
      'translation': '',
      'original': pending,
    });
    await tester.pump();
    expect(tester.getSize(find.text(pending)).width, lessThanOrEqualTo(480));
    await emitChannelCall(channel, MethodNames.publishCaption, {
      ...inputs,
      'error': SpeechDefaults.needsModel,
      'needsModel': true,
    });
    await tester.pump();
    expect(find.text('打开设置'), findsOneWidget);
    expect(find.text(SpeechDefaults.needsModel), findsOneWidget);
  });
  testWidgets('本地识别显示下载额，禁用未配置的转录服务，并按已安装状态刷新', (tester) async {
    setTestWindowSize(tester, const Size(960, 900));
    mockChannel(
      channel,
      (call) async => switch (call.method) {
        DartEngineMethodNames.getSettings => {
          ...defaultSettingsSnapshot,
          PreferenceKeys.speechEngine: 'local',
        },
        MethodNames.systemStatus => <String, Object>{},
        DartEngineMethodNames.speechState => speech,
        _ => null,
      },
    );
    await tester.pumpWidget(const SettingsApp(capabilities: windows));
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '识别与字幕');
    expect(find.text(SpeechDefaults.needsModel), findsOneWidget);
    await tester.tap(find.text('本机语音识别'));
    await tester.pumpAndSettle();
    expect(find.text('SenseVoice · 中英日韩粤'), findsOneWidget);
    expect(find.text('下载 约 165 MB'), findsOneWidget);
    expect(find.text('从文件夹导入…'), findsOneWidget);
    expect(find.text('在浏览器中下载'), findsOneWidget);
    expect(find.text(SpeechDefaults.noOpenAI), findsOneWidget);
    await tester.tap(find.text('OpenAI 转录'));
    await tester.pumpAndSettle();
    expect(find.text('转录模型'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await emitChannelCall(channel, MethodNames.publishSpeechState, {
      ...speech,
      'models': {
        'local': {
          'installed': true,
          'total': 165000000,
          'engine': 'sherpa-onnx',
        },
      },
    });
    await tester.pumpAndSettle();
    expect(find.text(SpeechDefaults.needsModel), findsNothing);
    await tester.tap(find.text('本机语音识别'));
    await tester.pumpAndSettle();
    expect(find.text('从文件夹导入…'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await openSettingsPage(tester, '录音');
    expect(find.text('还没有 AI 模型服务，录音只会转成文字'), findsOneWidget);
    expect(find.text('添加服务'), findsOneWidget);
    expect(find.text('查看全部'), findsNothing);
  });
  testWidgets('录音详情跳转、说话人改名与取消、失败段重试、未配置服务时禁用总结，确认后才删除', (tester) async {
    setTestWindowSize(tester, const Size(600, 400));
    const info = MeetingInfo(
      id: 'x',
      title: '星期一',
      started: 0,
      duration: 72000,
      source: MeetingSource.microphone,
      people: '我',
      status: MeetingStatus.failed,
      progress: 50,
    );
    const options = RecognitionOptions(
      SpeechEngine.local,
      'zh',
      SpeechDefaults.model,
    );
    var speaker = '我';
    var failed = true;
    var position = 0;
    final removed = <Object?>[];
    mockChannel(channel, (call) async {
      switch (call.method) {
        case MethodNames.meetingInfo:
          return 'x';
        case DartEngineMethodNames.meetingView:
          final item = Meeting(
            info: info,
            options: options,
            path: 'sample.m4a',
            segments: [
              TranscriptSegment(
                source: SoundSource.microphone,
                start: 5000,
                end: 7000,
                text: '上午好',
                name: speaker,
              ),
              TranscriptSegment(
                source: SoundSource.microphone,
                start: 9000,
                end: 12000,
                name: speaker,
                text: failed ? null : '会议开始',
                error: failed ? '未能转写' : null,
              ),
            ],
            speakersPending: false,
            summaryPending: false,
          );
          return {
            ...item.toMap(),
            'recognition': options.toMap(),
            'speech': speech,
          };
        case MethodNames.meetingPlayback:
          position = (call.arguments as Map)['position'] as int? ?? position;
          return {'position': position, 'playing': false};
        case DartEngineMethodNames.meetingEdit:
          speaker = (call.arguments as Map)['name'] as String;
        case DartEngineMethodNames.retryTranscript:
          failed = false;
        case DartEngineMethodNames.removeMeetings:
          removed.add((call.arguments as Map)['id']);
      }
      return null;
    });
    await tester.pumpWidget(const MeetingApp(capabilities: windows));
    await tester.pumpAndSettle();
    expect(find.text('我'), findsNWidgets(2));
    await tester.tap(find.text('上午好'));
    await tester.pumpAndSettle();
    expect(find.text('00:05'), findsNWidgets(2));
    await tester.tap(find.text('我').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '不保存');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('我'), findsNWidgets(2));
    await tester.tap(find.text('我').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '老王');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('老王'), findsNWidgets(2));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('会议开始'), findsOneWidget);
    final summary = tester.widget<ResultTextButton>(
      find.byWidgetPredicate(
        (widget) => widget is ResultTextButton && widget.label == '总结',
      ),
    );
    expect(summary.onPressed, isNull);
    expect(summary.tooltip, SpeechDefaults.noModel);
    await tester.tap(find.text('总结').first);
    await tester.pumpAndSettle();
    expect(find.text('还没有总结'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('将删除「星期一」的音频、转写和总结，无法撤销。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(removed, ['x']);
  });
}
