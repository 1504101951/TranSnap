import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/constants/speech.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/history/recordings/meeting.dart';
import 'package:transnap/src/history/recordings/meeting_store.dart';
import 'package:transnap/src/platform/channel_platform_bridge.dart';
import 'package:transnap/src/speech/meeting_jobs.dart';

import '../support/mock_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late Directory folder;
  late MeetingStore store;
  const options = RecognitionOptions(SpeechEngine.system, 'en', 'system');
  const local = TranscriptSegment(
    source: SoundSource.microphone,
    start: 0,
    end: 1500,
    text: '下周发布',
  );
  const remote = TranscriptSegment(
    source: SoundSource.system,
    start: 0,
    end: 1700,
    error: '音频不可用',
  );
  final started = DateTime(2026, 12, 17, 8, 5).millisecondsSinceEpoch;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('meeting-');
    db = sqlite3.open('${folder.path}/history.sqlite');
    store = MeetingStore(db, Directory('${folder.path}/recordings'));
  });
  tearDown(() {
    db.close();
    folder.deleteSync(recursive: true);
  });

  void save(
    String id, {
    List<TranscriptSegment> segments = const [local, remote],
    int delay = 0,
  }) {
    store.temporary(id).writeAsBytesSync([1, 2, 3], flush: true);
    store.save(
      id: id,
      started: started + delay,
      duration: 2000,
      source: MeetingSource.both,
      options: options,
      segments: segments,
      identifySpeakers: false,
      autoSummary: false,
    );
  }

  test('最近录音在 0、1、2、4 条时按时间与 ID 倒序取前两条，重命名、删除和清空后更新', () {
    expect(store.recent, isEmpty);
    save('first');
    expect(store.recent.single.id, 'first');
    save('b', delay: 10);
    expect(store.recent.map((item) => item.id), ['b', 'first']);
    save('a', delay: 10);
    expect(store.recent.map((item) => item.id), ['b', 'a']);
    save('last', delay: 20);
    expect(store.recent.map((item) => item.id), ['last', 'b']);
    store.rename('b', '改名');
    expect(store.recent[1].title, '改名');
    store.delete('last');
    expect(store.recent.map((item) => item.id), ['b', 'a']);
    store.delete();
    expect(store.recent, isEmpty);
  });

  test('转写表写入中断时回滚整条录音和音频，之前的记录仍可读取', () {
    save('ok');
    db.execute("""CREATE TRIGGER write_denied BEFORE INSERT ON meeting_segments
      WHEN NEW.source='system' BEGIN SELECT RAISE(ABORT,'磁盘已满'); END""");
    expect(() => save('lost'), throwsA(isA<SqliteException>()));
    expect(store.get('lost'), isNull);
    expect(store.directory.listSync().single.uri, store.audio('ok').uri);
    expect(store.usage, (count: 1, bytes: 3));
    expect(store.get('ok')!.segments.length, 2);
  });

  test('标题和转写可检索，倒序排列，单条与全部删除同步移除音频', () {
    save('a');
    save('b', delay: 1000, segments: []);
    expect(store.list().map((r) => r.id), ['b', 'a']);
    expect(store.list().first.status, MeetingStatus.audio);
    expect(store.list('下周').single.title, '录音 2026-12-17 08:05');
    store.rename('b', '周会 Meeting');
    expect(store.list('meeting').single.title, '周会 Meeting');
    store.delete('b');
    expect(store.get('b'), isNull);
    expect(store.audio('b').existsSync(), isFalse);
    expect(store.audio('a').existsSync(), isTrue);
    store.delete();
    expect(store.directory.listSync(), isEmpty);
    expect(store.list(), isEmpty);
  });

  test('首次带标题的总结替换默认标题，列表与最近录音同步更新，重新总结只更新正文', () {
    save('a', segments: const [local]);
    store.saveSummary('a', text: '概要');
    expect(store.get('a')!.info.title, '录音 2026-12-17 08:05');
    store.requestSummary('a');
    store.saveSummary('a', title: '发布计划', text: '下周发布');
    expect(store.list('发布计划').single.id, 'a');
    expect(store.recent.single.title, '发布计划');
    final meeting = store.get('a')!;
    expect(meeting.info.title, '发布计划');
    expect(meeting.summary, '下周发布');
    expect(meeting.info.status, MeetingStatus.summarized);
    store.requestSummary('a');
    store.saveSummary('a', title: '第二次标题', text: '新版摘要');
    final updated = store.get('a')!;
    expect(updated.info.title, '发布计划');
    expect(updated.summary, '新版摘要');
  });

  test('保存总结时按当前标题判断，开始前和生成期间的手动改名均保留', () {
    save('before', segments: const [local]);
    save('during', segments: const [local]);
    store.rename('before', '项目安排');
    store.requestSummary('before');
    store.requestSummary('during');
    store.rename('during', '录音 2026-12-17 08:06');
    for (final id in ['before', 'during']) {
      store.saveSummary(id, title: '自动标题', text: '发布');
      expect(store.get(id)!.summary, '发布');
    }
    expect(store.get('before')!.info.title, '项目安排');
    expect(store.get('during')!.info.title, '录音 2026-12-17 08:06');
  });

  test('首次总结失败保留默认标题，重试写入中断时标题与处理状态一起回滚', () {
    save('a', segments: const [local]);
    store.requestSummary('a');
    store.saveSummary('a', error: '服务超时');
    final failed = store.get('a')!;
    expect(failed.info.title, '录音 2026-12-17 08:05');
    expect(failed.info.status, MeetingStatus.summaryFailed);
    expect(failed.summaryError, '服务超时');
    store.requestSummary('a');
    db.execute("""CREATE TRIGGER write_denied BEFORE INSERT ON meeting_summaries
      BEGIN SELECT RAISE(ABORT,'磁盘已满'); END""");
    expect(
      () => store.saveSummary('a', title: '发布计划', text: '已确认'),
      throwsA(isA<SqliteException>()),
    );
    final rolledBack = store.get('a')!;
    expect(rolledBack.info.title, failed.info.title);
    expect(rolledBack.summaryPending, isTrue);
    expect(rolledBack.summary, isNull);
    expect(rolledBack.summaryError, failed.summaryError);
  });

  test('单段重试与重新转写均保留已有总结，退出后只续转未完成段', () {
    save('a');
    expect(store.get('a')!.info.status, MeetingStatus.failed);
    store.saveSummary('a', text: '## 要点\n已确认');
    store.updateSegment('a', remote.completed());
    db.close();
    db = sqlite3.open('${folder.path}/history.sqlite');
    store = MeetingStore(db, store.directory);
    expect(store.unfinished, ['a']);
    final resumed = store.get('a')!;
    expect(resumed.info.progress, 50);
    expect(
      resumed.segments.where((s) => s.pending).single.source,
      remote.source,
    );
    store.updateSegment('a', remote.completed(text: '同意'));
    expect(store.get('a')!.info.status, MeetingStatus.summarized);
    expect(store.get('a')!.transcript(), '00:00 我  下周发布\n00:00 对方  同意');
    store.transcribe(
      'a',
      const RecognitionOptions(SpeechEngine.openAI, 'zh-CN', 'test'),
      [local.completed()],
      identifySpeakers: false,
      autoSummary: true,
    );
    final reset = store.get('a')!;
    expect(reset.info.status, MeetingStatus.transcribing);
    expect(reset.summaryPending, isFalse);
    expect(reset.summary, '## 要点\n已确认');
    expect(reset.options.engine, SpeechEngine.openAI);
    expect(reset.transcript(), isEmpty);
    store.updateSegment('a', local.completed(text: '更新'));
    final updated = Meeting.fromMap(store.get('a')!.toMap());
    expect(updated.summary, '## 要点\n已确认');
    expect(updated.transcript(markdown: true), '**00:00 我**  \n更新');
    expect(store.unfinished, isEmpty);
  });

  test('重启后按声道续转，失败段单独重试，再按新语言重新转写仍保留原总结', () async {
    const tail = TranscriptSegment(
      source: SoundSource.microphone,
      start: 1500,
      end: 2000,
    );
    save('resume', segments: [local, remote, tail]);
    final partial = store.list().single;
    expect(partial.status, MeetingStatus.transcribing);
    expect(partial.progress, 66);
    store.saveSummary('resume', text: '原总结');
    db.close();
    db = sqlite3.open('${folder.path}/history.sqlite');
    store = MeetingStore(db, store.directory);
    final settings = AppSettings(primaryLanguage: 'zh-CN');
    settings.speech.autoSummary = true;
    final jobs = MeetingJobs(
      store,
      {},
      () => settings,
      ChannelPlatformBridge(),
    );
    mockChannel(const MethodChannel(ChannelNames.platform), (call) async {
      final args = call.arguments as Map;
      if (call.method == MethodNames.readSpeechAudio) {
        final source = args['channel'] as int;
        final duration = (args['end'] as int) - (args['start'] as int);
        return Int16List.fromList(
          List.filled(duration * 16, (source + 1) * 1000),
        ).buffer.asUint8List();
      }
      if (call.method == MethodNames.transcribeAudio) {
        final samples = ByteData.sublistView(args['pcm'] as Uint8List);
        final voice = samples.getInt16(0, Endian.little) == 1000 ? '甲' : '乙';
        return '${args['language']} $voice ${samples.lengthInBytes ~/ 32}';
      }
      throw MissingPluginException(call.method);
    });
    expect(store.get('resume', unfinishedOnly: true)?.segments, hasLength(3));
    await jobs.run(store.unfinished.single);
    expect(store.get('resume')!.info.status, MeetingStatus.failed);
    expect(store.get('resume')!.segments.map((part) => part.text), [
      '下周发布',
      null,
      'en 甲 500',
    ]);
    await jobs.run('resume', retry: remote.key);
    expect(store.get('resume')!.segments.map((part) => part.text), [
      '下周发布',
      'en 乙 1700',
      'en 甲 500',
    ]);
    expect(store.get('resume')!.summary, '原总结');
    await jobs.run(
      'resume',
      replacement: const RecognitionOptions(
        SpeechEngine.system,
        'ja',
        'system',
      ),
    );
    final finished = store.get('resume')!;
    expect(finished.segments.map((part) => part.text), [
      'ja 甲 2000',
      'ja 乙 2000',
    ]);
    expect(finished.summary, '原总结');
    expect(finished.info.status, MeetingStatus.summarized);
    expect(store.get('resume', unfinishedOnly: true), isNull);
    expect(store.unfinished, isEmpty);
    expect(jobs.busy, isFalse);
  });

  test('区分失败保留来源，重试后对同一编号的所有段落改名，其他录音不变', () {
    const again = TranscriptSegment(
      source: SoundSource.microphone,
      start: 1500,
      end: 1800,
      text: '早上',
    );
    save(
      'a',
      segments: [
        local,
        remote.completed(text: '好的'),
        again,
      ],
    );
    save('b');
    store.requestSpeakers('a');
    store.saveSpeakers('a', {}, error: '模型文件缺失');
    expect(store.get('a')!.speakerError, '模型文件缺失');
    expect(store.get('a')!.info.people, '我 / 对方');
    store.requestSpeakers('a');
    store.saveSpeakers('a', {local: 1, remote: 2, again: 1});
    expect(store.get('a')!.info.people, '说话人 1、2');
    store.rename('a', '小张', speaker: 1);
    expect(store.get('a')!.segments.map((p) => p.person), [
      '小张',
      '说话人 2',
      '小张',
    ]);
    expect(store.get('b')!.segments.first.person, '我');
  });
}
