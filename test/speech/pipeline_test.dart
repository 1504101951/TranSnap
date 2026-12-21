import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/constants/translation/text_limits.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/history/recordings/meeting.dart';
import 'package:transnap/src/history/recordings/meeting_store.dart';
import 'package:transnap/src/platform/settings_platform.dart';
import 'package:transnap/src/speech/captions.dart';
import 'package:transnap/src/speech/meeting_summary.dart';
import 'package:transnap/src/speech/meeting_jobs.dart';
import 'package:transnap/src/speech/recording_session.dart';
import 'package:transnap/src/speech/transcription.dart';
import 'package:transnap/src/translation/live/live_region_session.dart';
import 'package:transnap/src/translation/providers/provider_selection.dart';

void main() {
  const options = RecognitionOptions(
    SpeechEngine.openAI,
    'en-US',
    SpeechDefaults.model,
  );
  const mic = SoundSource.microphone;
  const remote = SoundSource.system;
  const part = TranscriptSegment(source: mic, start: 0, end: 1000);
  final clip = (segment: part, pcm: Uint8List(100));

  group('录音生命周期', () {
    late Directory folder;
    late Database database;
    late MeetingStore store;
    late RecordingSession session;

    setUp(() {
      folder = Directory.systemTemp.createTempSync('record-');
      database = sqlite3.openInMemory();
      store = MeetingStore(database, folder);
      session = RecordingSession(store);
    });
    tearDown(() {
      database.close();
      folder.deleteSync(recursive: true);
    });
    String start({bool transcribe = true}) {
      final id = session.prepare(
        source: MeetingSource.microphone,
        options: options,
        autoTranscribe: transcribe,
        identifySpeakers: false,
        autoSummary: false,
      );
      store.temporary(id).writeAsBytesSync([1, 2, 3, 4]);
      session.started(200);
      return id;
    }

    late MeetingJobs jobs;
    setUp(() {
      jobs = MeetingJobs(
        store,
        {},
        () => AppSettings(primaryLanguage: 'zh-CN'),
        _Credentials(),
      );
    });
    test('重复启动无效，暂停后可继续，正常结束先保存再补上在途的最后一句', () async {
      final id = start();
      expect(start, throwsStateError);
      session.setPaused(true);
      expect(session.phase, RecordingPhase.paused);
      session.setPaused(false);
      expect(session.phase, RecordingPhase.recording);
      final delayed = Completer<String>();
      session.add(clip, () => delayed.future);
      session.finish();
      expect(session.phase, RecordingPhase.finishing);
      final pending = session.save(1000);
      final complete = jobs.run(id, pending: pending);
      expect(store.audio(id).readAsBytesSync(), [1, 2, 3, 4]);
      expect(store.get(id)!.info.status, MeetingStatus.transcribing);
      delayed.complete('完成');
      await complete;
      expect(store.get(id)!.transcript(), '00:00 我  完成');
      expect(session.phase, RecordingPhase.idle);
    });
    test('停用自动转写时只保存单声道音频，暂停中放弃另一条也不会留下文件', () async {
      final id = start(transcribe: false);
      session.add(clip, () async => '测试');
      session.finish();
      session.save(1000);
      expect(store.get(id)!.segments, isEmpty);
      expect(store.get(id)!.info.source, MeetingSource.microphone);
      final next = start();
      session.setPaused(true);
      session.discard();
      expect(session.active, isFalse);
      expect(store.get(next), isNull);
      expect(folder.listSync().single.uri, store.audio(id).uri);
    });
    test('退出不等待在途识别，保留待办时间范围，旧结果不会改写下一次录音', () async {
      final pending = Completer<String>();
      final id = start();
      session.add(clip, () => pending.future);
      session.finish();
      session.save(1000);
      expect(store.unfinished, [id]);
      expect(store.get(id)!.segments.single.pending, isTrue);
      final next = start();
      session.add(clip, () async => '新录音');
      pending.complete('上一条');
      session.finish();
      await jobs.run(next, pending: session.save(1000));
      expect(store.get(next)!.transcript(), '00:00 我  新录音');
      expect(store.get(id)!.transcript(), isEmpty);
    });
  });

  test('按语音停顿分段、首尾静音不会产生空句，保留开始偏移和尾句', () {
    final buffer = UtteranceBuffer(mic);
    final silent = Uint8List(32000);
    final sound = Int16List.fromList(List.filled(16000, 2000)).buffer
        .asUint8List();
    expect(buffer.add(silent), isEmpty);
    expect(buffer.add(sound), isEmpty);
    final first = buffer.add(silent).single;
    expect(first.segment.start, 1000);
    expect(first.segment.end, 2600);
    expect(first.pcm.length, 51200);
    expect(buffer.add(sound), isEmpty);
    expect(buffer.finish()!.segment.start, 3000);
    expect(buffer.finish(), isNull);
  });

  test('按来源累计时间重叠，号码依首次发言排序，两路相同内部 ID 不合并', () {
    final a = part.completed(text: '我');
    const b = TranscriptSegment(source: remote, start: 0, end: 1000, text: '甲');
    const c = TranscriptSegment(
      source: remote,
      start: 1000,
      end: 1500,
      text: '乙',
    );
    final labels = alignSpeakers(
      [c, a, b],
      [
        (source: remote, start: 290, end: 690, speaker: 'x'),
        (source: mic, start: 40, end: 800, speaker: 'a'),
        (source: remote, start: 0, end: 290, speaker: 'a'),
        (source: remote, start: 700, end: 990, speaker: 'a'),
        (source: remote, start: 1000, end: 1500, speaker: 'x'),
      ],
    );
    expect([labels[b], labels[a], labels[c]], [1, 2, 3]);
  });

  test('只提取首个非空行的 TITLE:，保留正文的 Markdown 和后续同名行', () {
    const body = '## 决定\n\n- 下周发布\nTITLE: 原文示例';
    expect(parseMeetingSummary('TITLE:  发布安排  \n\n$body'), (
      title: '发布安排',
      text: body,
    ));
    expect(parseMeetingSummary(' \r\n\t\r\nTITLE:周会\r\n\r\n$body'), (
      title: '周会',
      text: body,
    ));
    expect(parseMeetingSummary(body), (title: null, text: body));
    expect(parseMeetingSummary('TITLE:   \n\n$body'), (
      title: null,
      text: body,
    ));
  });

  test('只有标题或空白时报告总结不完整', () {
    for (final output in ['TITLE: 周会\n\n', 'TITLE:', ' \r\n']) {
      expect(
        () => parseMeetingSummary(output),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            '服务未返回完整总结。',
          ),
        ),
      );
    }
  });

  test('超长转写按整行优先切分，单行超限保留扩展字和组合字符，合并保序', () async {
    const value = '第一行\n1234567𠀀e\u0301超长行\n末尾';
    final sections = summarySections(value, limit: 8);
    expect(sections.first, '第一行\n');
    expect(summarySections('一\n二\n3456789\n末行', limit: 4), [
      '一\n二\n',
      '3456',
      '789\n',
      '末行',
    ]);
    expect(summarySections('abcd𠀀e\u0301fg', limit: 4), [
      'abcd',
      '𠀀e\u0301',
      'fg',
    ]);
    expect(summarySections('abc👩‍💻de', limit: 5), ['abc', '👩‍💻', 'de']);
    expect(() => summarySections('e\u0301', limit: 1), throwsFormatException);
    expect(sections.join(), value);
    expect(sections.every((s) => s.length <= 8), isTrue);
    expect(sections.any((s) => s.contains('𠀀e\u0301')), isTrue);
    expect(
      await summarizeMeeting(
        '地点杭州\n时间周二\n负责人李',
        (text, {required merge, required finalPass}) async =>
            merge ? '结果$text' : text.substring(0, 1),
        limit: 8,
      ),
      (title: null, text: '结果地\n\n时\n\n负'),
    );
    await expectLater(
      summarizeMeeting(
        value,
        (text, {required merge, required finalPass}) async => text,
        limit: 8,
      ),
      throwsFormatException,
    );
  });

  group('本地 HTTP 夹具', () {
    late HttpServer server;
    late AppSettings settings;
    late _Credentials credentials;
    String Function(String prompt, String text, String language)? summaryReply;
    setUp(() async {
      summaryReply = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final service = ServiceConfig(
        id: 'local',
        kind: 'openai',
        name: 'local',
        baseUrl: 'http://127.0.0.1:${server.port}/v1/',
        model: 'test',
      );
      settings = AppSettings(
        primaryLanguage: 'zh-CN',
        secondaryLanguage: 'en',
        defaultServiceId: 'local',
        services: [service],
      );
      credentials = _Credentials();
      server.listen((request) async {
        final bytes = await request.fold(
          <int>[],
          (list, chunk) => list..addAll(chunk),
        );
        if (request.uri.path == '/v1/audio/transcriptions') {
          final body = latin1.decode(bytes);
          final start = body.indexOf('RIFF');
          final audio = ByteData.sublistView(Uint8List.fromList(bytes), start);
          final valid =
              body.contains('name="languages[]"\r\n\r\nen\r\n') &&
              body.contains(
                'name="model"\r\n\r\n${SpeechDefaults.model}\r\n',
              ) &&
              audio.getUint32(24, Endian.little) == 16000 &&
              audio.getUint32(40, Endian.little) == 100 &&
              request.headers.value('Authorization') == 'Bearer fixture';
          request.response.write(
            jsonEncode({'text': valid ? 'hello' : 'invalid'}),
          );
        } else {
          final json = jsonDecode(utf8.decode(bytes)) as Map;
          final messages = json['messages'] as List;
          final prompt = messages.first['content'] as String;
          final content = jsonDecode(messages.last['content'] as String) as Map;
          final input = content['text'] ?? content['paragraphs'];
          if (input.toString().contains('fail')) {
            request.response.statusCode = 403;
          } else {
            final output = summaryReply != null
                ? summaryReply!(
                    prompt,
                    input as String,
                    content['target_language'] as String,
                  )
                : content['target_language'] == 'en'
                ? '[1] Chinese'
                : '[1] 你好';
            request.response.headers.contentType = ContentType(
              'text',
              'event-stream',
            );
            request.response.add(
              utf8.encode(
                'data: ${jsonEncode({
                  'choices': [
                    {
                      'index': 0,
                      'delta': {'content': output},
                      'finish_reason': 'stop',
                    },
                  ],
                })}\n\ndata: [DONE]\n\n',
              ),
            );
          }
        }
        await request.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
    });

    test('复用 OpenAI 地址与凭据，将单声道 PCM 按 WAV 提交并取得定稿', () async {
      final service = OpenAITranscriber(
        settings.transcriptionService!,
        credentials.readCredentials,
      );
      expect(await service.transcribe(clip.pcm, options), 'hello');
    });

    test('单次总结在自定义提示词后要求标题，按主要语言保存标题与 Markdown 正文', () async {
      const custom = '保留会议决定和待办。';
      settings.speech.summaryPrompt = custom;
      final stored = settings.speech.toMap();
      final prompts = <String>[];
      summaryReply = (prompt, text, language) {
        prompts.add(prompt);
        return 'TITLE: 明日安排\n\n## 要点\n$language';
      };
      final folder = Directory.systemTemp.createTempSync('summary-');
      final database = sqlite3.openInMemory();
      addTearDown(() {
        database.close();
        folder.deleteSync(recursive: true);
      });
      final store = MeetingStore(database, folder);
      store.temporary('a').writeAsBytesSync([1]);
      store.save(
        id: 'a',
        started: 1000,
        duration: 1000,
        source: MeetingSource.microphone,
        options: options,
        segments: [part.completed(text: '明天开会')],
        identifySpeakers: false,
        autoSummary: true,
      );
      final jobs = MeetingJobs(store, {}, () => settings, credentials);
      await jobs.run('a');
      final meeting = store.get('a')!;
      expect(meeting.info.title, '明日安排');
      expect(meeting.summary, '## 要点\nzh-CN');
      expect(prompts.single, startsWith(custom));
      expect(prompts.single, endsWith(SpeechDefaults.summaryTitlePrompt));
      expect(settings.speech.toMap(), stored);

      summaryReply = (prompt, text, language) => 'TITLE: 未完成';
      await jobs.run('a', summary: true);
      final failed = store.get('a')!;
      expect(failed.info.title, '明日安排');
      expect(failed.summary, meeting.summary);
      expect(failed.summaryError, '服务未返回完整总结。');
    });

    test('超长转写经过分段和中间合并后仅最终请求要求标题，多余标题不进入下一轮', () async {
      const limit = TextLimits.translationInput;
      const half = limit ~/ 2 + 1;
      final requests = <({String prompt, String input})>[];
      summaryReply = (prompt, text, language) {
        final input = text.trim();
        requests.add((prompt: prompt, input: input));
        if (input.length == limit) return 'TITLE: 分段\n\n${input[0] * half}';
        if (input.length == half) return 'TITLE: 合并\n\n${input[0]}段';
        return 'TITLE: 周会\n\n## 要点\n$text';
      };
      final result = await generateMeetingSummary(
        '甲' * limit + '乙' * limit,
        settings,
        credentials.readCredentials,
        () => true,
      );
      expect(requests.map((r) => r.input.length), [
        limit,
        limit,
        half,
        half,
        '甲段\n\n乙段'.length,
      ]);
      expect(requests.any((r) => r.input.contains('TITLE:')), isFalse);
      expect(
        requests.where((r) => r.prompt.contains('TITLE:')).single,
        requests.last,
      );
      expect(requests.last.input, '甲段\n\n乙段');
      expect(result, (title: '周会', text: '## 要点\n甲段\n\n乙段'));
    });

    test('双语字幕按主次语言双向翻译，下一句未定稿时上一句保留迟到的译文', () async {
      final captions = CaptionSession(
        LiveRegionSession(
          providerFor: (settings) => providerForSettings(settings, credentials),
          detectLanguage: (text) async => text.contains('中文') ? 'zh-CN' : 'en',
          clock: SystemLiveRegionClock(),
        ),
        () {},
      )..start(settings);
      final translating = captions.accept('中文', finalized: true);
      await captions.accept('he', finalized: false);
      await translating;
      await captions.accept('hel', finalized: false);
      expect(captions.original, 'hel');
      expect(captions.translation, isEmpty);
      expect(captions.view['previous'], {
        'original': '中文',
        'translation': 'Chinese',
      });
      await captions.accept('hello', finalized: true);
      expect(captions.original, 'hello');
      expect(captions.translation, '你好');
      expect(captions.transcript, '中文\nChinese\n\nhello\n你好');
      captions.close();
    });

    test('切换来源后译文归入原句，暂停时仅定稿已显示的原文，关闭后不回填', () async {
      final waiting = Completer<void>();
      final release = Completer<void>();
      final captions = CaptionSession(
        LiveRegionSession(
          providerFor: (settings) => providerForSettings(settings, credentials),
          detectLanguage: (text) async {
            if (!waiting.isCompleted) {
              waiting.complete();
              await release.future;
            }
            return text.contains('中文') ? 'zh-CN' : 'en';
          },
          clock: SystemLiveRegionClock(),
        ),
        () {},
      )..start(settings);
      final oldSource = captions.accept('hello', finalized: true);
      await waiting.future;
      captions.clearLine();
      await captions.accept('中文临时结果', finalized: false);
      release.complete();
      await oldSource;
      expect(captions.original, '中文临时结果');
      expect(captions.translation, isEmpty);
      expect(captions.transcript, 'hello\n你好');
      captions.paused = true;
      await captions.accept('跳过', finalized: true);
      expect(captions.original, '中文临时结果');
      expect(captions.translation, 'Chinese');
      expect(captions.transcript, 'hello\n你好\n\n中文临时结果\nChinese');
      captions.paused = false;
      final late = captions.accept('中文', finalized: true);
      captions.close();
      await late;
      expect(captions.transcript, isEmpty);
      expect(captions.original, isEmpty);
      expect(captions.translation, isEmpty);
    });

    test('连续定稿时优先补上屏幕当前句的译文，历史仍按原句顺序补全', () async {
      final started = Completer<void>();
      final first = Completer<void>();
      final previous = Completer<void>();
      final held = Completer<void>();
      final captions = CaptionSession(
        LiveRegionSession(
          providerFor: (settings) => providerForSettings(settings, credentials),
          detectLanguage: (text) async {
            if (text == 'start') {
              if (!started.isCompleted) started.complete();
              await first.future;
            }
            if (text == 'previous') {
              if (!held.isCompleted) held.complete();
              await previous.future;
            }
            return text == '中文' ? 'zh-CN' : 'en';
          },
          clock: SystemLiveRegionClock(),
        ),
        () {},
      )..start(settings);
      final initial = captions.accept('start', finalized: true);
      await started.future;
      final missed = captions.accept('previous', finalized: true);
      final latest = captions.accept('中文', finalized: true);
      first.complete();
      await Future.any([latest, held.future]);
      try {
        expect(captions.original, '中文');
        expect(captions.translation, 'Chinese');
      } finally {
        previous.complete();
        await Future.wait([initial, missed, latest]);
      }
      expect(captions.transcript, 'start\n你好\n\nprevious\n你好\n\n中文\nChinese');
      expect(captions.translation, 'Chinese');
      captions.close();
    });

    test('关闭字幕后立即重新开启，旧会话积压的定稿和迟到结果不串入新会话', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final captions = CaptionSession(
        LiveRegionSession(
          providerFor: (settings) => providerForSettings(settings, credentials),
          detectLanguage: (text) async {
            if (text == 'old') {
              if (!started.isCompleted) started.complete();
              await release.future;
            }
            return text == '中文' ? 'zh-CN' : 'en';
          },
          clock: SystemLiveRegionClock(),
        ),
        () {},
      )..start(settings);
      final first = captions.accept('old', finalized: true);
      await started.future;
      final pending = captions.accept('queued', finalized: true);
      captions.close();
      captions.start(settings);
      final current = captions.accept('中文', finalized: true);
      release.complete();
      await Future.wait([first, pending, current]);
      expect(captions.transcript, '中文\nChinese');
      expect(captions.original, '中文');
      expect(captions.translation, 'Chinese');
      expect(captions.failure, isNull);
      captions.close();
    });

    test('字幕未配置次要语言时，简繁中文默认译英，其他语言默认译中并跟随设置变更', () async {
      settings.primaryLanguage = 'zh-TW';
      settings.secondaryLanguage = null;
      final captions = CaptionSession(
        LiveRegionSession(
          providerFor: (settings) => providerForSettings(settings, credentials),
          detectLanguage: (_) async => settings.primaryLanguage,
          clock: SystemLiveRegionClock(),
        ),
        () {},
      )..start(settings);
      await captions.accept('繁體中文', finalized: true);
      expect(captions.translation, 'Chinese');
      expect(settings.secondaryLanguage, isNull);
      for (final primary in ['en', 'ja']) {
        settings.primaryLanguage = primary;
        settings.secondaryLanguage = '';
        captions.noteSettings(settings);
        await captions.accept(
          primary == 'ja' ? 'こんにちは' : 'hello',
          finalized: true,
        );
        expect(captions.translation, '你好');
        expect(settings.secondaryLanguage, isEmpty);
      }
      settings.secondaryLanguage = 'en';
      captions.noteSettings(settings);
      await captions.accept('別の文', finalized: true);
      expect(captions.translation, 'Chinese');
      captions.close();
    });

    test('字幕只翻译定稿，中文缺省目标为英语，失败可查看原因，关闭即清空', () async {
      settings.secondaryLanguage = null;
      final captions = CaptionSession(
        LiveRegionSession(
          providerFor: (settings) => providerForSettings(settings, credentials),
          detectLanguage: (text) async => text.contains('中文') ? 'zh-CN' : 'en',
          clock: SystemLiveRegionClock(),
        ),
        () {},
      )..start(settings);
      await captions.accept('hel', finalized: false);
      expect(captions.original, 'hel');
      expect(captions.translation, isEmpty);
      expect(captions.transcript, isEmpty);
      await captions.accept('hello', finalized: true);
      expect(captions.transcript, 'hello\n你好');
      await captions.accept('中文', finalized: true);
      expect(captions.translation, 'Chinese');
      expect(captions.transcript, 'hello\n你好\n\n中文\nChinese');
      await captions.accept('fail', finalized: true);
      expect(captions.original, 'fail');
      expect(captions.translation, isEmpty);
      expect(captions.failure, isNotEmpty);
      captions.close();
      expect(captions.original, isEmpty);
      expect(captions.transcript, isEmpty);
    });
  });
}

class _Credentials implements SettingsPlatform {
  @override
  Future<Map<String, String>> readCredentials(String id) async => {
    'apiKey': 'fixture',
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
