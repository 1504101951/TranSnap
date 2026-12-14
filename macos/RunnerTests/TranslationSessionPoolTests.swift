import Translation
import XCTest

@testable import TranSnap

final class TranslationSessionPoolTests: XCTestCase {
    private typealias Key = TranslationSessionPool.Key
    private let english = Key(source: "en", target: "zh-Hans", strategy: AppConstants.systemTranslationHighFidelity)

    @MainActor
    func testMatchingSessionsAreReusedOnlyAfterExclusiveUseEnds() async throws {
        let pool = TranslationSessionPool()
        let first = try await pool.withSession(for: english) { $0 }
        let second = try await pool.withSession(for: english) { active in
            XCTAssertTrue(active === first)
            return try await pool.withSession(for: english) { $0 }
        }
        XCTAssertFalse(first === second)
        let reused = try await pool.withSession(for: english) { $0 }
        XCTAssertTrue(reused === first || reused === second)
    }

    @MainActor
    func testLanguageAndStrategyPartitionIdleSessionsAndFreshRetryBypassesThem() async throws {
        let pool = TranslationSessionPool()
        let original = try await pool.withSession(for: english) { $0 }
        for key in [
            Key(source: "fr", target: english.target, strategy: english.strategy),
            Key(source: english.source, target: "fr", strategy: english.strategy),
            Key(source: english.source, target: english.target, strategy: "lowLatency"),
        ] {
            let different = try await pool.withSession(for: key) { $0 }
            XCTAssertFalse(different === original)
        }
        let retry = try await pool.withSession(for: english, fresh: true) { $0 }
        XCTAssertFalse(retry === original)
        let reused = try await pool.withSession(for: english) { $0 }
        XCTAssertTrue(reused === retry)
    }

    @MainActor
    func testFifthIdleSessionEvictsLeastRecentlyReturnedAcrossLanguages() async throws {
        let pool = TranslationSessionPool()
        let keys = ["en", "fr", "de", "es", "ja"].map {
            Key(source: $0, target: english.target, strategy: english.strategy)
        }
        var sessions = [TranslationSession]()
        for key in keys.prefix(4) {
            sessions.append(try await pool.withSession(for: key) { $0 })
        }
        let refreshed = try await pool.withSession(for: keys[0]) { $0 }
        XCTAssertTrue(refreshed === sessions[0])
        try await pool.withSession(for: keys[4]) { _ in }
        for index in [0, 2, 3] {
            let retained = try await pool.withSession(for: keys[index]) { $0 }
            XCTAssertTrue(retained === sessions[index])
        }
        let replacement = try await pool.withSession(for: keys[1]) { $0 }
        XCTAssertFalse(replacement === sessions[1])
    }

    @MainActor
    func testCancellationDiscardsBothThrownAndLateSuccessfulResults() async throws {
        let pool = TranslationSessionPool()
        for finishesLate in [false, true] {
            let original = try await pool.withSession(for: english) { $0 }
            let task = Task { @MainActor in
                try await pool.withSession(for: english) { session in
                    XCTAssertTrue(session === original)
                    withUnsafeCurrentTask { $0?.cancel() }
                    if !finishesLate { try Task.checkCancellation() }
                }
            }
            do {
                try await task.value
                XCTFail("已取消的请求不能交付结果")
            } catch is CancellationError {}
            let replacement = try await pool.withSession(for: english) { $0 }
            XCTAssertFalse(replacement === original)
        }
    }
}
