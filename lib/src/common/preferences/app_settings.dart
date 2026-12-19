import '../constants/translation/pronunciation.dart';
import 'drawing_preferences.dart';
import 'speech_preferences.dart';
import '../constants/style/appearance_modes.dart';
import '../constants/style/font_sets.dart';
import '../constants/protocol/mcp_constants.dart';
import '../constants/protocol/preference_keys.dart';
import '../constants/screenshot/screenshot_enums.dart';
import '../constants/screenshot/toolbar_grid.dart';
import '../constants/protocol/shortcut_keys.dart';
import '../constants/translation/text_mode.dart';
import 'glossary.dart';
import 'language_direction.dart';
import 'service_config.dart';
import 'screenshot_toolbar_preferences.dart';
import 'stickers.dart';

class AppSettings {
  AppSettings({
    required this.primaryLanguage,
    this.secondaryLanguage,
    String? inputPrimaryLanguage,
    String? inputSecondaryLanguage,
    this.automatic = true,
    this.shortcut,
    this.inputShortcut,
    this.screenshotShortcut,
    this.screenshotSaveDirectory = '',
    this.gifFramesPerSecond = 10,
    this.liveRecording = false,
    this.screenshotIncludesCursor = false,
    this.recordingClickEffectEnabled = false,
    this.recordingClickEffect = RecordingClickEffect.optical,
    this.recordingDelay = 0,
    this.screenshotConfirmAction = ScreenshotConfirmAction.copy,
    this.scrollCaptureMode = ScrollCaptureMode.manual,
    this.mcpPreviewFrameRate = McpConstants.defaultPreviewFrameRate,
    this.mcpControlMode = McpControlMode.off,
    this.gifMaximumWidth,
    this.glassAppearance = AppearanceModes.system,
    this.glassOpacity = GlassOpacity.defaultOpacity,
    this.pronunciation = Pronunciation.words,
    this.fontSet = FontSet.fallback,
    this.accentColor = AccentColors.system,
    this.accentForeground = AccentForegrounds.auto,
    this.launchAtLogin = false,
    this.automaticUpdates = true,
    Map<String, String>? excludedApps,
    List<GlossaryEntry>? glossary,
    Map<TextMode, String>? prompts,
    Map<TextMode, bool>? thinking,
    List<StickerEntry>? stickers,
    this.defaultServiceId = ServiceConfig.builtinId,
    List<ServiceConfig>? services,
    ScreenshotToolbarPreferences? screenshotToolbar,
    SpeechPreferences? speech,
    DrawingPreferences? drawing,
  }) : inputPrimaryLanguage = inputPrimaryLanguage ?? primaryLanguage,
       inputSecondaryLanguage = inputPrimaryLanguage == null
           ? secondaryLanguage
           : inputSecondaryLanguage,
       excludedApps = excludedApps ?? {},
       glossary = glossary ?? [],
       prompts = {...defaultPrompts, ...?prompts},
       thinking = {
         for (final mode in TextMode.values) mode: false,
         ...?thinking,
       },
       stickers = stickers ?? [],
       services = services ?? [],
       screenshotToolbar = screenshotToolbar ?? ScreenshotToolbarPreferences(),
       speech = speech ?? SpeechPreferences(),
       drawing = drawing ?? DrawingPreferences();

  final SpeechPreferences speech;
  DrawingPreferences drawing;

  String get defaultCaptionTarget =>
      LanguageDirection.normalize(primaryLanguage).startsWith('zh-')
          ? 'en'
          : 'zh-CN';

  String get speechLanguage => speech.language ?? secondaryLanguage ?? 'en';

  ServiceConfig? get transcriptionService =>
      services.where((service) => service.kind == 'openai').firstOrNull;

  Iterable<ServiceConfig> get modelServices =>
      services.where((service) => service.isModel);

  bool get autoSummarize => speech.autoSummary && summaryService != null;

  ServiceConfig? get summaryService {
    final models = modelServices;
    for (final id in [speech.summaryServiceId, defaultServiceId]) {
      final service = models.where((entry) => entry.id == id).firstOrNull;
      if (service != null) return service;
    }
    return models.firstOrNull;
  }

  ScreenshotToolbarPreferences screenshotToolbar;
  String primaryLanguage;
  String? secondaryLanguage;

