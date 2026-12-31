import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/preferences/glossary.dart';
import 'package:transnap/src/translation/language/foreign_terms.dart';
import 'package:transnap/src/translation/language/readings.dart';

List<String> _texts(
  String text,
  String target, {
  List<GlossaryEntry> glossary = const [],
  Readings? readings,
}) => [
  ...{
    for (final span in ForeignTerms.spans(
      text,
      target,
      glossary: glossary,
      readings: readings,
    ))
      span.text,
  },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('中文目标语言提取拉丁字母片段：相邻单词合并，网址、版本号、带点号/下划线/斜杠/@ 的词与单个字母不提取', () {
    expect(
      _texts(
        '我们在 Node.js 里用 cache hit 统计，见 https://a.com 和 v1.2 版本，A 方案。',
        'zh-CN',
      ),
      ['cache hit'],
    );
    expect(
      _texts(
        "这是 state-of-the-art 的 don't 用法，e.g. 例子，file_name、a/b、x@y.com。",
        'zh-CN',
      ),
      ['state-of-the-art', "don't"],
    );
    expect(_texts('我去bank，再去 bank（cache）', 'zh-TW'), ['bank', 'cache']);
  });

  test('拉丁字母目标语言提取中日韩文字片段，单个字不提取；其他目标语言提取拉丁字母片段', () {
    expect(_texts('We met at 北京 station, ate 饺子 with 我.', 'en'), ['北京', '饺子']);
    expect(_texts('今日は meeting です', 'ja'), ['meeting']);
  });

  test('片段带 UTF-16 起止偏移，同一片段每处出现都单独给出（盖板按偏移取位置）', () {
    expect(ForeignTerms.spans('我去bank，再去 bank', 'zh-CN'), [
      (start: 2, end: 6, text: 'bank', fixed: null),
      (start: 10, end: 14, text: 'bank', fixed: null),
    ]);
  });

  test('占位符、字段名与按字母发音的缩写保留原文，大写的普通单词照常翻译', () async {
    final readings = await Readings.shared;
    expect(
      _texts(
        '给 xxx 发 PDF、OCR、AI、APIs，字段 sessionId，点 SALE、ERROR、dashboard',
        'zh-CN',
        readings: readings,
      ),
      ['SALE', 'ERROR', 'dashboard'],
    );
    expect(_texts('调用 PDF API 和 AI agent', 'zh-CN', readings: readings), [
      'AI agent',
    ]);
  });

  test('中间没有中文的英文句子连同标点和数字作为一句，逐项列举的单词仍分别翻译', () {
    expect(_texts('请看 Please retry, then submit 3 times again. 再操作', 'zh-CN'), [
      'Please retry, then submit 3 times again',
    ]);
    expect(_texts('字段有 query, cards, taskId 三个', 'zh-CN'), ['query', 'cards']);
  });

  test('片段整体命中当前目标语言的术语时直接给出译法，译法留空或同原词时保留原文', () {
    const glossary = [
      GlossaryEntry(term: 'ai', translation: '人工智能', language: 'zh-CN'),
      GlossaryEntry(term: 'dashboard', translation: '', language: 'zh-CN'),
      GlossaryEntry(term: 'cards', translation: 'カード', language: 'ja'),
      GlossaryEntry(term: '北京', translation: 'Peking', language: 'en'),
    ];
    expect(
      ForeignTerms.spans(
        '用 AI 打开 dashboard 的 cards',
        'zh-CN',
        glossary: glossary,
      ),
      [
        (start: 2, end: 4, text: 'AI', fixed: '人工智能'),
        (start: 20, end: 25, text: 'cards', fixed: null),
      ],
    );
    expect(ForeignTerms.spans('at 北京', 'en', glossary: glossary), [
      (start: 3, end: 5, text: '北京', fixed: 'Peking'),
    ]);
  });
}
