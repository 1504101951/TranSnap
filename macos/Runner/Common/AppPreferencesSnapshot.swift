import Foundation

struct AppPreferencesSnapshot {
    let raw: [String: Any]

    static var current: AppPreferencesSnapshot {
        AppPreferencesSnapshot(raw: AppPreferences.current)
    }

    var automatic: Bool {
        raw[AppConstants.automaticKey] as? Bool ?? false
    }

    var excludedApps: Set<String> {
        (raw[AppConstants.excludedAppsKey] as? [String: String]).map { Set($0.keys) } ?? []
    }

    var mcpControlMode: MCPControlMode {
        (raw[AppConstants.mcpControlModeKey] as? String).flatMap(MCPControlMode.init(rawValue:)) ?? .off
    }

    var mcpPreviewFrameRate: Int {
        guard let rate = raw[AppConstants.mcpPreviewFrameRateKey] as? Int,
              AppConstants.mcpPreviewFrameRates.contains(rate) else { return AppConstants.mcpDefaultPreviewFrameRate }
        return rate
    }

    var liveRecording: Bool {
        raw[AppConstants.liveRecordingKey] as? Bool ?? true
    }

    var screenshotIncludesCursor: Bool {
        raw[AppConstants.screenshotIncludesCursorKey] as? Bool == true
    }

    var scrollCaptureMode: ScrollCaptureMode {
        (raw[AppConstants.scrollCaptureModeKey] as? String).flatMap(ScrollCaptureMode.init(rawValue:)) ?? .manual
    }

    var gifFramesPerSecond: Int {
        raw[AppConstants.gifFramesPerSecondKey] as? Int ?? 10
    }

    var gifMaximumWidth: Int? {
        raw[AppConstants.gifMaximumWidthKey] as? Int
    }

    var toolbarPayload: [String: Any] {
        let keys = Set([
            AppConstants.screenshotToolbarColumnsKey,
            AppConstants.screenshotToolbarChildrenKey,
            AppConstants.screenshotToolbarHiddenKey,
            AppConstants.screenshotShapeModesKey,
            AppConstants.screenshotToolbarFavoritesKey,
            AppConstants.screenshotDrawingKey,
            AppConstants.screenshotConfirmActionKey,
            AppConstants.recordingDelayKey,
            AppConstants.recordingClickEffectEnabledKey,
            AppConstants.stickersKey,
        ])
        return raw.filter { keys.contains($0.key) }
    }
}
