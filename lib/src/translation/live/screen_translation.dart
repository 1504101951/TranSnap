import 'dart:async';

import 'package:flutter/services.dart';

import '../../common/constants/protocol/method_names.dart';
import '../../common/constants/translation/live_region.dart';
import '../../common/preferences/app_settings.dart';
import '../../platform/channel_platform_bridge.dart';
import '../providers/provider_selection.dart';
import '../providers/translation_http.dart';
import '../selection/selection_session.dart';
import 'live_region_session.dart';

class ScreenTranslation {
  ScreenTranslation({
    required this.bridge,
    required this.selection,
    required LiveRegionSession Function(void Function(LiveRegionView))
    createSession,
  }) {
    live = createSession(
      (view) => unawaited(bridge.publishLiveRegion(view.toMap())),
    );
    _screenshot = createSession((view) {
      final id = _captureId;
      if (id == null || view.generation != _generation) return;
      unawaited(
        bridge.publishScreenshotTranslation({'id': id, ...view.toMap()}),
      );
    });
  }

  final ChannelPlatformBridge bridge;
  final SelectionSession selection;
  late final LiveRegionSession live;
  late final LiveRegionSession _screenshot;
  String? _captureId;
  int _generation = 0;

  Future<void> handle(MethodCall call, AppSettings settings) async {
    if (call.method == MethodNames.prewarmTranslation) {
      _prewarm(settings);
      return;
    }
    final args = call.arguments as Map;
    switch (call.method) {
      case MethodNames.liveRegionCommand:
        final generation = args['generation'] as int;
        switch (LiveRegionAction.values.byName(args['action'] as String)) {
          case LiveRegionAction.start:
            _prewarm(settings);
            live.start(settings, generation);
          case LiveRegionAction.pause:
            live.pause(generation);
          case LiveRegionAction.resume:
            live.resume(generation);
          case LiveRegionAction.end:
            live.end(generation);
          case LiveRegionAction.discard:
            live.discard(generation);
          case LiveRegionAction.captureFailed:
            live.captureUnavailable(generation, args['failure'] as String);
        }
      case MethodNames.liveRegionOcr:
        await live.onOcr(
          LiveOcrSample(
            generation: args['generation'] as int,
            failure: args['failure'] as String?,
            blocks: _blocks(args['blocks'] as List? ?? const []),
          ),
        );
      case MethodNames.translateScreenshotBlocks:
        final blocks = _blocks(args['blocks'] as List);
        _captureId = args['id'] as String;
        _screenshot.start(settings, ++_generation);
        await _screenshot.onOcr(
          LiveOcrSample(generation: _generation, blocks: blocks),
        );
      case MethodNames.cancelScreenshotTranslation:
        final id = args['id'] as String;
        if (id == _captureId) {
          _captureId = null;
          _screenshot.discard(++_generation);
        }
        final overlay = selection.sessionId;
        if (selection.captureId != id || overlay == null) return;
        selection.dismiss();
        await bridge.stopSpeech();
        await bridge.hideOverlay(sessionId: overlay);
    }
  }

  List<LiveTextBlock> _blocks(List blocks) => [
    for (final item in blocks) LiveTextBlock.fromMap(item as Map),
  ];

  void _prewarm(AppSettings settings) {
    final origin = translationOrigin(settings);
    if (origin != null) unawaited(prewarmTranslationConnection(origin));
  }
}
