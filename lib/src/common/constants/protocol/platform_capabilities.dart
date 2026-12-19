import 'dart:io';

enum PlatformCapability {
  appleTranslation,
  dictionary,
  permissions,
  screenshot,
  barcode,
  recording,
  systemClickEffect,
  webm,
  liveTranslation,
  mcp,
  menuDrop,
  speech,
  systemRecognition,
  localRecognition,
  openAITranscription,
  fluidAudio,
  sherpaOnnx,
  defaultShortcuts;

  static bool get readsSettingsWindowState => Platform.isMacOS;

  static Set<PlatformCapability> parse(List<Object?> names) => {
    for (final name in names) PlatformCapability.values.byName(name! as String),
  };
}