  String inputPrimaryLanguage;
  String? inputSecondaryLanguage;
  bool automatic;
  Shortcut? shortcut;
  Shortcut? inputShortcut;
  Shortcut? screenshotShortcut;

  String screenshotSaveDirectory;

  int gifFramesPerSecond;

  bool liveRecording;

  bool screenshotIncludesCursor;

  bool recordingClickEffectEnabled;
  RecordingClickEffect recordingClickEffect;

  int recordingDelay;

  ScreenshotConfirmAction screenshotConfirmAction;

  ScrollCaptureMode scrollCaptureMode;

  int mcpPreviewFrameRate;
  McpControlMode mcpControlMode;
  int? gifMaximumWidth;

  String glassAppearance;
  double glassOpacity;

  Pronunciation pronunciation;
  FontSet fontSet;
  String accentColor;
  String accentForeground;
  bool launchAtLogin;
  bool automaticUpdates;
  final Map<String, String> excludedApps;

  final List<GlossaryEntry> glossary;

  final Map<TextMode, String> prompts;

  final Map<TextMode, bool> thinking;

  final List<StickerEntry> stickers;
  String defaultServiceId;
  final List<ServiceConfig> services;

  static const languages = LanguageDirection.languages;

  factory AppSettings.fromMap(Map<Object?, Object?> map) {
    final language = LanguageDirection.systemDefault(
      languageCode: map['systemLanguage'] as String?,
    );
    return AppSettings(
      speech: SpeechPreferences.fromMap(map),
      screenshotToolbar: ScreenshotToolbarPreferences.fromMap(map),
      drawing: DrawingPreferences.fromMap(
        map[PreferenceKeys.screenshotDrawing] as Map?,
      ),
      primaryLanguage:
          map[PreferenceKeys.primaryLanguage] as String? ??
          language.primaryCode,
      secondaryLanguage: map[PreferenceKeys.secondaryLanguage] as String?,
      inputPrimaryLanguage: map[PreferenceKeys.inputPrimaryLanguage] as String?,
      inputSecondaryLanguage:
          map[PreferenceKeys.inputSecondaryLanguage] as String?,
      automatic: map[PreferenceKeys.automatic] as bool? ?? true,
      defaultServiceId:
          map[PreferenceKeys.defaultServiceId] as String? ??
          ServiceConfig.builtinId,
      services: (map[PreferenceKeys.services] as List? ?? [])
          .map(
            (e) => ServiceConfig.fromMap(Map<Object?, Object?>.from(e as Map)),
          )
          .toList(),
      shortcut: ShortcutKeys.parse(map[PreferenceKeys.shortcut] as Map?),
      inputShortcut: ShortcutKeys.parse(
        map[PreferenceKeys.inputShortcut] as Map?,
      ),
      screenshotShortcut: ShortcutKeys.parse(
        map[PreferenceKeys.screenshotShortcut] as Map?,
      ),
      screenshotSaveDirectory:
          map[PreferenceKeys.screenshotSaveDirectory] as String? ?? '',
      gifFramesPerSecond: map[PreferenceKeys.gifFramesPerSecond] as int? ?? 10,
      liveRecording: map[PreferenceKeys.liveRecording] as bool? ?? false,
      screenshotIncludesCursor:
          map[PreferenceKeys.screenshotIncludesCursor] as bool? ?? false,
      recordingClickEffectEnabled:
          map[PreferenceKeys.recordingClickEffectEnabled] as bool? ?? false,
      recordingClickEffect: RecordingClickEffect.parse(
        map[PreferenceKeys.recordingClickEffect] as String?,
      ),
      recordingDelay: map[PreferenceKeys.recordingDelay] as int? ?? 0,
      screenshotConfirmAction: ScreenshotConfirmAction.parse(
        map[PreferenceKeys.screenshotConfirmAction] as String?,
      ),
      scrollCaptureMode: ScrollCaptureMode.parse(
        map[PreferenceKeys.scrollCaptureMode] as String?,
      ),
      mcpPreviewFrameRate: McpConstants.previewFrameRate(
        map[PreferenceKeys.mcpPreviewFrameRate],
      ),
      mcpControlMode: McpControlMode.fromWire(
        map[PreferenceKeys.mcpControlMode],
      ),
      gifMaximumWidth: map[PreferenceKeys.gifMaximumWidth] as int?,
      glassAppearance:
          map[PreferenceKeys.glassAppearance] as String? ??
          AppearanceModes.system,
      glassOpacity: (map[PreferenceKeys.glassOpacity] as num).toDouble(),
      pronunciation: Pronunciation.values.firstWhere(
        (item) => item.name == map[PreferenceKeys.pronunciation],
        orElse: () => Pronunciation.words,
      ),
      fontSet: FontSet.parse(map[PreferenceKeys.fontSet]),
      accentColor:
          map[PreferenceKeys.accentColor] as String? ?? AccentColors.system,
      accentForeground:
          map[PreferenceKeys.accentForeground] as String? ??
          AccentForegrounds.auto,
      automaticUpdates: map[PreferenceKeys.automaticUpdates] as bool? ?? true,
      launchAtLogin: map[PreferenceKeys.launchAtLogin] as bool? ?? false,
      excludedApps: Map<String, String>.from(
        map[PreferenceKeys.excludedApps] as Map? ?? {},
      ),
      glossary: [
        for (final entry in map[PreferenceKeys.glossary] as List? ?? [])
          GlossaryEntry.fromMap(entry as Map),
      ],
      prompts: {
        for (final entry in PreferenceKeys.prompts.entries)
          if (map[entry.value] case final String prompt) entry.key: prompt,
      },
      thinking: {
        for (final entry in PreferenceKeys.thinking.entries)
          if (map[entry.value] case final bool enabled) entry.key: enabled,
      },
      stickers: [
        for (final entry in map[PreferenceKeys.stickers] as List? ?? [])
          StickerEntry.fromMap(entry as Map),
      ],
    );
  }

