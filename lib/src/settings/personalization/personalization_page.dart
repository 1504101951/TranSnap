part of '../settings_app.dart';

extension _PersonalizationPage on _SettingsPageState {
  List<Widget> _personalizationPage(AppSettings settings) =>
      buildPersonalizationGroups(context, settings, _session);
}
