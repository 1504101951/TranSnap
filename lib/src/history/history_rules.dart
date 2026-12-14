import '../common/constants/history.dart';
import '../common/utils/date_text.dart';
import 'translation/translation_history.dart';

typedef HistoryDateGroup = ({String label, List<TranslationRecord> records});

typedef HistoryPickerRange = ({
  DateTime first,
  DateTime last,
  DateTime initial,
});

abstract final class HistoryRules {
  static Map<String, Object?> pageArguments({
    required String query,
    required String source,
    required DateTime? from,
    required DateTime? to,
    required TranslationRecord? after,
  }) => {
    'query': query,
    'source': source,
    if (from != null) 'from': from.millisecondsSinceEpoch,
    if (to != null)
      'to': DateTime(to.year, to.month, to.day + 1).millisecondsSinceEpoch,
    if (after != null)
      'before': {'completedAt': after.completedAt, 'id': after.id},
  };

  static bool isLastPage(int count) => count < translationHistoryPageSize;

  static bool hasChoiceFilters({
    required String source,
    required DateTime? from,
    required DateTime? to,
  }) => source.isNotEmpty || from != null || to != null;

  static bool hasActiveFilters({
    required String query,
    required String source,
    required DateTime? from,
    required DateTime? to,
  }) =>
      query.trim().isNotEmpty ||
      hasChoiceFilters(source: source, from: from, to: to);

  static Set<String> sourceOptions(List<String> sources, String current) => {
    ...sources,
    if (current.isNotEmpty) current,
  };

  static String toggledSource(String current, String chosen) =>
      current == chosen ? '' : chosen;

  static List<HistoryDateGroup> groupByDate(
    List<TranslationRecord> items,
    DateTime now,
  ) {
    final groups =
        <({String key, String label, List<TranslationRecord> items})>[];
    for (final item in items) {
      final dt = DateTime.fromMillisecondsSinceEpoch(item.completedAt);
      final key = dateText(dt);
      if (groups.isNotEmpty && groups.last.key == key) {
        groups.last.items.add(item);
      } else {
        groups.add((
          key: key,
          label: dateGroupLabel(dt, now: now),
          items: [item],
        ));
      }
    }
    return [
      for (final group in groups) (label: group.label, records: group.items),
    ];
  }

  static HistoryPickerRange pickerRange({
    required bool start,
    required DateTime? from,
    required DateTime? to,
    required DateTime today,
  }) {
    final first = start ? DateTime(1970) : from ?? DateTime(1970);
    final last = start ? to ?? DateTime(2100) : DateTime(2100);
    final chosen = start ? from : to;
    final initial =
        chosen ??
        (today.isBefore(first)
            ? first
            : today.isAfter(last)
            ? last
            : today);
    return (first: first, last: last, initial: initial);
  }
}
