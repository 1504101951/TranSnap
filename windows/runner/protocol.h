#ifndef RUNNER_PROTOCOL_H_
#define RUNNER_PROTOCOL_H_

namespace protocol {
inline constexpr char kShowSpeechSettings[] = "showSpeechSettings";
inline constexpr char kShowRecordings[] = "showRecordings";
inline constexpr char kCaptionShortcutKey[] = "captionShortcut";
inline constexpr char kMeetingShortcutKey[] = "meetingShortcut";
inline constexpr char kMeetingSourceKey[] = "meetingSource";
inline constexpr char kCaptionPositionsKey[] = "captionPositions";
inline constexpr char kBeginSpeech[] = "beginSpeech";
inline constexpr char kEndSpeech[] = "endSpeech";
inline constexpr char kPauseSpeech[] = "pauseSpeech";
inline constexpr char kSpeechEvent[] = "speechEvent";
inline constexpr char kSpeechCommand[] = "speechCommand";
inline constexpr char kTranscribeAudio[] = "transcribeAudio";
inline constexpr char kReadSpeechAudio[] = "readSpeechAudio";
inline constexpr char kIdentifySpeakers[] = "identifySpeakers";
inline constexpr char kMeetingPrompt[] = "meetingPrompt";
inline constexpr char kRecordingsChanged[] = "recordingsChanged";
inline constexpr char kPublishCaption[] = "publishCaption";
inline constexpr char kShowCaption[] = "showCaption";
inline constexpr char kCaptionMenu[] = "captionMenu";
inline constexpr char kPositionCaption[] = "positionCaption";
inline constexpr char kShowMeeting[] = "showMeeting";
inline constexpr char kMeetingInfo[] = "meetingInfo";
inline constexpr char kMeetingPlayback[] = "meetingPlayback";
inline constexpr char kExportMeetingAudio[] = "exportMeetingAudio";
inline constexpr char kCloseMeeting[] = "closeMeeting";
inline constexpr char kPublishSpeechState[] = "publishSpeechState";
inline constexpr char kOpenRecordings[] = "openRecordings";
inline constexpr char kScanSpeech[] = "scanSpeech";
inline constexpr char kDocumentInfo[] = "documentInfo";
inline constexpr char kReadDocumentPage[] = "readDocumentPage";
inline constexpr char kRenderDocumentPage[] = "renderDocumentPage";
inline constexpr char kCloseDocument[] = "closeDocument";
inline constexpr char kCancelDocument[] = "cancelDocument";

inline constexpr char kPlatformChannel[] = "transnap/platform";
inline constexpr char kPlatformEventsChannel[] = "transnap/platform/events";
inline constexpr char kAppearanceChannel[] = "transnap/appearance";
inline constexpr char kGetScreenshot[] = "getScreenshot";
inline constexpr char kCloseScreenshot[] = "closeScreenshot";
inline constexpr char kCopyScreenshot[] = "copyScreenshot";
inline constexpr char kSaveScreenshot[] = "saveScreenshot";
inline constexpr char kPinScreenshot[] = "pinScreenshot";
inline constexpr char kScreenshotToolbarChanged[] = "screenshotToolbarChanged";
inline constexpr char kScreenshotTextInput[] = "screenshotTextInput";
inline constexpr char kPreviewCaptureTarget[] = "previewCaptureTarget";
inline constexpr char kCancelLivePreview[] = "cancelLivePreview";
inline constexpr char kGetSettings[] = "getSettings";
inline constexpr char kChooseDirectory[] = "chooseDirectory";
inline constexpr char kImportStickerImage[] = "importStickerImage";
inline constexpr char kSaveSticker[] = "saveSticker";
inline constexpr char kDeleteSticker[] = "deleteSticker";
inline constexpr char kStickerDirectory[] = "stickerDirectory";
inline constexpr char kOpenStickerSettings[] = "openStickerSettings";
inline constexpr char kRevealFile[] = "revealFile";
inline constexpr char kOpenFile[] = "openFile";
inline constexpr char kCopyImageFile[] = "copyImageFile";
inline constexpr char kStitchScreenshots[] = "stitchScreenshots";
inline constexpr char kSplitScreenshot[] = "splitScreenshot";
inline constexpr char kCompareScreenshots[] = "compareScreenshots";
inline constexpr char kSystemShortcuts[] = "systemShortcuts";
inline constexpr char kCopyText[] = "copyText";
inline constexpr char kRecognizeText[] = "recognizeText";
inline constexpr char kRecognizeBlocks[] = "recognizeBlocks";
inline constexpr char kShowRecognizedText[] = "showRecognizedText";
inline constexpr char kTranslateScreenshotBlocks[] = "translateScreenshotBlocks";
inline constexpr char kPublishScreenshotTranslation[] = "publishScreenshotTranslation";
inline constexpr char kCancelScreenshotTranslation[] = "cancelScreenshotTranslation";
inline constexpr char kRecordScreenshotHistory[] = "recordScreenshotHistory";
inline constexpr char kScreenshotHistoryRecording[] = "screenshotHistoryRecording";
inline constexpr char kSetResizeCursor[] = "setResizeCursor";
inline constexpr char kSetBrushCursor[] = "setBrushCursor";
inline constexpr char kScreenshotChannel[] = "transnap/screenshot";
inline constexpr char kAnalyzeScrollFrame[] = "analyzeScrollFrame";
inline constexpr char kGetCaptureState[] = "getCaptureState";
inline constexpr char kCaptureStateChanged[] = "captureStateChanged";
inline constexpr char kPrepareCapture[] = "prepareCapture";
inline constexpr char kCaptureSources[] = "captureSources";
inline constexpr char kStopCapture[] = "stopCapture";
inline constexpr char kSetCapturePaused[] = "setCapturePaused";
inline constexpr char kCancelCapture[] = "cancelCapture";
inline constexpr char kSaveRecording[] = "saveRecording";
inline constexpr char kCopyRecording[] = "copyRecording";
inline constexpr char kToggleRecordingPlayback[] = "toggleRecordingPlayback";
inline constexpr char kSeekRecording[] = "seekRecording";
inline constexpr char kExportRecordingGIF[] = "exportRecordingGIF";
inline constexpr char kExportRecordingAPNG[] = "exportRecordingAPNG";
inline constexpr char kTrimRecording[] = "trimRecording";
inline constexpr char kCancelRecordingExport[] = "cancelRecordingExport";
inline constexpr char kCaptureControlBounds[] = "captureControlBounds";
inline constexpr char kPreviewLiveRegion[] = "previewLiveRegion";
inline constexpr char kLiveRegionCommand[] = "liveRegionCommand";
inline constexpr char kLiveRegionOcr[] = "liveRegionOcr";
inline constexpr char kPublishLiveRegion[] = "publishLiveRegion";
inline constexpr char kCaptureChannel[] = "transnap/capture";
inline constexpr char kMcpHelperPath[] = "mcpHelperPath";
inline constexpr char kPrepareMcpGeometry[] = "prepareMcpGeometry";
inline constexpr char kCapabilities[] = "capabilities";
inline constexpr char kLoadSettings[] = "loadSettings";
inline constexpr char kOpenSettings[] = "openSettings";
inline constexpr char kApplySettings[] = "applySettings";
inline constexpr char kApplicationSupportPath[] = "applicationSupportPath";
inline constexpr char kReadCredentials[] = "readCredentials";
inline constexpr char kCredentialIds[] = "credentialIds";
inline constexpr char kPublishFontState[] = "publishFontState";
inline constexpr char kPrepareUpdater[] = "prepareUpdater";
inline constexpr char kCheckForUpdates[] = "checkForUpdates";
inline constexpr char kAppReady[] = "appReady";
inline constexpr char kPerfMark[] = "perfMark";
inline constexpr char kAppStartFailed[] = "appStartFailed";
inline constexpr char kGetAppearance[] = "getAppearance";
inline constexpr char kAppearanceChanged[] = "appearanceChanged";
inline constexpr char kToggleAutomatic[] = "toggleAutomatic";
inline constexpr char kPreviewAppearance[] = "previewAppearance";
inline constexpr char kSystemStatus[] = "systemStatus";
inline constexpr char kLanguageCandidates[] = "languageCandidates";
inline constexpr char kSpeak[] = "speak";
inline constexpr char kStopSpeech[] = "stopSpeech";
inline constexpr char kSelectionPointer[] = "selectionPointer";
inline constexpr char kSelectionKey[] = "selectionKey";
inline constexpr char kShouldCopySelection[] = "shouldCopySelection";
inline constexpr char kAcceptsCopiedSelection[] = "acceptsCopiedSelection";
inline constexpr char kRetainOverlay[] = "retainOverlay";
inline constexpr char kRecordShortcut[] = "recordShortcut";
inline constexpr char kPasteTarget[] = "pasteTarget";
inline constexpr char kReplaceSelection[] = "replaceSelection";
inline constexpr char kShowInputFailure[] = "showInputFailure";
inline constexpr char kReadSelectionForTranslation[] = "readSelectionForTranslation";
inline constexpr char kShowOverlay[] = "showOverlay";
inline constexpr char kHideOverlay[] = "hideOverlay";
inline constexpr char kSetOverlaySize[] = "setOverlaySize";
inline constexpr char kDragOverlay[] = "dragOverlay";
inline constexpr char kShowOverlayTooltip[] = "showOverlayTooltip";
inline constexpr char kHideOverlayTooltip[] = "hideOverlayTooltip";
inline constexpr char kChooseExcludedApp[] = "chooseExcludedApp";
inline constexpr char kOpenLink[] = "openLink";
inline constexpr char kOpenGlossaryFile[] = "openGlossaryFile";
inline constexpr char kSaveTextFile[] = "saveTextFile";
inline constexpr char kHistoryChanged[] = "historyChanged";
inline constexpr char kRefreshSettings[] = "refreshSettings";
inline constexpr char kWindowStartupChannel[] = "transnap/window_startup";
inline constexpr char kSettingsChannel[] = "transnap/settings";
inline constexpr char kWindowReady[] = "windowReady";
inline constexpr char kSetWindowTitle[] = "setWindowTitle";
inline constexpr char kStartWindowDrag[] = "startWindowDrag";
inline constexpr char kSelectionCapturedEvent[] = "selectionCaptured";
inline constexpr char kSelectionInvalidatedEvent[] = "selectionInvalidated";
inline constexpr char kEscapePressedEvent[] = "escapePressed";

inline namespace values {
inline constexpr char kCaptionEntrypoint[] = "captionMain";
inline constexpr char kMeetingEntrypoint[] = "meetingMain";
inline constexpr char kSpeechCapability[] = "speech";
inline constexpr char kSherpaOnnxCapability[] = "sherpaOnnx";
inline constexpr char kSpeechCaptions[] = "captions";
inline constexpr char kSpeechMeeting[] = "meeting";
inline constexpr char kSpeechPause[] = "pauseMeeting";
inline constexpr char kSpeechDiscard[] = "discardMeeting";
inline constexpr char kSpeechSource[] = "source";
inline constexpr char kSpeechExit[] = "exit";
inline constexpr char kSpeechCaption[] = "caption";
inline constexpr char kSpeechMicrophone[] = "microphone";
inline constexpr char kSpeechSystem[] = "system";
inline constexpr char kSpeechBoth[] = "both";
inline constexpr char kSpeechLocal[] = "local";
inline constexpr char kSpeechSettings[] = "speechRecognition";
inline constexpr char kBilingualCaption[] = "bilingual";
inline constexpr char kTranslatedCaption[] = "translated";
inline constexpr char kOriginalCaption[] = "original";
inline constexpr wchar_t kRecordingsDirectory[] = L"Recordings";
inline constexpr wchar_t kSpeechDirectory[] = L"SpeechModels";
inline constexpr char kSpeechSamples[] = "samples";
inline constexpr char kSpeechSegment[] = "segment";
inline constexpr char kSpeechError[] = "error";
inline constexpr int kSpeechRate = 16000;
inline constexpr int kMeetingRate = 48000;
inline constexpr char kDocumentEntrypoint[] = "documentMain";

inline constexpr char kScreenshotEntrypoint[] = "screenshotMain";
inline constexpr char kScreenshotCapability[] = "screenshot";
inline constexpr char kScreenshotGesture[] = "screenshotHotkey";
inline constexpr char kShortcutKey[] = "shortcut";
inline constexpr char kInputShortcutKey[] = "inputShortcut";
inline constexpr char kScreenshotShortcutKey[] = "screenshotShortcut";
inline constexpr char kScreenshotToolbarKey[] = "screenshotToolbarGrid";
inline constexpr char kToolbarConfiguredKey[] = "windowsToolbarConfigured";
inline constexpr char kScreenshotIncludesCursorKey[] = "screenshotIncludesCursor";
inline constexpr char kScreenshotSaveDirectoryKey[] = "screenshotSaveDirectory";
inline constexpr char kScreenshotDrawingKey[] = "screenshotDrawing";
inline constexpr char kScreenshotToolbarHiddenKey[] = "screenshotToolbarHiddenIds";
inline constexpr char kScreenshotToolbarChildrenKey[] = "screenshotToolbarNested";
inline constexpr char kScreenshotShapeModesKey[] = "screenshotShapeModes";
inline constexpr char kScreenshotToolbarFavoritesKey[] = "screenshotToolbarQuickTools";
inline constexpr char kScreenshotConfirmActionKey[] = "screenshotConfirmAction";
inline constexpr char kStickersKey[] = "stickers";
inline constexpr char kRecordingDelayKey[] = "recordingDelay";
inline constexpr char kRecordingClickEffectEnabledKey[] = "recordingClickEffectEnabled";
inline constexpr char kCopyFailedError[] = "copy_failed";
inline constexpr char kStaleCaptureError[] = "stale_capture";
inline constexpr char kOcrFailedError[] = "ocr_failed";
inline constexpr char kCaptureFailedError[] = "capture_failed";
inline constexpr char kDiagonalDown[] = "nwse";
inline constexpr char kDiagonalUp[] = "nesw";

inline constexpr char kScrollManual[] = "manual";
inline constexpr char kScrollBar[] = "bar";
inline constexpr char kScrollKeys[] = "keys";
inline constexpr char kScrollWait[] = "wait";
inline constexpr char kScrollAdvance[] = "scroll";
inline constexpr char kScrollRewind[] = "rewind";
inline constexpr char kScrollBottom[] = "bottom";
inline constexpr char kScrollUnsupported[] = "unsupported";

inline constexpr char kExportMP4[] = "mp4";
inline constexpr char kExportGIF[] = "gif";
inline constexpr char kExportAPNG[] = "apng";

inline constexpr char kCaptureEntrypoint[] = "captureMain";
inline constexpr char kRecordingCapability[] = "recording";
inline constexpr char kLiveCapability[] = "liveTranslation";
inline constexpr char kRecordingClickEffectKey[] = "recordingClickEffect";
inline constexpr char kScrollCaptureModeKey[] = "scrollCaptureMode";
inline constexpr char kGifFramesPerSecondKey[] = "gifFramesPerSecond";
inline constexpr char kGifMaximumWidthKey[] = "gifMaximumWidth";
inline constexpr char kLiveRecordingKey[] = "liveRecording";
inline constexpr char kScrollAutomatic[] = "automatic";
inline constexpr char kTargetRegion[] = "region";
inline constexpr char kTargetApplication[] = "application";
inline constexpr char kTargetDisplay[] = "display";
inline constexpr char kPhaseIdle[] = "idle";
inline constexpr char kPhasePreparing[] = "preparing";
inline constexpr char kPhaseRecording[] = "recording";
inline constexpr char kPhasePausing[] = "pausing";
inline constexpr char kPhasePaused[] = "paused";
inline constexpr char kPhaseFinalizing[] = "finalizing";
inline constexpr char kPhaseScrolling[] = "scrolling";
inline constexpr char kPhaseImageReady[] = "imageReady";
inline constexpr char kPhaseVideoReady[] = "videoReady";
inline constexpr char kPhaseConverting[] = "converting";
inline constexpr char kPhaseFailed[] = "failed";
inline constexpr char kEffectOptical[] = "optical";
inline constexpr char kEffectLiquid[] = "liquid";
inline constexpr char kEffectSpotlight[] = "spotlight";
inline constexpr char kEffectPrism[] = "prism";
inline constexpr char kEffectMinimal[] = "minimal";
inline constexpr char kEffectSystem[] = "system";

inline constexpr char kLiveStart[] = "start";
inline constexpr char kLivePause[] = "pause";
inline constexpr char kLiveResume[] = "resume";
inline constexpr char kLiveEnd[] = "end";
inline constexpr char kLiveDiscard[] = "discard";
inline constexpr char kLiveFailed[] = "captureFailed";
inline constexpr char kLiveRunning[] = "running";

inline constexpr char kMcpCapability[] = "mcp";
inline constexpr char kMcpControlModeKey[] = "mcpControlMode";
inline constexpr char kMcpPreviewRateKey[] = "mcpPreviewFrameRate";
inline constexpr char kMcpUnavailableError[] = "mcp_unavailable";

inline constexpr char kPasteTargetPaste[] = "paste";
inline constexpr char kPasteTargetSearch[] = "search";
inline constexpr char kPasteTargetFocusCandidate[] = "focusCandidate";
inline constexpr char kNoWritableInputMessage[] = "没有可写入的输入框，未替换原文。";
inline constexpr char kSecureInputMessage[] = "安全输入已开启，未替换原文。";
inline constexpr char kInputEndedMessage[] = "输入已结束，未替换原文。";
inline constexpr char kSourceChangedMessage[] = "来源应用已切换，未替换原文。";
inline constexpr char kClipboardFailedMessage[] = "无法写入剪贴板，未替换原文。";
inline constexpr char kSettingsEntrypoint[] = "settingsMain";
inline constexpr char kHistoryEntrypoint[] = "historyMain";

inline constexpr char kUpdaterUnavailableError[] = "updater_unavailable";
inline constexpr char kBadArgsError[] = "bad_args";
inline constexpr char kBadSettingsError[] = "bad_settings";
inline constexpr char kSettingsFailedError[] = "settings_failed";
inline constexpr char kRollbackFailedError[] = "rollback_failed";
inline constexpr char kCredentialsFailedError[] = "keychain_failed";
inline constexpr char kDetectFailedError[] = "detect_failed";
inline constexpr char kSaveFailedError[] = "save_failed";
inline constexpr char kSpeechFailedError[] = "speech_failed";
inline constexpr char kShortcutInvalidError[] = "shortcut_invalid";

inline constexpr char kHotkeyGesture[] = "hotkey";
inline constexpr char kInputHotkeyGesture[] = "inputHotkey";
inline constexpr char kSelectAllGesture[] = "selectAll";
inline constexpr char kKeyboardGesture[] = "keyboard";
inline constexpr char kSecureFieldFailure[] = "secureField";
inline constexpr char kPointerDownKind[] = "down";
inline constexpr char kPointerUpKind[] = "up";
inline constexpr char kEscapeKeyName[] = "Escape";
inline constexpr unsigned long long kSyntheticEventTag = 0x5452534E;

inline constexpr char kSystemLanguageKey[] = "systemLanguage";
inline constexpr char kAutomaticKey[] = "automatic";
inline constexpr char kExcludedAppsKey[] = "excludedApps";
inline constexpr char kAppVersionKey[] = "appVersion";
inline constexpr char kLoginNeedsApprovalKey[] = "loginNeedsApproval";
inline constexpr char kLaunchAtLoginKey[] = "launchAtLogin";
inline constexpr char kGlassAppearanceKey[] = "glassAppearance";
inline constexpr char kGlassOpacityKey[] = "glassOpacity";
inline constexpr char kAccentColorKey[] = "accentColor";
inline constexpr char kAccentForegroundKey[] = "accentForeground";
inline constexpr char kAccentLightKey[] = "accentLight";
inline constexpr char kAccentDarkKey[] = "accentDark";
inline constexpr char kFontSetKey[] = "fontSet";
inline constexpr char kFontsDirectoryKey[] = "fontsDirectory";
inline constexpr char kFontStateKey[] = "fontState";
inline constexpr char kGlassMaterialKey[] = "glassMaterial";
inline constexpr char kPrefersOpaqueGlassKey[] = "prefersOpaqueGlass";

inline constexpr char kAppearanceDark[] = "dark";
inline constexpr char kAppearanceLight[] = "light";
inline constexpr char kGlassMaterialAcrylic[] = "acrylic";
inline constexpr char kGlassMaterialOpaque[] = "opaque";
inline constexpr unsigned long kAcrylicMinimumBuild = 22621;

inline constexpr char kAppearanceSystem[] = "system";
inline constexpr char kAccentForegroundAuto[] = "auto";
inline constexpr char kFontSetFallback[] = "neutral";
inline constexpr double kGlassOpacityFallback = 0.8;
inline constexpr double kGlassOpacityMinimum = 0.2;
inline constexpr double kGlassOpacityMaximum = 0.9;
inline constexpr double kAccentCustomDarkLift = 0.35;

inline constexpr wchar_t kDataDirectoryName[] = L"TranSnap";
inline constexpr wchar_t kPreferencesFile[] = L"preferences.json";
inline constexpr wchar_t kAcknowledgeButton[] = L"好";
inline constexpr wchar_t kQuitButton[] = L"退出";
inline constexpr wchar_t kRecordingClipboardDirectoryName[] = L"TranSnap-Clipboard";
inline constexpr wchar_t kFontsDirectoryName[] = L"Fonts";
inline constexpr wchar_t kCredentialTargetPrefix[] = L"TranSnap/credentials/";
inline constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
inline constexpr wchar_t kRunValue[] = L"TranSnap";
inline constexpr char kUninstallOptionsArgument[] = "--uninstall-options";
inline constexpr wchar_t kControlLogFile[] = L"control.log";
inline constexpr char kLaunchedAtLoginArgument[] = "--launched-at-login";
inline constexpr wchar_t kInstanceMutex[] = L"Local\\TranSnapInstance";
inline constexpr wchar_t kOpenSettingsMessage[] = L"TranSnapOpenSettings";

}

namespace mcp {

inline constexpr char kApp[] = "app";
inline constexpr char kCapture[] = "capture";
inline constexpr char kSnapshot[] = "snapshot";
inline constexpr char kAct[] = "act";
inline constexpr char kDrag[] = "drag";
inline constexpr char kOpen[] = "open";
inline constexpr char kQuit[] = "quit";
inline constexpr char kList[] = "list";
inline constexpr char kWindows[] = "windows";
inline constexpr char kDisplays[] = "displays";
inline constexpr char kClick[] = "click";
inline constexpr char kType[] = "type_text";
inline constexpr char kKey[] = "press_key";
inline constexpr char kScroll[] = "scroll";
enum class Route { kProcess, kAccessibility, kMenu, kForeground };
inline constexpr char kModeOff[] = "off";
inline constexpr char kModeAsk[] = "ask";
inline constexpr char kModeFull[] = "full";
inline constexpr char kLow[] = "low";
inline constexpr char kStandard[] = "standard";
inline constexpr char kOutputImage[] = "image";
inline constexpr char kOutputText[] = "text";
inline constexpr char kOutputBoth[] = "both";
inline constexpr char kUp[] = "up";
inline constexpr char kDown[] = "down";
inline constexpr char kLeft[] = "left";
inline constexpr char kRight[] = "right";
inline constexpr char kInitialize[] = "initialize";
inline constexpr char kToolsList[] = "tools/list";
inline constexpr char kCall[] = "tools/call";
inline constexpr char kPing[] = "ping";
inline constexpr char kCancelled[] = "notifications/cancelled";
inline constexpr char kNotRunning[] = "TranSnap is not running.";
inline constexpr char kUntrusted[] = "Connection refused. Run TranSnap and its helper from the same installation directory and user session.";
inline constexpr char kDisabled[] = "Computer control is disabled in TranSnap settings.";
inline constexpr char kExpired[] = "The request was cancelled or the control session ended.";
inline constexpr char kUserBusy[] = "The user is using the computer. Retry shortly.";
inline constexpr char kInterrupted[] = "Interrupted by the user's input. Observe again before retrying.";
inline constexpr char kBlocked[] = "Access to this application is blocked.";
inline constexpr char kMinimized[] = "The target window is minimized. Only menu commands can operate on a minimized window.";
inline constexpr char kChanged[] = "The target window changed or could not be reached. Refresh its capture before retrying.";
inline constexpr char kNoText[] = "No text recognized.";
inline constexpr char kStale[] = "This element is stale. Run snapshot again.";
inline constexpr wchar_t kHelper[] = L"transnap-mcp.exe";
inline constexpr wchar_t kHost[] = L"TranSnap.exe";
inline constexpr wchar_t kPipePrefix[] = LR"(\\.\pipe\TranSnap.MCP.)";
inline constexpr char kServerName[] = "transnap";
inline constexpr char kSchema[] =
    R"json({"tools":[)json"
    R"json({"name":"app","description":"Open (background:false activates), quit gracefully or list. Window x/y use standard display pixels at the visible origin. Width/height use standard window capture pixels.",)json"
    R"json("inputSchema":{"type":"object","properties":{)json"
    R"json("action":{"type":"string","enum":["open","quit","list","windows","displays"]},)json"
    R"json("app":{"type":"string"},)json"
    R"json("background":{"type":"boolean","default":true},)json"
    R"json("return_screenshot":{"type":"boolean","default":false})json"
    R"json(},"required":["action"],"additionalProperties":false}},)json"
    R"json({"name":"capture","description":"Capture a display, window_id or native-res crop (display_index+x+y+width+height). Image token limits: low 512, standard 1568.",)json"
    R"json("inputSchema":{"type":"object","properties":{)json"
    R"json("display_index":{"type":"integer","minimum":0},)json"
    R"json("window_id":{"type":"integer","minimum":1},)json"
    R"json("x":{"type":"integer","minimum":0},)json"
    R"json("y":{"type":"integer","minimum":0},)json"
    R"json("width":{"type":"integer","minimum":1},)json"
    R"json("height":{"type":"integer","minimum":1},)json"
    R"json("reference_detail":{"type":"string","enum":["low","standard"],"default":"standard"},)json"
    R"json("output":{"type":"string","enum":["image","text","both"],"default":"image"},)json"
    R"json("detail":{"type":"string","enum":["low","standard"],"default":"standard"},)json"
    R"json("include_positions":{"type":"boolean","default":false})json"
    R"json(},"required":[],"additionalProperties":false}},)json"
    R"json({"name":"snapshot","description":"Get accessibility refs and standard-pixel bounds, or filter by role/text. Targets app, window_id, root ref or frontmost.",)json"
    R"json("inputSchema":{"type":"object","properties":{)json"
    R"json("app":{"type":"string"},)json"
    R"json("window_id":{"type":"integer","minimum":1},)json"
    R"json("root":{"type":"string"},)json"
    R"json("role":{"type":"string"},)json"
    R"json("text":{"type":"string"},)json"
    R"json("interactive_only":{"type":"boolean","default":true},)json"
    R"json("max_depth":{"type":"integer","minimum":1,"default":10,"description":"Clamped to 50"})json"
    R"json(},"required":[],"additionalProperties":false}},)json"
    R"json({"name":"act","description":"Prefer ref. For covered windows or image targets use window_id+x+y in window capture pixels. Use display_index+x+y for visible points. Keys target app focus.",)json"
    R"json("inputSchema":{"type":"object","properties":{)json"
    R"json("action":{"type":"string","enum":["click","type_text","press_key","scroll"]},)json"
    R"json("ref":{"type":"string"},)json"
    R"json("window_id":{"type":"integer","minimum":1},)json"
    R"json("display_index":{"type":"integer","minimum":0},)json"
    R"json("x":{"type":"integer","minimum":0},)json"
    R"json("y":{"type":"integer","minimum":0},)json"
    R"json("reference_detail":{"type":"string","enum":["low","standard"],"default":"standard"},)json"
    R"json("button":{"type":"string","enum":["left","right"],"default":"left"},)json"
    R"json("count":{"type":"integer","minimum":1,"maximum":2,"default":1},)json"
    R"json("text":{"type":"string","minLength":1},)json"
    R"json("keys":{"type":"string"},)json"
    R"json("app":{"type":"string"},)json"
    R"json("direction":{"type":"string","enum":["up","down","left","right"]},)json"
    R"json("amount":{"type":"integer","minimum":1,"maximum":1000,"default":3},)json"
    R"json("return_screenshot":{"type":"boolean","default":false})json"
    R"json(},"required":["action"],"additionalProperties":false}},)json"
    R"json({"name":"drag","description":"Drag in window_id capture pixels (including covered windows), or display_index pixels for visible points. Pass x,y,to_x,to_y or SVG path (MLHVQTCSAZ). Limits: 64 strokes, 2000 points.",)json"
    R"json("inputSchema":{"type":"object","properties":{)json"
    R"json("window_id":{"type":"integer","minimum":1},)json"
    R"json("display_index":{"type":"integer","minimum":0},)json"
    R"json("x":{"type":"integer","minimum":0},)json"
    R"json("y":{"type":"integer","minimum":0},)json"
    R"json("to_x":{"type":"integer","minimum":0},)json"
    R"json("to_y":{"type":"integer","minimum":0},)json"
    R"json("path":{"type":"string","minLength":1},)json"
    R"json("reference_detail":{"type":"string","enum":["low","standard"],"default":"standard"},)json"
    R"json("step_px":{"type":"integer","minimum":2,"maximum":50,"default":5},)json"
    R"json("step_delay_ms":{"type":"integer","minimum":0,"maximum":50,"default":3},)json"
    R"json("return_screenshot":{"type":"boolean","default":false})json"
    R"json(},"required":[],"additionalProperties":false}})json"
    R"json(]})json";

}

}

#endif
