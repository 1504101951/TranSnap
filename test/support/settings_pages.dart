import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/style/appearance_modes.dart';

const defaultSettingsSnapshot = <String, Object?>{
  'revision': 0,
  PreferenceKeys.glassOpacity: GlassOpacity.defaultOpacity,
};

Finder settingsSidebarRow(String label) => find.descendant(
  of: find.byKey(const ValueKey('settings-sidebar')),
  matching: find.text(label),
);

Finder settingsContentList() => find.byType(ListView).last;

Finder settingsContentScrollable() => find
    .descendant(of: settingsContentList(), matching: find.byType(Scrollable))
    .first;

Future<void> openSettingsPage(WidgetTester tester, String label) async {
  if (label == '录制') {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final row = settingsSidebarRow(label);
  if (row.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
  }
  await tester.tap(row);
  await tester.pumpAndSettle();
}

const languagePackInstalledStatus = '语言包已安装：English → 简体中文';
