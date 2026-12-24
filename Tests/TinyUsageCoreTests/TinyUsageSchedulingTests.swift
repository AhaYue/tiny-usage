import Foundation
import XCTest
@testable import TinyUsageCore

final class TinyUsageSchedulingTests: XCTestCase {
    func testRetryAfterAndPersistedCooldown() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(AdaptiveUsageSchedule.retryAfter("120", now: now), 120)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        XCTAssertEqual(AdaptiveUsageSchedule.retryAfter(formatter.string(from: now.addingTimeInterval(300)), now: now), 300)
        let suite = "tinyusage.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var schedule = AdaptiveUsageSchedule(defaults: defaults)
        let card = ServiceStatus(name: "Codex", iconName: "codex", sessionResetAt: nil, weeklyResetAt: nil, models: [], isAvailable: false, statusNote: nil, cooldownHint: 300)
        schedule.record(card, now: now)
        let restored = AdaptiveUsageSchedule(defaults: defaults)
        XCTAssertTrue(restored.skipped(now: now.addingTimeInterval(10), manual: true).contains("Codex"))
        XCTAssertFalse(restored.skipped(now: now.addingTimeInterval(301), manual: true).contains("Codex"))
    }

    private func schedule(_ body: (inout AdaptiveUsageSchedule) throws -> Void) rethrows {
        let suite = "tinyusage.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var schedule = AdaptiveUsageSchedule(defaults: defaults)
        try body(&schedule)
    }

    private func card(_ percent: Int?, _ name: String = "Codex", stale: Bool = false) -> ServiceStatus {
        ServiceStatus(name: name, iconName: "codex", sessionResetAt: nil, weeklyResetAt: nil,
                      sessionRemainingPercent: percent, models: [], isAvailable: percent != nil, statusNote: nil, isStale: stale)
    }

    func testRefusedLoginHoldsBackTheBackgroundButNotTheUser() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), soon = now.addingTimeInterval(60)
        schedule { schedule in
            schedule.record(card(nil).withCooldownHint(1800, loginRejected: true), now: now)
            XCTAssertTrue(schedule.skipped(now: soon, manual: false).contains("Codex"))
            XCTAssertFalse(schedule.skipped(now: soon, manual: true).contains("Codex"))
            // Signed in again: the background carries on too.
            schedule.record(card(50).withCooldownHint(0), now: soon)
            XCTAssertFalse(schedule.skipped(now: soon.addingTimeInterval(121), manual: false).contains("Codex"))
            // A rate limit after a refusal holds for the user as well.
            schedule.record(card(nil).withCooldownHint(1800, loginRejected: true), now: soon)
            schedule.record(card(nil).withCooldownHint(900), now: soon)
            XCTAssertTrue(schedule.skipped(now: soon.addingTimeInterval(60), manual: true).contains("Codex"))
        }
    }

    func testFirstFailureIsRetriedSoonThenBacksOff() {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        schedule { schedule in
            // Idle overnight: the interval has grown to its ceiling.
            for _ in 0..<6 { schedule.record(card(80), now: now); now += 1801 }
            schedule.record(card(80), now: now)
            XCTAssertTrue(schedule.skipped(now: now.addingTimeInterval(1700), manual: false).contains("Codex"))
            // Woken with no network yet: the next try is two minutes away, not thirty.
            now += 1801
            schedule.record(card(80, stale: true), now: now)
            XCTAssertFalse(schedule.skipped(now: now.addingTimeInterval(121), manual: false).contains("Codex"))
            // Still failing: back off as before.
            schedule.record(card(80, stale: true), now: now)
            XCTAssertTrue(schedule.skipped(now: now.addingTimeInterval(121), manual: false).contains("Codex"))
        }
    }

    func testAntigravityIsNeverReadMoreOftenThanEveryTenMinutes() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        schedule { schedule in
            for name in ["Antigravity", "Antigravity 1"] {
                schedule.record(card(80, name), now: now)
                XCTAssertTrue(schedule.skipped(now: now.addingTimeInterval(590), manual: false).contains(name))
                XCTAssertFalse(schedule.skipped(now: now.addingTimeInterval(601), manual: false).contains(name))
                XCTAssertFalse(schedule.skipped(now: now.addingTimeInterval(1), manual: true).contains(name))
            }
        }
    }

    func testManualRefreshRetriesRefusedEndpointsButNotRateLimitedOnes() async throws {
        let suite = "tinyusage.backoff.test.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let now = Date()
        func answer(_ code: Int) throws -> HTTPURLResponse {
            try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://example.test")!, statusCode: code, httpVersion: nil, headerFields: nil))
        }
        let first = EndpointBackoff(suiteName: suite)
        await first.record(try answer(401), key: "refused", now: now)
        await first.record(try answer(429), key: "limited", now: now)
        let restored = EndpointBackoff(suiteName: suite)
        let before = await restored.remaining("refused", now: now)
        XCTAssertGreaterThan(before, 0)
        await restored.retryRejected()
        let refused = await restored.remaining("refused", now: now), limited = await restored.remaining("limited", now: now)
        XCTAssertEqual(refused, 0)
        XCTAssertGreaterThan(limited, 0)
    }

    func testCodexSkipsRecordsWithoutAnyWindow() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let reset = Int(Date().addingTimeInterval(3600).timeIntervalSince1970)
        func record(_ limits: String) -> String {
            #"{"timestamp":"\#(ISO8601DateFormatter().string(from: Date()))","type":"event_msg","payload":{"type":"token_count","rate_limits":\#(limits)}}"#
        }
        let lines = [record(#"{"limit_id":"codex","primary":{"used_percent":40,"window_minutes":300,"resets_at":\#(reset)}}"#),
                     record(#"{"limit_id":"premium","primary":null,"secondary":null}"#)]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dir.appendingPathComponent("a.jsonl"))
        XCTAssertEqual(LiveUsageDataSource().fetchCodexLocalSessions(name: "Codex", home: home).sessionRemainingPercent, 60)
    }

    func testHookOmitsMissingWindow() {
        let source = LiveUsageDataSource()
        let hook = LiveUsageDataSource.parseHookRateLimits(["rate_limits": ["five_hour": ["used_percentage": 20.0]]])!
        let status = source.claudeCardFromHook(hook)
        XCTAssertEqual(status.sessionRemainingPercent, 80)
        XCTAssertNil(status.weeklyRemainingPercent)
    }

    func testHookPreservesCachedResetCredits() throws {
        let source = LiveUsageDataSource()
        let expiry = Date().addingTimeInterval(86400)
        let iso = ISO8601DateFormatter().string(from: expiry)
        let cache: [String: Any] = ["cedar_ember": ["grants": [["resets_left": 1, "ends_at": iso]]]]
        source.writeClaudeUsageCache(try JSONSerialization.data(withJSONObject: cache))
        defer { try? FileManager.default.removeItem(at: LiveUsageDataSource.supportDirectory.appendingPathComponent("claude_usage.json")) }
        let hook = LiveUsageDataSource.parseHookRateLimits(["rate_limits": ["five_hour": ["used_percentage": 20.0]]])!
        let status = source.claudeCardFromHook(hook)
        XCTAssertEqual(status.models.count, 1)
        XCTAssertEqual(status.models.first?.resetAt?.timeIntervalSince1970 ?? 0, expiry.timeIntervalSince1970, accuracy: 1)
        XCTAssertNil(status.weeklyRemainingPercent)
    }

    func testExpiredSnapshotWindowIsUnknown() {
        let source = LiveUsageDataSource()
        let status = source.staleClassifiedCard(name: "Codex", iconName: "codex", sessionPct: 10, sessionReset: Date().addingTimeInterval(-1), weeklyPct: nil, weeklyReset: nil, models: [], freshNote: "snapshot", staleNote: "old")
        XCTAssertNil(status?.sessionRemainingPercent)
        XCTAssertEqual(status?.isStale, true)
    }

    func testCodexReadsBoundedTailAndClassifiesWeekly() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("test.jsonl")
        let timestamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3600))
        let reset = Int(Date().addingTimeInterval(86400).timeIntervalSince1970)
        let record = "{\"timestamp\":\"\(timestamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":25,\"window_minutes\":10080,\"resets_at\":\(reset)}}}}\n"
        var data = Data(repeating: 32, count: 2_000_000)
        data.append(Data("\n\(record)".utf8))
        try data.write(to: file)
        let status = LiveUsageDataSource().fetchCodexLocalSessions(name: "Codex", home: home)
        XCTAssertNil(status.sessionRemainingPercent)
        XCTAssertEqual(status.weeklyRemainingPercent, 75)
        XCTAssertEqual(status.isStale, true)
        XCTAssertNotNil(status.observedAt)
    }

    func testSlowRefreshModeIsNeverUndercutByChangedDataOrResets() throws {
        let suite = "tinyusage.schedule.mode.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var schedule = AdaptiveUsageSchedule(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func status(_ percent: Int) -> ServiceStatus {
            // A reset five minutes out: auto mode would wake for it, a 15-minute mode must not.
            ServiceStatus(name: "Codex", iconName: "codex", sessionResetAt: now.addingTimeInterval(300), weeklyResetAt: nil,
                          sessionRemainingPercent: percent, models: [], isAvailable: true, statusNote: nil)
        }
        schedule.record(status(80), now: now, mode: .every15)
        XCTAssertTrue(schedule.skipped(now: now.addingTimeInterval(600), manual: false).contains("Codex"))
        XCTAssertFalse(schedule.skipped(now: now.addingTimeInterval(901), manual: false).contains("Codex"))
        // Changed data snaps back to the floor — the 15-minute floor, not two minutes.
        schedule.record(status(70), now: now.addingTimeInterval(901), mode: .every15)
        XCTAssertTrue(schedule.skipped(now: now.addingTimeInterval(901 + 300), manual: false).contains("Codex"))
        // Manual refresh still goes through.
        XCTAssertFalse(schedule.skipped(now: now.addingTimeInterval(901 + 300), manual: true).contains("Codex"))

        var auto = AdaptiveUsageSchedule(defaults: defaults)
        auto.record(status(60), now: now, mode: .auto)
        XCTAssertFalse(auto.skipped(now: now.addingTimeInterval(303), manual: false).contains("Codex"))
    }

    func testRefreshModeTickPacing() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(RefreshMode.auto.tickShouldRefresh(lastRefresh: now.addingTimeInterval(-60), now: now))
        XCTAssertFalse(RefreshMode.every15.tickShouldRefresh(lastRefresh: now.addingTimeInterval(-600), now: now))
        XCTAssertTrue(RefreshMode.every15.tickShouldRefresh(lastRefresh: now.addingTimeInterval(-900), now: now))
        XCTAssertFalse(RefreshMode.manual.tickShouldRefresh(lastRefresh: nil, now: now))
        XCTAssertEqual(RefreshMode.manual.next, .auto)
    }
}
