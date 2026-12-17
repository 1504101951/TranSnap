import '../translation/text_mode.dart';

abstract final class PreferenceKeys {
  static const captionPositions = 'captionPositions';
  static const speechEngine = 'speechEngine';
  static const speechLanguage = 'speechLanguage';
  static const transcriptionModel = 'transcriptionModel';
  static const captionShortcut = 'captionShortcut';
  static const meetingShortcut = 'meetingShortcut';
  static const captionSource = 'captionSource';
  static const captionMode = 'captionMode';
  static const meetingSource = 'meetingSource';
  static const autoTranscribe = 'autoTranscribe';
  static const autoSummary = 'autoSummary';
  static const summaryServiceId = 'summaryServiceId';
  static const summaryPrompt = 'summaryPrompt';
  static const identifySpeakers = 'identifySpeakers';
  static const skipRecordingConsent = 'skipRecordingConsent';
  static const screenshotDrawing = 'screenshotDrawing';
  static const screenshotToolbarHidden = 'screenshotToolbarHiddenIds';

  static const screenshotToolbarColumns = 'screenshotToolbarGrid';

  static const screenshotToolbarChildren = 'screenshotToolbarNested';

  static const screenshotShapeModes = "screenshotShapeModes";
  static const screenshotToolbarFavorites = 'screenshotToolbarQuickTools';

  static const automatic = 'automatic';

  static const defaultServiceId = 'defaultServiceId';

  static const excludedApps = 'excludedApps';

  static const screenshotIncludesCursor = 'screenshotIncludesCursor';

  static const recordingClickEffect = 'recordingClickEffect';
  static const recordingClickEffectEnabled = 'recordingClickEffectEnabled';

  static const recordingDelay = 'recordingDelay';

  static const scrollCaptureMode = 'scrollCaptureMode';

  static const screenshotConfirmAction = 'screenshotConfirmAction';

  static const stickers = 'stickers';
  static const stickerDirectory = 'stickerDirectory';

  static const glossary = 'glossary';

  static const glassAppearance = 'glassAppearance';

  static const glassOpacity = 'glassOpacity';

  static const pronunciation = 'pronunciation';

  static const fontSet = 'fontSet';

  static const accentColor = 'accentColor';

  static const accentForeground = 'accentForeground';

  static const automaticUpdates = 'automaticUpdates';
  static const launchAtLogin = 'launchAtLogin';

  static const primaryLanguage = 'primaryLanguage';

  static const prompts = {
    TextMode.translate: 'translatePrompt',
    TextMode.polish: 'polishPrompt',
    TextMode.correct: 'correctPrompt',
    TextMode.explain: 'explainPrompt',
  };

  static const thinking = {
    TextMode.translate: 'translateThinking',
    TextMode.polish: 'polishThinking',
    TextMode.correct: 'correctThinking',
    TextMode.explain: 'explainThinking',
  };

  static const screenshotSaveDirectory = 'screenshotSaveDirectory';

  static const gifFramesPerSecond = 'gifFramesPerSecond';

  static const liveRecording = 'liveRecording';

  static const mcpPreviewFrameRate = 'mcpPreviewFrameRate';
  static const mcpControlMode = 'mcpControlMode';

  static const gifMaximumWidth = 'gifMaximumWidth';

  static const screenshotShortcut = 'screenshotShortcut';

  static const secondaryLanguage = 'secondaryLanguage';

  static const inputPrimaryLanguage = 'inputPrimaryLanguage';
  static const inputSecondaryLanguage = 'inputSecondaryLanguage';

  static const services = 'services';

  static const shortcut = 'shortcut';

  static const inputShortcut = 'inputShortcut';

  static const screenshotToolbarHighlighted = 'screenshotToolbarHighlighted';
}
