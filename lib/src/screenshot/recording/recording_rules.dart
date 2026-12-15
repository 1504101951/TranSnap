import 'dart:ui';

import '../../common/constants/screenshot/screenshot_enums.dart';
import '../../common/constants/screenshot/screenshot_actions.dart';

typedef RecordingApplication = Map<Object?, Object?>;

abstract final class RecordingRules {
  static List<Rect> windows(
    Map<Object?, Object?> capture,
    RecordingApplication application,
  ) {
    final scale =
        (capture['width'] as num) /
        ((capture['displayWidth'] as num?) ?? (capture['width'] as num));
    final sourceScale =
        (application['sourceScale'] as num?)?.toDouble() ?? scale;
    final originX = (capture['captureDisplayX'] as num?) ?? 0;
    final originY = (capture['captureDisplayY'] as num?) ?? 0;
    return ((application['windows'] as List?) ?? []).map((item) {
      final rect = item as Map;
      return Rect.fromLTWH(
        (rect['x'] as num) * sourceScale - originX * scale,
        (rect['y'] as num) * sourceScale - originY * scale,
        (rect['width'] as num) * sourceScale,
        (rect['height'] as num) * sourceScale,
      );
    }).toList();
  }

  static bool canStart({
    required CaptureTarget target,
    required RecordingApplication? application,
    required bool loadingApplications,
  }) =>
      !loadingApplications &&
      !(target == CaptureTarget.application && application == null);

  static Map<String, Object?> prepareArguments({
    required Object? id,
    required CaptureTarget kind,
    required bool scrolling,
    required bool live,
    required int delay,
    required RecordingApplication? application,
    required Rect crop,
  }) => {
    'id': id,
    'kind': kind.name,
    'scrolling': scrolling,
    'live': live,
    if (!scrolling && !live) 'delay': delay,
    if (kind == CaptureTarget.application)
      'applicationID': application!['applicationID'],
    if (kind == CaptureTarget.region) ...{
      'x': crop.left.floorToDouble(),
      'y': crop.top.floorToDouble(),
      'width': crop.width.floorToDouble(),
      'height': crop.height.floorToDouble(),
    },
  };

  static String busyAction({required bool scrolling}) =>
      scrolling ? ScreenshotActions.scrolling : ScreenshotActions.record;

  static List<RecordingApplication> applications(List<Object?> sources) =>
      sources.cast<Map>().map(Map<Object?, Object?>.from).toList();
}
