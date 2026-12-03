import 'date_text.dart';

String screenshotFilename(DateTime capturedAt) {
  return '截图_${capturedAt.year}-${padZero(capturedAt.month)}-${padZero(capturedAt.day)}_'
      '${padZero(capturedAt.hour)}-${padZero(capturedAt.minute)}-${padZero(capturedAt.second)}-'
      '${padZero(capturedAt.millisecond, 3)}.png';
}
