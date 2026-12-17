import AVFoundation
import Speech

final class SystemRecognition {
    private let module: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let sequence = AsyncStream<AnalyzerInput>.makeStream()
    private var reader: Task<String, Error>?

    static func catalog() async -> [String: String] {
        guard SpeechTranscriber.isAvailable else { return [:] }
        let locales = await SpeechTranscriber.supportedLocales
        return Dictionary(locales.map { locale in
            let code = locale.identifier(.bcp47)
            return (code, Locale.current.localizedString(forIdentifier: code) ?? code)
        }, uniquingKeysWith: { first, _ in first })
    }

    init(language: String, progressive: Bool,
         progress: @escaping @Sendable (String?, Double?) -> Void) async throws {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw SpeechProblem("系统不支持此识别语言。")
        }
        let module = SpeechTranscriber(locale: locale, preset: progressive ? .progressiveTranscription : .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            let label = Locale.current.localizedString(forIdentifier: language) ?? language
            let title = "正在下载\(label)语音模型"
            progress(title, 0)
            let update = request.progress.observe(\.fractionCompleted, options: [.new]) { value, _ in
                progress(title, value.fractionCompleted)
            }
            defer { update.invalidate() }
            try await request.downloadAndInstall()
            progress(nil, nil)
        }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: VoicePCM.speech)
        else { throw SpeechProblem("无法选择系统语音识别的采样格式。") }
        self.module = module
        self.format = format
        analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.prepareToAnalyze(in: format)
    }

    func start(result: (@Sendable (String, Bool) -> Void)? = nil,
               failure: @escaping @Sendable (String) -> Void) async throws {
        let results = module.results
        reader = Task {
            do {
                var transcript = ""
                for try await item in results {
                    try Task.checkCancellation()
                    let text = String(item.text.characters)
                    if let result {
                        result(text, item.isFinal)
                    } else if item.isFinal {
                        transcript += text
                    }
                }
                return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                if !Task.isCancelled { failure(error.localizedDescription) }
                throw error
            }
        }
        do {
            try await analyzer.start(inputSequence: sequence.stream)
        } catch {
            await cancel()
            throw error
        }
    }

    func add(_ data: Data) throws {
        let converted = try VoicePCM.convert(VoicePCM.input(data), to: format)
        sequence.continuation.yield(AnalyzerInput(buffer: converted))
    }

    func cancel() async {
        reader?.cancel()
        sequence.continuation.finish()
        await analyzer.cancelAndFinishNow()
    }

    static func transcribe(_ data: Data, language: String) async throws -> String {
        let session = try await SystemRecognition(language: language, progressive: false) { _, _ in }
        do {
            try await session.start(failure: { _ in })
            try session.add(data)
            session.sequence.continuation.finish()
            try await session.analyzer.finalizeAndFinishThroughEndOfInput()
            return try await session.reader!.value
        } catch {
            await session.cancel()
            throw error
        }
    }
}
