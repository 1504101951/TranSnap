import Foundation
import Translation

@MainActor
final class TranslationSessionPool {
    struct Key: Equatable {
        let source: String
        let target: String
        let strategy: String
    }

    private let idleLimit = 4
    private var idle: [(key: Key, session: TranslationSession)] = []

    func withSession<Result>(
        for key: Key, fresh: Bool = false,
        _ operation: (TranslationSession) async throws -> Result
    ) async throws -> Result {
        let session: TranslationSession
        if !fresh, let index = idle.lastIndex(where: { $0.key == key }) {
            session = idle.remove(at: index).session
        } else {
            session = Self.makeSession(for: key)
        }
        let result = try await operation(session)
        try Task.checkCancellation()
        if idle.count == idleLimit { idle.removeFirst() }
        idle.append((key, session))
        return result
    }

    private static func makeSession(for key: Key) -> TranslationSession {
        let from = Locale.Language(identifier: key.source)
        let to = Locale.Language(identifier: key.target)
        guard #available(macOS 26.4, *) else {
            return TranslationSession(installedSource: from, target: to)
        }
        let preferred: TranslationSession.Strategy = key.strategy == AppConstants.systemTranslationHighFidelity
            ? .highFidelity
            : .lowLatency
        return TranslationSession(installedSource: from, target: to, preferredStrategy: preferred)
    }
}
