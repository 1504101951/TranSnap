import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/constants/screenshot/toolbar_grid.dart';
import 'package:transnap/src/common/preferences/screenshot_toolbar_preferences.dart';

List<String?> toolbarRow(List<String?> ids) => [
  for (var slot = 0; slot < ToolbarGrid.slots; slot++)
    ids.elementAtOrNull(slot),
];

ScreenshotToolbarPreferences groupedToolbar() => ScreenshotToolbarPreferences(
  favorites: toolbarRow([
    ScreenshotActions.crop,
    ScreenshotActions.rect,
    ScreenshotActions.record,
    ScreenshotActions.ocrCopy,
    ScreenshotActions.ocrTranslate,
    ScreenshotActions.pin,
  ]),
  columns: [
    ToolbarColumn(
      ToolbarGrid.defaultModifiers.first,
      toolbarRow([ScreenshotActions.text, ScreenshotActions.brush]),
    ),
    ToolbarColumn(
      ToolbarGrid.defaultModifiers.last,
      toolbarRow([
        ScreenshotActions.beautify,
        ScreenshotActions.ratio,
        ScreenshotActions.save,
      ]),
    ),
  ],
);
