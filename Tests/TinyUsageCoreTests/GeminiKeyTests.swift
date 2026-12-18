import Foundation
import XCTest
@testable import TinyUsageCore

final class GeminiKeyTests: XCTestCase {
    private let modelsResponse = Data(#"""
    {"models":[
      {"name":"models/gemini-3.5-flash","supportedGenerationMethods":["generateContent","countTokens"]},
      {"name":"models/text-embedding-005","supportedGenerationMethods":["embedContent"]},
      {"name":"models/gemini-4-neon","supportedGenerationMethods":["generateContent"]}
    ]}
    """#.utf8)

    private func respond(_ code: Int, _ body: Data = Data()) -> GeminiKeyProbe.Transport {
        { request in
            (body, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testParsesOnlyModelsThatGenerate() {
        XCTAssertEqual(GeminiKeyProbe.parseModels(modelsResponse), ["gemini-3.5-flash", "gemini-4-neon"])
        XCTAssertNil(GeminiKeyProbe.parseModels(Data("{}".utf8)))
        XCTAssertNil(GeminiKeyProbe.parseModels(Data("not json".utf8)))
    }

    func testListsModelsWithTheKeyInAHeaderNotTheURL() async throws {
        let key = "AQ.Afixture-not-a-real-key-7890"
        let seen = SentRequest()
        let body = modelsResponse
        let status = await GeminiKeyProbe.check(key: key) { request in
            await seen.set(request)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let sent = await seen.request
        let request = try XCTUnwrap(sent)
        XCTAssertEqual(request.httpMethod ?? "GET", "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), key)
        XCTAssertFalse(request.url!.absoluteString.contains(key))
        XCTAssertTrue(request.url!.path.hasSuffix("/v1beta/models"))

        XCTAssertEqual(status.state, .working)
        XCTAssertEqual(status.models, ["gemini-3.5-flash", "gemini-4-neon"])
        XCTAssertEqual(status.keyHint, "AQ.A••••7890")
        XCTAssertFalse(status.keyHint.contains("fixture"))
        XCTAssertNotNil(status.checkedAt)
    }

    func testRejectedKeys() async {
        let invalid = Data(#"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#.utf8)
        for (code, body) in [(400, invalid), (401, Data()), (403, Data())] {
            let status = await GeminiKeyProbe.check(key: "fixture-key-0000", transport: respond(code, body))
            XCTAssertEqual(status.state, .rejected, "HTTP \(code)")
            XCTAssertEqual(status.models, [])
        }
        // Some other bad request is not proof the key is wrong.
        let other = await GeminiKeyProbe.check(key: "fixture-key-0000",
                                               transport: respond(400, Data(#"{"error":{"status":"FAILED_PRECONDITION"}}"#.utf8)))
        XCTAssertEqual(other.state, .unreachable)
    }

    func testAnOutageKeepsTheLastModelsOfTheSameKey() async {
        let key = "fixture-key-0000"
        let working = await GeminiKeyProbe.check(key: key, transport: respond(200, modelsResponse))
        for transport in [respond(500), respond(429), respond(200, Data("{}".utf8)),
                          { _ in throw URLError(.notConnectedToInternet) } as GeminiKeyProbe.Transport] {
            let status = await GeminiKeyProbe.check(key: key, previous: working, transport: transport)
            XCTAssertEqual(status.state, .unreachable)
            XCTAssertEqual(status.models, working.models)
        }
        // Another key's models are never shown under this one.
        let replaced = await GeminiKeyProbe.check(key: "another-key-1111", previous: working, transport: respond(500))
        XCTAssertEqual(replaced.models, [])
    }

    func testKeyValidationAndHint() {
        XCTAssertEqual(GeminiKeyConfiguration.validKey("  AIzaFixture\n"), "AIzaFixture")
        XCTAssertNil(GeminiKeyConfiguration.validKey("   "))
        XCTAssertNil(GeminiKeyConfiguration.validKey("has space"))
        XCTAssertEqual(GeminiKeyConfiguration.hint(for: "short"), "••••••••")
        XCTAssertNotEqual(GeminiKeyConfiguration.keyID("a"), GeminiKeyConfiguration.keyID("b"))
    }

    func testTestRunsNeverTouchTheKeychain() {
        XCTAssertFalse(GeminiKeyConfiguration.isConfigured)
        XCTAssertNil(GeminiKeyConfiguration.key())
        XCTAssertThrowsError(try GeminiKeyConfiguration.save("fixture-key-0000"))
    }

    func testSnapshotRoundTripHoldsNoKey() throws {
        let status = GeminiKeyStatus(state: .working, models: ["gemini-3.5-flash"], checkedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                     keyHint: "AQ.A••••7890", keyID: GeminiKeyConfiguration.keyID("AQ.Afixture-not-a-real-key-7890"))
        status.save()
        defer { try? FileManager.default.removeItem(at: GeminiKeyStatus.snapshotURL) }
        XCTAssertEqual(GeminiKeyStatus.load(), status)
        let written = try String(contentsOf: GeminiKeyStatus.snapshotURL, encoding: .utf8)
        XCTAssertFalse(written.contains("fixture-key"))
    }

    func testManualBalanceKeepsItsDateUntilTheAmountChanges() throws {
        let suite = "GeminiKeyTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(GeminiKeyConfiguration.balance(in: defaults))

        GeminiKeyConfiguration.setBalance("  $50 \n", now: first, in: defaults)
        XCTAssertEqual(GeminiKeyConfiguration.balance(in: defaults), .init(amount: "$50", notedAt: first))
        // Saving the dialog again with the same amount is not a new reading.
        GeminiKeyConfiguration.setBalance("$50", now: first.addingTimeInterval(3600), in: defaults)
        XCTAssertEqual(GeminiKeyConfiguration.balance(in: defaults)?.notedAt, first)

        let later = first.addingTimeInterval(86_400)
        GeminiKeyConfiguration.setBalance("¥300", now: later, in: defaults)
        XCTAssertEqual(GeminiKeyConfiguration.balance(in: defaults), .init(amount: "¥300", notedAt: later))
        GeminiKeyConfiguration.setBalance("   ", in: defaults)
        XCTAssertNil(GeminiKeyConfiguration.balance(in: defaults))
    }

    @MainActor
    func testWithoutAKeyNothingIsChecked() {
        let store = UsageStore(services: [])
        store.checkGeminiIfDue(force: true)
        XCTAssertNil(store.gemini)
        XCTAssertFalse(store.checkingGemini)
    }
}

private actor SentRequest {
    var request: URLRequest?
    func set(_ request: URLRequest) { self.request = request }
}
