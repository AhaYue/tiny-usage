import Foundation
import XCTest
@testable import TinyUsageCore

final class CommandCodeTests: XCTestCase {
    private let credits = Data(#"""
    {"credits":{"belowThreshold":false,"creditThreshold":0,"monthlyCredits":8.6640984066,"purchasedCredits":0,"freeCredits":0},
     "windowLimits":{"limited":true,"exceeded":null,
       "fiveHour":{"used":0.00051782,"cap":3,"exceeded":false,"resetAt":1797609377936},
       "weekly":{"used":1.3359015934,"cap":6,"exceeded":false,"resetAt":1798113554403}}}
    """#.utf8)
    private let subscription = Data(#"""
    {"success":true,"data":{"status":"active","cancelAtPeriodEnd":false,
     "currentPeriodStart":"2026-12-13T12:49:17.000Z","currentPeriodEnd":"2027-01-13T12:49:17.000Z","planId":"individual-go-v1"}}
    """#.utf8)
    private let whoami = Data(#"{"success":true,"user":{"id":"user-fixture","email":"alex@example.com"},"org":null}"#.utf8)

    func testReadsWindowsCreditsPlanAndPeriod() throws {
        let reading = try XCTUnwrap(CommandCodeUsage.parse(credits: credits, subscription: subscription, whoami: whoami))
        XCTAssertEqual(reading.fiveHour?.remaining, 100)
        XCTAssertEqual(reading.fiveHour?.resetAt, Date(timeIntervalSince1970: 1_797_609_377.936))
        XCTAssertEqual(reading.weekly?.remaining, 78)  // 1.336 of 6 used
        XCTAssertEqual(reading.plan, "Go")
        XCTAssertEqual(reading.planCredits, 10)
        XCTAssertEqual(reading.creditsRemainingPercent, 87)
        XCTAssertEqual(reading.periodEnd, LiveUsageDataSource().parseISO8601("2027-01-13T12:49:17.000Z"))
        XCTAssertEqual(reading.email, "alex@example.com")

        let card = LiveUsageDataSource().commandCodeStatus(reading)
        XCTAssertEqual(card.sessionRemainingPercent, 100)
        XCTAssertEqual(card.weeklyRemainingPercent, 78)
        XCTAssertEqual(card.monthlyRemainingPercent, 87)
        XCTAssertEqual(card.monthlyResetAt, reading.periodEnd)
        XCTAssertEqual(card.account?.plan, "Go")
        let rows = card.models.map(\.name)
        XCTAssertEqual(rows, [ModelStatus.commandCodeCreditsRow, ModelStatus.commandCodeValidUntilRow])
        XCTAssertEqual(card.models.first?.valueText, "8.66 / 10")
        XCTAssertFalse(card.models.contains(where: \.isLow))
        XCTAssertEqual(card.models.last?.displayValueRowText,
                       reading.periodEnd?.formatted(.dateTime.month(.abbreviated).day()))
    }

    func testAnUnusedWindowHasNoReset() throws {
        let unused = Data(#"{"windowLimits":{"fiveHour":{"used":0,"cap":3,"resetAt":0},"weekly":{"used":1,"cap":6,"resetAt":1798113554403}}}"#.utf8)
        let reading = try XCTUnwrap(CommandCodeUsage.parse(credits: unused, subscription: nil, whoami: nil))
        XCTAssertEqual(reading.fiveHour?.remaining, 100)
        XCTAssertNil(reading.fiveHour?.resetAt)
        XCTAssertNotNil(reading.weekly?.resetAt)
    }

    func testPlanMatchingAndMissingPieces() throws {
        XCTAssertEqual(CommandCodeUsage.planKey("individual-goat-v2"), "individual-goat")
        XCTAssertEqual(CommandCodeUsage.planKey("INDIVIDUAL_PRO_V1"), "individual-pro-v1")
        XCTAssertNil(CommandCodeUsage.planKey("enterprise"))
        XCTAssertNil(CommandCodeUsage.planKey(nil))

        // No subscription: the windows and the balance still show, without a plan total or end date.
        let reading = try XCTUnwrap(CommandCodeUsage.parse(credits: credits, subscription: nil, whoami: nil))
        XCTAssertNil(reading.plan)
        XCTAssertNil(reading.creditsRemainingPercent)
        XCTAssertNil(reading.periodEnd)
        let card = LiveUsageDataSource().commandCodeStatus(reading)
        XCTAssertNil(card.monthlyRemainingPercent)
        XCTAssertEqual(card.models.map(\.valueText), ["8.66"])

        XCTAssertNil(CommandCodeUsage.parse(credits: Data(#"{"credits":{}}"#.utf8), subscription: nil, whoami: nil))
        XCTAssertNil(CommandCodeUsage.parse(credits: Data("<html>".utf8), subscription: nil, whoami: nil))
    }

    func testLowCreditsAreFlaggedUnlessCreditsWereBought() throws {
        let low = Data(#"{"credits":{"monthlyCredits":0.5,"purchasedCredits":0}}"#.utf8)
        let reading = try XCTUnwrap(CommandCodeUsage.parse(credits: low, subscription: subscription, whoami: nil))
        XCTAssertEqual(LiveUsageDataSource().commandCodeStatus(reading).models.first?.isLow, true)

        let topped = Data(#"{"credits":{"monthlyCredits":0.5,"purchasedCredits":20}}"#.utf8)
        let toppedReading = try XCTUnwrap(CommandCodeUsage.parse(credits: topped, subscription: subscription, whoami: nil))
        let card = LiveUsageDataSource().commandCodeStatus(toppedReading)
        XCTAssertEqual(card.models.first?.isLow, false)
        XCTAssertTrue(card.models.contains { $0.name == ModelStatus.commandCodePurchasedRow && $0.valueText == "20" })
    }

    func testFetchSendsTheKeyAsBearerAndAsksTheOrganization() async throws {
        let seen = Requests()
        let (credits, subscription) = (self.credits, self.subscription)
        let who = Data(#"{"user":{"id":"u"},"org":{"id":"org-fixture"}}"#.utf8)
        let result = await CommandCodeUsage.fetch(key: "cc-fixture-key") { request in
            await seen.add(request)
            let path = request.url!.path
            let body = path.hasSuffix("whoami") ? who : path.hasSuffix("credits") ? credits : subscription
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard case .reading = result else { return XCTFail("\(result)") }
        let requests = await seen.all
        XCTAssertEqual(Set(requests.map(\.url!.path)),
                       ["/alpha/whoami", "/alpha/billing/credits", "/alpha/billing/subscriptions"])
        for request in requests {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer cc-fixture-key")
            XCTAssertEqual(request.httpMethod ?? "GET", "GET")
            XCTAssertFalse(request.url!.absoluteString.contains("cc-fixture-key"))
            if !request.url!.path.hasSuffix("whoami") {
                XCTAssertEqual(request.url!.query, "orgId=org-fixture")
            }
        }
    }

    func testFailures() async {
        for (code, headers, expected): (Int, [String: String], CommandCodeUsage.Result) in [
            (401, [:], .failed(note: CommandCodeUsage.rejectedKeyNote)),
            (403, [:], .failed(note: CommandCodeUsage.rejectedKeyNote)),
            (429, ["Retry-After": "57"], .failed(note: CommandCodeUsage.unavailableNote, cooldown: 57)),
            (429, [:], .failed(note: CommandCodeUsage.unavailableNote, cooldown: 900)),
            (500, [:], .failed(note: CommandCodeUsage.unavailableNote)),
        ] {
            let actual = await CommandCodeUsage.fetch(key: "cc-fixture-key") { request in
                (Data(), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!)
            }
            XCTAssertEqual(actual, expected, "HTTP \(code)")
        }
        let offline = await CommandCodeUsage.fetch(key: "cc-fixture-key") { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(offline, .failed(note: CommandCodeUsage.unavailableNote))
    }

    func testReusesTheCLIKeyAndTellsKeysApart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("auth.json")
        try Data(#"{"apiKey":"  cc-first \n","userId":"u"}"#.utf8).write(to: file)
        XCTAssertEqual(try CommandCodeConfiguration.reusableKey(at: file), "cc-first")
        try Data(#"{"userId":"u"}"#.utf8).write(to: file)
        XCTAssertNil(try CommandCodeConfiguration.reusableKey(at: file))

        let id = CommandCodeConfiguration.sourceID(mode: .reuse, key: "cc-first")
        XCTAssertNotEqual(id, CommandCodeConfiguration.sourceID(mode: .reuse, key: "cc-second"))
        XCTAssertNotEqual(id, CommandCodeConfiguration.sourceID(mode: .personalKey, key: "cc-first"))
        XCTAssertFalse(id.contains("cc-first"))
    }

    func testTestRunsStayDisconnected() async {
        XCTAssertEqual(CommandCodeConfiguration.mode, .disabled)
        XCTAssertNil(LiveUsageDataSource().commandCodeCachedStatus())
        let fetched = await LiveUsageDataSource().fetchCommandCode()
        XCTAssertNil(fetched)
        XCTAssertThrowsError(try CommandCodeConfiguration.setMode(.personalKey, personalKey: "cc-fixture-key"))
    }

    func testSecretFilesAreReadableOnlyByTheUser() throws {
        let name = "secret-\(UUID().uuidString)"
        defer { try? LocalSecretFile.remove(name) }
        try LocalSecretFile.write("first", to: name)
        try LocalSecretFile.write("second", to: name)
        XCTAssertEqual(LocalSecretFile.read(name), "second")
        let mode = try FileManager.default.attributesOfItem(atPath: LocalSecretFile.url(name).path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        try LocalSecretFile.remove(name)
        XCTAssertFalse(LocalSecretFile.exists(name))
        XCTAssertNoThrow(try LocalSecretFile.remove(name))
    }
}

private actor Requests {
    var all: [URLRequest] = []
    func add(_ request: URLRequest) { all.append(request) }
}
