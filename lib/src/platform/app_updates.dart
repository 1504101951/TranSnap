import 'dart:async';
import 'dart:io';

import 'package:auto_updater/auto_updater.dart';
import 'package:flutter/foundation.dart';

import '../common/constants/project_links.dart';
import 'channel_platform_bridge.dart';

class AppUpdates implements UpdaterListener {
  AppUpdates(this._bridge);

  final ChannelPlatformBridge _bridge;
  Timer? _timer;
  ({bool background, Completer<bool> found})? _checking;
  bool _initialized = false;

  static Duration interval(bool enabled) =>
      enabled ? const Duration(days: 1) : Duration.zero;

  void schedule(bool enabled) {
    if (enabled == (_timer != null)) return;
    _timer?.cancel();
    _timer = null;
    final period = interval(enabled);
    if (period == Duration.zero) return;
    _timer = Timer.periodic(period, (_) => _backgroundCheck());
    unawaited(_backgroundCheck());
  }

  Future<void> _backgroundCheck() async {
    try {
      await check(background: true);
    } catch (error) {
      debugPrint('自动检查更新失败：$error');
    }
  }

  Future<void> check({bool background = false}) async {
    final pending = _checking;
    if (pending != null) {
      if (background) return;
      final found = await pending.found.future;
      if (pending.background && !found) await check();
      return;
    }
    final completion = Completer<bool>();
    _checking = (background: background, found: completion);
    try {
      if (!_initialized) {
        if (!await _bridge.prepareUpdater()) return;
        await autoUpdater.setFeedURL(
          ProjectLinks.appcast(windows: Platform.isWindows),
        );
        autoUpdater.addListener(this);
        _initialized = true;
      }
      if (background && _timer == null) return;
      await autoUpdater.checkForUpdates(inBackground: background);
      await completion.future.timeout(
        const Duration(minutes: 1),
        onTimeout: () => false,
      );
    } finally {
      if (!completion.isCompleted) _finish();
    }
  }

  void _finish({bool found = false}) {
    final pending = _checking;
    _checking = null;
    pending?.found.complete(found);
  }

  @override
  void onUpdaterError(UpdaterError? error) => _finish();

  @override
  void onUpdaterUpdateAvailable(AppcastItem? appcastItem) =>
      _finish(found: true);

  @override
  void onUpdaterUpdateNotAvailable(UpdaterError? error) => _finish();

  @override
  void onUpdaterCheckingForUpdate(Appcast? appcast) {}

  @override
  void onUpdaterUpdateDownloaded(AppcastItem? appcastItem) {}

  @override
  void onUpdaterBeforeQuitForUpdate(AppcastItem? appcastItem) {}
}