  void validate() {
    screenshotToolbar.validate();
    speech.validate();
    for (final sticker in stickers) {
      sticker.validate();
    }
    if (prompts.values.any((prompt) => prompt.trim().isEmpty)) {
      throw const FormatException('提示词不能为空。');
    }
    if (gifFramesPerSecond < 1 ||
        gifFramesPerSecond > 30 ||
        (gifMaximumWidth != null && gifMaximumWidth! < 1)) {
      throw const FormatException('GIF帧率须为1–30，最大宽度须为正整数或留空。');
    }
    if (!RecordingOptions.delays.contains(recordingDelay)) {
      throw const FormatException('录制延时须为 0、3、5 或 10 秒。');
    }
    if (!AppearanceModes.values.contains(glassAppearance)) {
      throw const FormatException('外观模式无效。');
    }
    if (!AccentColors.values.contains(accentColor) &&
        !AccentColors.isCustom(accentColor)) {
      throw const FormatException('强调色设置无效。');
    }
    if (!AccentForegrounds.isValid(accentForeground)) {
      throw const FormatException('前景色设置无效。');
    }
    for (final service in services) {
      service.validate();
    }
    if (services.map((e) => e.id).toSet().length != services.length ||
        !{
          ServiceConfig.builtinId,
          ServiceConfig.systemId,
          ...services.map((e) => e.id),
        }.contains(defaultServiceId)) {
      throw const FormatException('默认翻译服务不存在或配置标识重复。');
    }
    for (final (primary, secondary) in [
      (primaryLanguage, secondaryLanguage),
      (inputPrimaryLanguage, inputSecondaryLanguage),
    ]) {
      if (primary.isEmpty ||
          secondary != null &&
              (secondary.isEmpty ||
                  LanguageDirection.normalize(primary) ==
                      LanguageDirection.normalize(secondary))) {
        throw const FormatException('主要语言和次要语言必须不同。');
      }
    }
    if (glossary.any((entry) => entry.term.trim().isEmpty) ||
        glossary.map((entry) => entry.key).toSet().length != glossary.length) {
      throw const FormatException('术语不能为空，且同一目标语言下不能重复。');
    }
    final shortcuts = [
      ?shortcut,
      ?inputShortcut,
      ?screenshotShortcut,
      ?speech.captionShortcut,
      ?speech.meetingShortcut,
    ];
    for (final (:key, :modifiers, :label) in shortcuts) {
      if (key.isEmpty ||
          key == ShortcutKeys.escape ||
          label.isEmpty ||
          modifiers & ShortcutModifiers.required == 0 ||
          modifiers & ~ShortcutModifiers.allowed != 0) {
        throw FormatException(ShortcutKeys.invalidMessage);
      }
    }
    final combinations = {
      for (final (:key, :modifiers, label: _) in shortcuts) (key, modifiers),
    };
    if (combinations.length != shortcuts.length) {
      throw const FormatException('各项全局快捷键不能相同。');
    }
    if (ToolbarModifiers.requiresAssignment) {
      for (final shortcut in shortcuts) {
        final slot = ToolbarGrid.slotOf(shortcut.key, shortcut.modifiers);
        if (slot != null &&
            screenshotToolbar.actionAt(slot.modifiers, slot.digit) != null) {
          throw FormatException(
            '全局快捷键与截图工具栏的${ToolbarModifiers.shortcutLabel(slot.modifiers, slot.digit)} 冲突。',
          );
        }
      }
    }
  }

