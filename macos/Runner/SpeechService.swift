import AVFoundation

@MainActor
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private var playback: (utterance: AVSpeechUtterance, finish: () -> Void)?

    func speak(text: String, language: String, finish: @escaping () -> Void) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: language)
        playback = (utterance, finish)
        synthesizer.speak(utterance)
    }

    func stop() {
        guard let playing = playback else { return }
        playback = nil
        synthesizer.stopSpeaking(at: .immediate)
        playing.finish()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finished(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finished(utterance)
    }

    private nonisolated func finished(_ utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let playing = self.playback, ObjectIdentifier(playing.utterance) == id else { return }
            self.playback = nil
            playing.finish()
        }
    }

    nonisolated static func voice(for code: String) -> AVSpeechSynthesisVoice? {
        let language = Locale.Language(identifier: code)
        if let base = language.languageCode?.identifier, let region = language.maximalIdentifier.split(separator: "-").last,
           let voice = AVSpeechSynthesisVoice(language: "\(base)-\(region)") {
            return voice
        }
        return AVSpeechSynthesisVoice(language: code)
    }
}
