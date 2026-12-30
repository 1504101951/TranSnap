enum CapturePresentation {
    static let compactPhases: [CapturePhase] = [.preparing, .recording, .scrolling, .pausing, .paused, .finalizing]
    static let resultPhases: [CapturePhase] = [.videoReady, .converting, .imageReady]
    static let shadedPhases: [CapturePhase] = [.preparing, .recording, .scrolling, .pausing, .paused]
    static let scrollPhases: [CapturePhase] = [.scrolling, .pausing, .paused]
    static let playbackPhases: [CapturePhase] = [.videoReady, .converting]

    static func canStop(live: Bool, countingDown: Bool, phase: CapturePhase) -> Bool {
        live || countingDown || [.recording, .scrolling, .paused].contains(phase)
    }

    static func confirmsDiscard(phase: CapturePhase, kept: Bool) -> Bool {
        resultPhases.contains(phase) && !kept
    }

    static func hasPendingCapture(discarding: Bool, phase: CapturePhase) -> Bool {
        discarding || ![.idle, .failed].contains(phase)
    }

    static func preparationFinished(phase: CapturePhase, previous: CapturePhase) -> Bool {
        [.recording, .scrolling, .failed].contains(phase) || (phase == .idle && previous == .preparing)
    }

    static func hidden(live: Bool, phase: CapturePhase) -> Bool {
        !live && [.idle, .failed].contains(phase)
    }

    static func compact(live: Bool, phase: CapturePhase) -> Bool {
        live || compactPhases.contains(phase)
    }

    static func showsResult(live: Bool, phase: CapturePhase) -> Bool {
        !live && resultPhases.contains(phase)
    }

    static func showsMediaShade(shuttingDown: Bool, phase: CapturePhase) -> Bool {
        !shuttingDown && shadedPhases.contains(phase)
    }

    static func keepsScrollPreview(shuttingDown: Bool, phase: CapturePhase) -> Bool {
        !shuttingDown && scrollPhases.contains(phase)
    }

    static func flowsBorder(liveShade: Bool, regionRecording: Bool, phase: CapturePhase) -> Bool {
        !liveShade && regionRecording && [.recording, .pausing, .paused].contains(phase)
    }

    static func flowPaused(phase: CapturePhase) -> Bool {
        [.pausing, .paused].contains(phase)
    }

    static func liveRecording(phase: CapturePhase) -> Bool {
        [.preparing, .recording, .pausing, .paused].contains(phase)
    }
}