  Map<String, Object> toMap() => {
    ...speech.toMap(),
    ...screenshotToolbar.toMap(),
    PreferenceKeys.screenshotDrawing: drawing.toMap(),
    PreferenceKeys.defaultServiceId: defaultServiceId,
    PreferenceKeys.services: services.map((e) => e.toMap()).toList(),
    PreferenceKeys.primaryLanguage: primaryLanguage,
    PreferenceKeys.secondaryLanguage: ?secondaryLanguage,
    PreferenceKeys.inputPrimaryLanguage: inputPrimaryLanguage,
    PreferenceKeys.inputSecondaryLanguage: ?inputSecondaryLanguage,
    PreferenceKeys.automatic: automatic,
    for (final (key, shortcut) in [
      (PreferenceKeys.shortcut, shortcut),
      (PreferenceKeys.inputShortcut, inputShortcut),
      (PreferenceKeys.screenshotShortcut, screenshotShortcut),
    ])
      if (shortcut != null) key: ShortcutKeys.encode(shortcut),
    PreferenceKeys.screenshotSaveDirectory: screenshotSaveDirectory,
    PreferenceKeys.gifFramesPerSecond: gifFramesPerSecond,
    PreferenceKeys.liveRecording: liveRecording,
    PreferenceKeys.screenshotIncludesCursor: screenshotIncludesCursor,
    PreferenceKeys.recordingClickEffectEnabled: recordingClickEffectEnabled,
    PreferenceKeys.recordingClickEffect: recordingClickEffect.name,
    PreferenceKeys.recordingDelay: recordingDelay,
    PreferenceKeys.screenshotConfirmAction: screenshotConfirmAction.name,
    PreferenceKeys.scrollCaptureMode: scrollCaptureMode.name,
    PreferenceKeys.mcpPreviewFrameRate: mcpPreviewFrameRate,
    PreferenceKeys.mcpControlMode: mcpControlMode.name,
    PreferenceKeys.gifMaximumWidth: ?gifMaximumWidth,
    PreferenceKeys.glassAppearance: glassAppearance,
    PreferenceKeys.glassOpacity: glassOpacity,
    PreferenceKeys.pronunciation: pronunciation.name,
    PreferenceKeys.fontSet: fontSet.name,
    PreferenceKeys.accentColor: accentColor,
    PreferenceKeys.accentForeground: accentForeground,
    PreferenceKeys.launchAtLogin: launchAtLogin,
    PreferenceKeys.automaticUpdates: automaticUpdates,
    PreferenceKeys.excludedApps: excludedApps,
    PreferenceKeys.glossary: [for (final entry in glossary) entry.toMap()],
    for (final entry in PreferenceKeys.prompts.entries)
      entry.value: prompts[entry.key]!,
    for (final entry in PreferenceKeys.thinking.entries)
      entry.value: thinking[entry.key]!,
    PreferenceKeys.stickers: [for (final sticker in stickers) sticker.toMap()],
  };

  LanguageDirection get direction => LanguageDirection(
    primaryCode: primaryLanguage,
    secondaryCode: secondaryLanguage,
  );

  LanguageDirection get inputDirection => LanguageDirection(
    primaryCode: inputPrimaryLanguage,
    secondaryCode: inputSecondaryLanguage,
  );
}
