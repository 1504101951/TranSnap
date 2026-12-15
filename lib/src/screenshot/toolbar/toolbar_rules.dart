import 'dart:math' as math;

import '../../common/constants/screenshot/screenshot_actions.dart';
import '../../common/constants/screenshot/screenshot_enums.dart';
import '../../common/constants/screenshot/toolbar_grid.dart';
import '../../common/constants/style/drawing_metrics.dart';
import '../../common/preferences/screenshot_toolbar_preferences.dart';
import 'toolbar_layout.dart';

enum ToolbarExpandedRow { recording, beautify, ratio }

typedef ToolbarTrays = ({
  ToolbarTray? closing,
  ToolbarTray? open,
  String? lastActiveId,
});

abstract final class ToolbarRules {
  static const toolIds = {
    ScreenshotActions.cursor: ScreenshotTool.cursor,
    ScreenshotActions.crop: ScreenshotTool.crop,
    ScreenshotActions.rect: ScreenshotTool.rect,
    ScreenshotActions.text: ScreenshotTool.text,
    ScreenshotActions.brush: ScreenshotTool.brush,
    ScreenshotActions.eyedropper: ScreenshotTool.eyedropper,
    ScreenshotActions.ruler: ScreenshotTool.ruler,
  };

  static const recordingApplicationHost = 'recording-target-application';

  static String activeId(ToolbarExpandedRow? row, ScreenshotTool tool) =>
      switch (row) {
        ToolbarExpandedRow.recording => ScreenshotActions.record,
        ToolbarExpandedRow.beautify => ScreenshotActions.beautify,
        ToolbarExpandedRow.ratio => ScreenshotActions.ratio,
        null when tool == ScreenshotTool.arrow || tool == ScreenshotTool.step =>
          ScreenshotActions.rect,
        null => toolIds.entries.firstWhere((entry) => entry.value == tool).key,
      };

  static String? group(ScreenshotToolbarPreferences toolbar, String activeId) =>
      toolbar.parentOf(activeId) ??
      (ScreenshotActions.composable[activeId]?.hostsChildren == true
          ? activeId
          : null);

  static List<String> attributeIds(Iterable<String> actionIds) => actionIds
      .where(
        (id) =>
            id != ScreenshotActions.reveal &&
            !ScreenshotActions.composable.containsKey(id) &&
            id != ScreenshotActions.copy &&
            id != ScreenshotActions.close &&
            id != ScreenshotActions.confirm,
      )
      .toList();

  static List<String> visibleChildrenOf(
    ScreenshotToolbarPreferences toolbar,
    String? parent,
  ) => [
    for (final id in toolbar.children[parent] ?? const <String>[])
      if (!toolbar.hidden.contains(id)) id,
  ];

  static Map<String, ToolbarStrip> strips({
    required ToolbarExpandedRow? row,
    required ScreenshotTool tool,
    required CaptureTarget recordingTarget,
    required int applicationCount,
  }) {
    const step = ToolbarGrid.trayButton + ToolbarGrid.buttonGap;
    final recording =
        row == ToolbarExpandedRow.recording && tool == ScreenshotTool.crop;
    return {
      if (row == ToolbarExpandedRow.beautify)
        'screenshot-beautify-row': (
          count:
              1 +
              ((BeautifyMetrics.paddingMenuWidth + ToolbarGrid.buttonGap) /
                      step)
                  .ceil() +
              ((BeautifyMetrics.radiusMenuWidth + ToolbarGrid.buttonGap) / step)
                  .ceil(),
          anchor: ScreenshotActions.beautify,
          hosts: const {},
        ),
      if (row == ToolbarExpandedRow.ratio)
        'ratio-row': (
          count: CropMetrics.ratios.length,
          anchor: ScreenshotActions.ratio,
          hosts: const {},
        ),
      if (recording)
        'recording-targets-row': (
          count: 7,
          anchor: ScreenshotActions.record,
          hosts: const {recordingApplicationHost: 1},
        ),
      if (recording && recordingTarget == CaptureTarget.application)
        'recording-applications-row': (
          count: math.max(1, applicationCount),
          anchor: recordingApplicationHost,
          hosts: const {},
        ),
    };
  }

  static ToolbarTrays syncTrays(
    ToolbarTrays previous, {
    required bool reduced,
    required String active,
    required String? group,
    required List<String> children,
    required List<String> attributes,
    required bool hasStrips,
    required ScreenshotToolbarPreferences toolbar,
  }) {
    final hasSecondary =
        children.isNotEmpty || attributes.isNotEmpty || hasStrips;
    final open = children.isNotEmpty && group != null
        ? (parent: group, kind: 'children', cells: children)
        : attributes.isNotEmpty
        ? (parent: group ?? active, kind: 'attributes', cells: attributes)
        : null;
    final leaving = previous.closing == null ? previous.open : null;
    final placed = {
      for (final column in toolbar.columns) ...column.slots,
      ...children,
      ...attributes,
    };
    final closing = reduced || hasSecondary
        ? null
        : previous.closing != null &&
              previous.lastActiveId != null &&
              previous.lastActiveId != active
        ? null
        : leaving != null && leaving.cells.any((id) => !placed.contains(id))
        ? leaving
        : previous.closing;
    return (closing: closing, open: open, lastActiveId: active);
  }
}
