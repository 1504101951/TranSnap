String dateText(DateTime value) =>
    '${value.year}-${padZero(value.month)}-${padZero(value.day)}';

String dateTimeText(DateTime value) =>
    '${dateText(value)} ${padZero(value.hour)}:${padZero(value.minute)}';

String timeText(DateTime value) =>
    '${padZero(value.hour)}:${padZero(value.minute)}';

String dateGroupLabel(DateTime value, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final today = DateTime.utc(reference.year, reference.month, reference.day);
  final target = DateTime.utc(value.year, value.month, value.day);
  final difference = today.difference(target).inDays;
  if (difference == 0) return '今天';
  if (difference == 1) return '昨天';
  return dateText(value);
}

String padZero(int value, [int width = 2]) =>
    value.toString().padLeft(width, '0');
