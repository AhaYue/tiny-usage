import Foundation
import XCTest
@testable import TinyUsageCore

final class OpenAIAPITests: XCTestCase {
    private static let key = "sk-fixture-not-real-1234"

    private func check(_ address: String = "https://relay.example.com/v1",
                       replies: [String: (Int, String)]) async throws -> OpenAIStatus {
        let config = try OpenAIConfiguration(address: address, key: Self.key)
        let probe = OpenAIProbe(configuration: config) { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, config.base.host)
            XCTAssertNil(url.query)
            XCTAssertFalse(url.absoluteString.contains(Self.key))
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertEqual(request.httpMethod, "GET")
            let path = url.path(percentEncoded: true)
            XCTAssertFalse(path.hasSuffix("/api/pricing"))
            let isPublic = path.hasSuffix("/api/status")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), isPublic ? nil : "Bearer \(Self.key)")
            if config.isOpenAI { XCTAssertEqual(path, "/v1/models") }
            let (code, text) = replies[path] ?? (404, "<html>not found</html>")
            return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        return await probe.check()
    }

    func testDollarAmountsUseASymbolAndTwoDecimalPlaces() {
        XCTAssertEqual(OpenAIAmountFormat.balance(0, currency: "USD"), "$0.00")
        XCTAssertEqual(OpenAIAmountFormat.balance(12.5, currency: "USd"), "$12.50")
        XCTAssertEqual(OpenAIAmountFormat.balance(1234, currency: "$"), "$1,234.00")
        XCTAssertEqual(OpenAIAmountFormat.dollars(Decimal(25) / 1000), "$0.03")
        XCTAssertEqual(OpenAIAmountFormat.dollars(Decimal(1234) / 10000), "$0.12")
        XCTAssertEqual(OpenAIAmountFormat.balance(12, currency: "CNY"), "12 CNY")
        XCTAssertEqual(OpenAIAmountFormat.balance(12, currency: nil), "12")
    }

    func testBaseURLAndKeyMustStayTogether() throws {
        let first = try OpenAIConfiguration(name: "  My Relay  ", address: " https://example.com/ ", key: " test-key ")
        XCTAssertEqual(first.base.absoluteString, "https://example.com/v1")
        XCTAssertEqual(first.label, "My Relay")
        XCTAssertEqual(first.displayName, "My Relay")
        let same = try OpenAIConfiguration(name: "Renamed", address: "https://example.com/v1/", key: "", current: first)
        XCTAssertEqual(same.id, first.id)
        XCTAssertEqual(same.key, "test-key")
        XCTAssertEqual(same.label, "Renamed")
        for address in ["https://other.example.com", "https://example.com/proxy/v1", "https://example.com:8443"] {
            XCTAssertThrowsError(try OpenAIConfiguration(address: address, key: "", current: first))
        }
        for address in ["", "bad", "http://example.com", "file:///tmp/", "https://a:b@example.com",
                        "https://example.com/?key=fixture", "https://example.com/path#frag", "https://example.com/../v1"] {
            XCTAssertThrowsError(try OpenAIConfiguration(address: address, key: Self.key))
        }
        XCTAssertThrowsError(try OpenAIConfiguration(address: "https://example.com", key: "bad\nheader"))
        XCTAssertNoThrow(try OpenAIConfiguration(address: "http://127.0.0.1:8080/v1", key: Self.key))
        XCTAssertFalse(OpenAIConfiguration.isConfigured)
        XCTAssertEqual(OpenAIConfiguration.loadAll(), [])
        XCTAssertNil(OpenAIConfiguration.load(id: first.id))
        XCTAssertThrowsError(try first.save())
        XCTAssertThrowsError(try OpenAIConfiguration.remove(id: first.id))
    }

    func testDecodeMigratesLegacySingleEntryAndRoundTripsMultiple() throws {
        let legacy = #"{"address":"https://relay.example.com/v1","key":"sk-legacy-1234"}"#
        let migrated = try XCTUnwrap(OpenAIConfiguration.decode(legacy))
        XCTAssertEqual(migrated.count, 1)
        XCTAssertEqual(migrated[0].id, OpenAIConfiguration.legacyID)
        XCTAssertEqual(migrated[0].label, "")
        XCTAssertEqual(migrated[0].displayName, OpenAIConfiguration.name)
        XCTAssertEqual(migrated[0].base.absoluteString, "https://relay.example.com/v1")
        XCTAssertEqual(migrated[0].key, "sk-legacy-1234")

        let second = try OpenAIConfiguration(id: "openrouter", name: String(repeating: "x", count: 60),
                                             address: "https://openrouter.ai", key: "sk-or-5678")
        XCTAssertEqual(second.label.count, OpenAIConfiguration.maxNameLength)
        let encoded = try OpenAIConfiguration.encode([migrated[0], second])
        let decoded = try XCTUnwrap(OpenAIConfiguration.decode(encoded))
        XCTAssertEqual(decoded, [migrated[0], second])

        let duplicate = #"[{"id":"a","address":"https://one.example.com","key":"sk-1"},{"id":"a","address":"https://two.example.com","key":"sk-2"}]"#
        XCTAssertEqual(OpenAIConfiguration.decode(duplicate)?.map(\.base.host), ["one.example.com"])
        XCTAssertEqual(OpenAIConfiguration.decode("[]"), [])
        XCTAssertNil(OpenAIConfiguration.decode("not json"))
        XCTAssertNil(OpenAIConfiguration.decode(#"[{"id":"bad","address":"http://example.com","key":"sk-1"}]"#))
    }

    func testAnUnreachableKeyIsCheckedAgainSooner() {
        XCTAssertEqual(APIKeyState.unreachable.recheckAfter, 300)
        for state in [APIKeyState.working, .rejected] { XCTAssertEqual(state.recheckAfter, 1800) }
    }

    func testAnUnreadableFileIsSetAsideNotLost() throws {
        try LocalSecretFile.write("{broken", to: "aside_test.json")
        try LocalSecretFile.setAside("aside_test.json", now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertFalse(LocalSecretFile.exists("aside_test.json"))
        let kept = "aside_test.json.unreadable-1800000000"
        defer { try? LocalSecretFile.remove(kept) }
        XCTAssertEqual(LocalSecretFile.read(kept), "{broken")
        let mode = try FileManager.default.attributesOfItem(atPath: LocalSecretFile.url(kept).path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testProbePropagatesConfigurationIDAndName() async throws {
        let config = try OpenAIConfiguration(id: "relay-2", name: "Backup Relay",
                                             address: "https://relay.example.com/v1", key: Self.key)
        let probe = OpenAIProbe(configuration: config) { request in
            let url = try XCTUnwrap(request.url)
            let body = url.path == "/v1/models" ? #"{"data":[{"id":"gpt-5.4"}]}"# : "{}"
            let code = url.path == "/v1/models" ? 200 : 404
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        let status = await probe.check()
        XCTAssertEqual(status.id, "relay-2")
        XCTAssertEqual(status.name, "Backup Relay")
        XCTAssertEqual(status.displayName, "Backup Relay")
        XCTAssertEqual(status.state, .working)
    }

    func testOfficialOnlyListsDistinctModels() async throws {
        let result = try await check(OpenAIConfiguration.defaultAddress, replies: [
            "/v1/models": (200, #"{"data":[{"id":"unknown"},{"id":"gpt-4o"},{"id":"gpt-4o"}]}"#)
        ])
        XCTAssertTrue(result.official)
        XCTAssertEqual(result.state, .working)
        XCTAssertEqual(result.models.map(\.id), ["gpt-4o", "unknown"])
        XCTAssertTrue(result.balances.isEmpty)
        XCTAssertFalse(result.keyHint.contains(Self.key))
    }

    func testOpenRouterCreditsAndModelNames() async throws {
        let result = try await check("https://openrouter.ai", replies: [
            "/api/v1/models": (200, #"{"data":[{"id":"provider/model","pricing":{"prompt":"0.00000015","completion":"6e-7"}}]}"#),
            "/api/v1/credits": (200, #"{"data":{"total_credits":12.34,"total_usage":2.31}}"#)
        ])
        XCTAssertEqual(result.balances, [.amount(10.03, currency: "USD")])
        XCTAssertEqual(result.models.map(\.id), ["provider/model"])
        let relay = try await check(replies: [
            "/v1/models": (200, #"{"data":[{"id":"provider/model"}]}"#),
            "/v1/credits": (200, #"{"data":{"total_credits":10,"total_usage":3}}"#)
        ])
        XCTAssertEqual(relay.balances, [.amount(7, currency: "USD")])
        let rejected = try await check("https://openrouter.ai/api/v1", replies: [
            "/api/v1/models": (200, #"{"data":[{"id":"public"}]}"#), "/api/v1/credits": (401, "")
        ])
        XCTAssertEqual(rejected.state, .rejected)
    }

    func testNewAPIAccountVsKeyQuota() async throws {
        let result = try await check("https://example.com/proxy/v1/", replies: [
            "/proxy/v1/models": (200, #"{"data":[{"id":"alpha"},{"id":"beta"},{"id":"gpt-4o"}]}"#),
            "/proxy/api/usage/token/": (200, #"{"data":{"unlimited_quota":true,"total_available":0,"user_quota":{"total_available":250000}}}"#),
            "/proxy/api/status": (200, #"{"data":{"quota_display_type":"CNY","quota_per_unit":500000,"usd_exchange_rate":7.2}}"#)
        ])
        XCTAssertEqual(result.balances, [.accountQuota(3.6, currency: "CNY"), .unlimitedKey])
        XCTAssertEqual(result.models.map(\.id), ["alpha", "beta", "gpt-4o"])
        XCTAssertEqual(OpenAIProbe.tokenQuota(["total_available": 0], site: nil), [.keyQuota(0)])
    }

    func testUnlimitedKeyCanStillHaveAZeroBalance() async throws {
        let result = try await check(replies: [
            "/v1/models": (200, #"{"data":[{"id":"alpha"}]}"#),
            "/api/usage/token/": (200, #"{"data":{"unlimited_quota":true}}"#),
            "/dashboard/billing/subscription": (200, #"{"hard_limit_usd":12}"#),
            "/dashboard/billing/usage": (200, #"{"total_usage":1200}"#)
        ])
        XCTAssertEqual(result.balances, [.amount(0, currency: nil), .unlimitedKey])
    }

    func testDashboardGrantsAndSubscriptionFallback() async throws {
        let grants = try await check(replies: ["/dashboard/billing/credit_grants": (200, #"{"total_available":"0","currency":"USD"}"#)])
        XCTAssertEqual(grants.balances, [.amount(0, currency: "USD")])
        XCTAssertEqual(grants.state, .working)
        let result = try await check(replies: [
            "/v1/models": (200, #"{"data":[{"id":"gpt-4o"}]}"#),
            "/v1/dashboard/billing/subscription": (200, #"{"hard_limit_usd":"20.50"}"#),
            "/v1/dashboard/billing/usage": (200, #"{"total_usage":125.5}"#)
        ])
        XCTAssertEqual(result.balances, [.amount(Decimal(19245) / 1000, currency: nil)])
    }

    func testNoGuessWhenMissingUsageOrInvalidResponse() async throws {
        let result = try await check(replies: [
            "/v1/models": (200, #"{"data":[]}"#),
            "/dashboard/billing/subscription": (200, #"{"hard_limit_usd":999}"#),
            "/dashboard/billing/usage": (403, #"{"total_usage":0}"#)
        ])
        XCTAssertEqual(result.state, .working)
        XCTAssertTrue(result.balances.isEmpty)
        for invalid: Any in [true, "Not a price", "Infinity", "NaN", "4.3USD", NSNull()] {
            XCTAssertTrue(OpenAIProbe.parseBalances(["balance": invalid]).isEmpty)
        }
        let rejected = try await check(replies: ["/v1/models": (401, "{}")])
        XCTAssertEqual(rejected.state, .rejected)
        let unavailable = try await check(replies: ["/v1/models": (429, "{}")])
        XCTAssertEqual(unavailable.state, .unreachable)
    }

    func testTodayMultiplierUsesCurrentChargesAndIgnoresLifetimeAverage() async throws {
        let status = try await check(replies: [
            "/v1/models": (200, #"{"data":[{"id":"alpha"}]}"#),
            "/v1/usage": (200, #"{"balance":12.45,"unit":"USD","usage":{"today":{"cost":10,"actual_cost":0.8},"total":{"cost":100,"actual_cost":16.22}}}"#)
        ])
        XCTAssertEqual(status.multiplier, .init(value: 0.08, source: .today))
        XCTAssertEqual(status.balances, [.amount(12.45, currency: "USD")])
        XCTAssertEqual(OpenAIAmountFormat.multiplier(0.08), "0.08×")
    }

    func testReportedGroupRatioTakesPrecedenceOverDailyCharges() {
        let result = OpenAIProbe.currentMultiplier(["data": ["group_ratio": "0.05",
            "usage": ["today": ["cost": 10, "actual_cost": 8]]]])
        XCTAssertEqual(result, .init(value: 0.05, source: .reported))
    }

    func testLatestDayWithChargesWhenTodayIsEmpty() {
        let result = OpenAIProbe.currentMultiplier([
            "usage": ["today": ["cost": 0, "actual_cost": 0], "total": ["cost": 12, "actual_cost": 3]],
            "daily_usage": [["date": "2026-12-12", "cost": 100, "actual_cost": 7],
                            ["date": "2026-12-19", "cost": 0, "actual_cost": 0],
                            ["date": "2026-12-18", "cost": 100, "actual_cost": 8]]
        ])
        XCTAssertEqual(result, .init(value: 0.08, source: .latestDay))
        XCTAssertNil(OpenAIProbe.currentMultiplier([
            "group_ratio": ["default": 0.05], "usage": ["total": ["cost": 12, "actual_cost": 3]],
            "model_stats": [["cost": 100, "actual_cost": 7]]
        ]))
    }

    func testSubAPIAndDeepSeekBalances() async throws {
        let wallet = try await check(replies: ["/v1/usage": (200, #"{"mode":"unrestricted","balance":12.75,"unit":"USD"}"#)])
        XCTAssertEqual(wallet.balances, [.amount(12.75, currency: "USD")])
        let restricted = try await check(replies: ["/v1/usage": (200, #"{"mode":"quota_limited","quota":{"remaining":0,"unit":"USD"}}"#)])
        XCTAssertEqual(restricted.balances, [.keyQuota(0, currency: "USD")])
        let deepSeek = try await check("https://api.deepseek.com", replies: [
            "/user/balance": (200, #"{"is_available":false,"balance_infos":[{"currency":"CNY","total_balance":"0"},{"currency":"USD","total_balance":"0.1234"}]}"#)
        ])
        XCTAssertEqual(deepSeek.balances, [.amount(0, currency: "CNY"), .amount(0.1234, currency: "USD")])
    }
}
