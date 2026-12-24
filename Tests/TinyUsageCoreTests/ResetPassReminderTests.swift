import Foundation
import Security
import XCTest
@testable import TinyUsageCore

final class ResetPassReminderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func card(_ name: String, hours: [Double], email: String? = nil) -> ServiceStatus {
        ServiceStatus(name: name, iconName: "claude", sessionResetAt: nil, weeklyResetAt: nil,
                      models: hours.map {
                          ModelStatus(name: "pass", remainingPercent: 0, resetAt: now.addingTimeInterval($0 * 3600), valueText: "",
                                      groupLabel: ModelStatus.renewalCreditGroup)
                      } + [ModelStatus(name: "Fable", remainingPercent: 5, resetAt: now.addingTimeInterval(3600))],
                      isAvailable: true, statusNote: nil, account: email.map { AccountInfo(email: $0, id: $0) })
    }

    func testTellsOnceOfPassesLapsingWithinADay() {
        let cards = [card("Claude", hours: [5, 5, 23, 25, -1], email: "alex@example.com"), card("Codex", hours: [48])]
        let notices = ResetPassReminder.due(in: cards, told: [:], now: now)
        XCTAssertEqual(notices.map(\.count), [2, 1])
        XCTAssertEqual(notices.first?.expiresAt, now.addingTimeInterval(5 * 3600))
        XCTAssertEqual(notices.first?.title, "Claude (alex@example.com)")
        XCTAssertEqual(ResetPassReminder.due(in: cards, told: [:], now: now, hideEmail: true).first?.title, "Claude (a****.com)")

        let told = Dictionary(uniqueKeysWithValues: notices.map { ($0.id, $0.expiresAt.timeIntervalSince1970) })
        XCTAssertEqual(ResetPassReminder.due(in: cards, told: told, now: now.addingTimeInterval(60)), [])
        // The pass after them is told of when its own day comes.
        XCTAssertEqual(ResetPassReminder.due(in: cards, told: told, now: now.addingTimeInterval(2 * 3600)).map(\.count), [1])
    }

    func testALapsedGrantIsToldFromOneNeverGiven() throws {
        let suite = "tinyusage.grant.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func note(_ status: OSStatus, cached: Bool = false) -> Bool {
            ClaudeAuthorization.note(status, hadReading: { cached }, in: defaults)
            return ClaudeAuthorization.hasLapsed(in: defaults)
        }
        XCTAssertFalse(note(errSecInteractionNotAllowed))               // never granted: the usual offer stands
        XCTAssertFalse(note(errSecSuccess))
        XCTAssertTrue(note(errSecAuthFailed))                           // a new build, a new signature
        XCTAssertFalse(note(errSecSuccess))                             // authorized again
        XCTAssertTrue(note(errSecInteractionNotAllowed))
        XCTAssertFalse(note(errSecItemNotFound))                        // Claude.app removed
        defaults.removePersistentDomain(forName: suite)
        XCTAssertTrue(note(errSecInteractionNotAllowed, cached: true))  // granted before this was recorded
    }
}
