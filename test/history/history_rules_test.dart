import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/history.dart';
import 'package:transnap/src/history/history_rules.dart';
import 'package:transnap/src/history/translation/translation_history.dart';

TranslationRecord record(int id, DateTime completedAt) => TranslationRecord(
  id: id,
  sourceText: 'source $id',
  translatedText: 'target $id',
  detectedLanguage: 'en',
  targetLanguage: 'zh-Hans',
  providerId: 'provider',
  completedAt: completedAt.millisecondsSinceEpoch,
);

void main() {
  test('分页参数把结束日期扩到次日零点，并以上一页最后一条为游标', () {
    final last = record(7, DateTime(2026, 5, 1, 9));
    expect(
      HistoryRules.pageArguments(
        query: 'hello',
        source: 'Safari',
        from: DateTime(2026, 4, 1),
        to: DateTime(2026, 4, 30),
        after: last,
      ),
      {
        'query': 'hello',
        'source': 'Safari',
        'from': DateTime(2026, 4, 1).millisecondsSinceEpoch,
        'to': DateTime(2026, 5, 1).millisecondsSinceEpoch,
        'before': {'completedAt': last.completedAt, 'id': 7},
      },
    );
    expect(
      HistoryRules.pageArguments(
        query: '',
        source: '',
        from: null,
        to: null,
        after: null,
      ).keys,
      ['query', 'source'],
    );
  });

  test('不足一页时视为已到末尾，恰好满页时继续加载', () {
    expect(HistoryRules.isLastPage(translationHistoryPageSize - 1), isTrue);
    expect(HistoryRules.isLastPage(translationHistoryPageSize), isFalse);
  });

  test('只含空白的搜索不算筛选条件；来源菜单保留已选但不在列表中的来源', () {
    expect(
      HistoryRules.hasActiveFilters(
        query: '  ',
        source: '',
        from: null,
        to: null,
      ),
      isFalse,
    );
    expect(HistoryRules.sourceOptions(['Safari'], 'Notes'), {
      'Safari',
      'Notes',
    });
    expect(HistoryRules.toggledSource('Safari', 'Safari'), '');
  });

  test('按自然日连续分组，今天与昨天使用相对标签', () {
    final now = DateTime(2026, 5, 3, 12);
    final groups = HistoryRules.groupByDate([
      record(1, DateTime(2026, 5, 3, 10)),
      record(2, DateTime(2026, 5, 3, 0)),
      record(3, DateTime(2026, 5, 2, 23, 59)),
      record(4, DateTime(2026, 4, 30)),
    ], now);
    expect(groups.map((group) => group.label), ['今天', '昨天', '2026-04-30']);
    expect(groups.first.records.map((item) => item.id), [1, 2]);
  });

  test('日期选择范围：结束日期不早于起始日期，今天越界时初始日期贴到边界', () {
    final range = HistoryRules.pickerRange(
      start: false,
      from: DateTime(2030, 1, 1),
      to: null,
      today: DateTime(2026, 5, 3),
    );
    expect(range.first, DateTime(2030, 1, 1));
    expect(range.initial, DateTime(2030, 1, 1));
    final chosen = HistoryRules.pickerRange(
      start: true,
      from: DateTime(2026, 1, 2),
      to: DateTime(2026, 2, 1),
      today: DateTime(2026, 5, 3),
    );
    expect(chosen.last, DateTime(2026, 2, 1));
    expect(chosen.initial, DateTime(2026, 1, 2));
  });
}
