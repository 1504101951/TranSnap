import Foundation
import OSLog
import Translation

@MainActor
final class SystemTranslationService {
    private let pool = TranslationSessionPool()
    private var sessions: [String: TranslationSession] = [:]

    struct IncompleteResponse: Error {}

    private static let log = Logger(subsystem: "TranSnap", category: "SystemTranslation")

    func translate(
        requestId: String, texts: [String], source: String, target: String, strategy: String
    ) async throws -> [String] {
        defer { sessions[requestId] = nil }
        Self.log.notice("start id=\(requestId, privacy: .public) count=\(texts.count) \(source, privacy: .public)->\(target, privacy: .public)")
        let started = ContinuousClock.now
        do {
            let key = TranslationSessionPool.Key(source: source, target: target, strategy: strategy)
            let translations = try await translateWithRetry(requestId: requestId, texts: texts, key: key)
            Self.log.notice("end id=\(requestId, privacy: .public) ms=\(Self.milliseconds(since: started)) ok")
            return translations
        } catch {
            Self.log.notice("end id=\(requestId, privacy: .public) ms=\(Self.milliseconds(since: started)) error=\(String(describing: type(of: error)), privacy: .public)")
            throw error
        }
    }

    private func translateWithRetry(
        requestId: String, texts: [String], key: TranslationSessionPool.Key
    ) async throws -> [String] {
        func attempt(fresh: Bool) async throws -> [String] {
            try await pool.withSession(for: key, fresh: fresh) { session in
                sessions[requestId] = session
                let translations = try await Self.run(session: session, texts: texts)
                guard sessions.removeValue(forKey: requestId) === session else { throw CancellationError() }
                return translations
            }
        }

        do {
            return try await attempt(fresh: false)
        } catch {
            guard case TranslationError.notInstalled = error else { throw error }
            let status = await LanguageAvailability().status(
                from: Locale.Language(identifier: key.source), to: Locale.Language(identifier: key.target)
            )
            guard status == .installed else { throw error }
            guard sessions[requestId] != nil else { throw CancellationError() }
            return try await attempt(fresh: true)
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    private static func run(session: TranslationSession, texts: [String]) async throws -> [String] {
        let requests = texts.indices.map {
            TranslationSession.Request(sourceText: texts[$0], clientIdentifier: String($0))
        }
        let responses = try await session.translations(from: requests)
        var translations = [String?](repeating: nil, count: texts.count)
        for response in responses {
            guard let id = response.clientIdentifier, let index = Int(id), translations.indices.contains(index) else {
                continue
            }
            translations[index] = response.targetText
        }
        let complete = translations.compactMap { $0 }
        guard complete.count == texts.count else { throw IncompleteResponse() }
        return complete
    }

    func cancel(requestId: String) {
        sessions.removeValue(forKey: requestId)?.cancel()
    }

    nonisolated static func status(pairs: [[String]]) async -> [String] {
        let availability = LanguageAvailability()
        var statuses: [String] = []
        for pair in pairs {
            let status = await availability.status(
                from: Locale.Language(identifier: pair[0]), to: Locale.Language(identifier: pair[1])
            )
            switch status {
            case .installed:
                statuses.append(AppConstants.systemTranslationInstalled)
            case .supported:
                statuses.append(AppConstants.systemTranslationSupported)
            case .unsupported:
                statuses.append(AppConstants.systemTranslationUnsupported)
            @unknown default:
                statuses.append(AppConstants.systemTranslationUnsupported)
            }
        }
        return statuses
    }

    nonisolated static func errorCode(for error: Error) -> String {
        switch error {
        case TranslationError.notInstalled:
            return AppConstants.translationNotInstalledError
        case TranslationError.unsupportedSourceLanguage,
             TranslationError.unsupportedTargetLanguage,
             TranslationError.unsupportedLanguagePairing:
            return AppConstants.translationUnsupportedError
        default:
            return AppConstants.translateFailedError
        }
    }
}
