import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/protocol/platform_capabilities.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/widgets/window/result_window.dart';
import 'package:transnap/src/history/recordings/meeting.dart';
import 'package:transnap/src/settings/general/permission_wizard_app.dart';
import 'package:transnap/src/settings/settings_app.dart';
import 'package:transnap/src/speech/caption_app.dart';
import 'package:transnap/src/speech/meeting_app.dart';

import '../support/mock_channel.dart';
import '../support/settings_pages.dart';
import '../support/window_harness.dart';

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
        MethodNames.getSettings => {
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
    await openSettingsPage(tester, '识别');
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
    expect(find.text('转写完成后自动总结'), findsOneWidget);
    expect(find.text('打开录音文件夹'), findsOneWidget);
  });
  testWidgets('录音详情跳转、说话人改名与取消、失败段重试、未配置服务时禁用总结', (tester) async {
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
  });
}
