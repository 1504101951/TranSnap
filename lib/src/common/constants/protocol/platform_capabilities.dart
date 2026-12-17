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

  static Set<PlatformCapability> parse(List<Object?> names) => {
    for (final name in names) PlatformCapability.values.byName(name! as String),
  };
}
