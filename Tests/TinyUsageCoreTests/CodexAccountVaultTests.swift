import Foundation
import XCTest
@testable import TinyUsageCore

final class CodexAccountVaultTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        clean()
    }

    override func tearDown() {
        clean()
        super.tearDown()
    }

    private func clean() {
        try? FileManager.default.removeItem(at: CodexAccountVault.root)
        try? FileManager.default.removeItem(at: CodexAccountVault.ccSwitchStash.deletingLastPathComponent())
    }

    private func jwt(_ claims: [String: Any]) -> String {
        func part(_ object: Any) -> String {
            (try! JSONSerialization.data(withJSONObject: object)).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return "\(part(["alg": "none"])).\(part(claims)).sig"
    }

    /// A ChatGPT login in Codex's auth.json shape whose access token lapses `days` after `now`.
    private func auth(_ account: String, days: Double, refresh: String) -> [String: Any] {
        ["auth_mode": "chatgpt", "OPENAI_API_KEY": NSNull(), "last_refresh": "2027-01-01T00:00:00Z",
         "tokens": ["account_id": account, "refresh_token": refresh,
                    "access_token": jwt(["exp": now.timeIntervalSince1970 + days * 86_400]),
                    "id_token": jwt(["email": "\(account)@example.com",
                                     "https://api.openai.com/auth": ["chatgpt_account_id": account]])]]
    }

    private func writeStash(_ logins: [String: Any]) throws {
        let file = CodexAccountVault.ccSwitchStash
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["version": 1, "last": "x", "logins": logins]).write(to: file)
    }

    private func stashLogins() throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: CodexAccountVault.ccSwitchStash)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(root["logins"] as? [String: [String: Any]])
    }

    func testReadsAccountsAndSkipsAPIKeyLogins() {
        XCTAssertEqual(CodexAccountVault.login(from: auth("acct-a", days: 3, refresh: "rt"))?.accountID, "acct-a")
        var fromClaims = auth("acct-b", days: 3, refresh: "rt")
        var tokens = fromClaims["tokens"] as! [String: Any]
        tokens["account_id"] = nil
        fromClaims["tokens"] = tokens
        XCTAssertEqual(CodexAccountVault.login(from: fromClaims)?.accountID, "acct-b")
        XCTAssertNil(CodexAccountVault.login(from: ["OPENAI_API_KEY": "sk-fixture"]))
    }

    func testImportsEveryAccountOnceKeepingTheNewestCopy() throws {
        try writeStash(["api-key": ["OPENAI_API_KEY": "sk-fixture"],
                        "a": auth("acct-a", days: 4, refresh: "rt-a-stash"),
                        "b": auth("acct-b", days: -60, refresh: "rt-b-old")])
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try JSONSerialization.data(withJSONObject: auth("acct-b", days: 9, refresh: "rt-b-live"))
            .write(to: home.appendingPathComponent("auth.json"))

        CodexAccountVault.sync(CodexAccountVault.sources(mainHome: home))
        let saved = Dictionary(uniqueKeysWithValues: CodexAccountVault.stored().map { ($0.accountID, $0) })
        XCTAssertEqual(Set(saved.keys), ["acct-a", "acct-b"])
        XCTAssertEqual(saved["acct-b"]?.refreshToken, "rt-b-live")  // ~/.codex's copy is newer than the stash's
        XCTAssertEqual(saved["acct-a"]?.refreshToken, "rt-a-stash")

        // An older copy seen later never replaces a newer one.
        CodexAccountVault.sync([auth("acct-b", days: 1, refresh: "rt-b-older")])
        XCTAssertEqual(CodexAccountVault.stored().first { $0.accountID == "acct-b" }?.refreshToken, "rt-b-live")

        let file = CodexAccountVault.directory(for: "acct-a").appendingPathComponent("auth.json")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)

        // The account a Codex home shows gets no second card.
        let cards = CodexAccountVault.accounts(excluding: ["acct-b"])
        XCTAssertEqual(cards.map(\.dir), [CodexAccountVault.directory(for: "acct-a")])
        XCTAssertTrue(cards[0].name.hasPrefix("Codex "))
    }

    func testRenewsOnlyIdleAccountsAndWritesTheNewTokensBackToCCSwitch() async throws {
        try writeStash(["a": auth("acct-a", days: 1, refresh: "rt-a"),
                        "b": auth("acct-b", days: 1, refresh: "rt-b")])
        CodexAccountVault.sync(CodexAccountVault.sources(mainHome: CodexAccountVault.root))
        let fresh = jwt(["exp": now.timeIntervalSince1970 + 10 * 86_400])
        let sent = Sent()
        let renewed = await CodexAccountVault.renew(excluding: ["acct-b"], now: now) { request in
            await sent.add(request)
            let body = try JSONSerialization.data(withJSONObject: ["access_token": fresh, "refresh_token": "rt-a-2"])
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertEqual(renewed, 1)  // acct-b is in ~/.codex: the CLI renews it, not us

        let first = await sent.all.first
        let request = try XCTUnwrap(first)
        XCTAssertEqual(request.url?.absoluteString, "https://auth.openai.com/oauth/token")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
        XCTAssertEqual(body["grant_type"], "refresh_token")
        XCTAssertEqual(body["refresh_token"], "rt-a")
        XCTAssertEqual(body["client_id"], CodexAccountVault.clientID)

        let a = try XCTUnwrap(CodexAccountVault.stored().first { $0.accountID == "acct-a" })
        XCTAssertEqual(a.refreshToken, "rt-a-2")
        XCTAssertEqual(a.accessToken, fresh)
        let stash = try stashLogins()
        XCTAssertEqual((stash["a"]?["tokens"] as? [String: Any])?["refresh_token"] as? String, "rt-a-2")
        XCTAssertEqual((stash["a"]?["tokens"] as? [String: Any])?["access_token"] as? String, fresh)
        XCTAssertEqual((stash["b"]?["tokens"] as? [String: Any])?["refresh_token"] as? String, "rt-b")
        XCTAssertEqual(stash.count, 2)

        // Fresh again: nothing more to do.
        let again = await CodexAccountVault.renew(excluding: ["acct-b"], now: now) { _ in
            XCTFail("renewed a fresh token"); throw URLError(.badURL)
        }
        XCTAssertEqual(again, 0)
    }

    func testARefusedTokenIsNotSentAgain() async throws {
        CodexAccountVault.sync([auth("acct-a", days: -1, refresh: "rt-spent")])
        let calls = Sent()
        for _ in 0..<2 {
            await CodexAccountVault.renew(excluding: [], now: now) { request in
                await calls.add(request)
                return (Data(#"{"error":{"code":"refresh_token_reused"}}"#.utf8),
                        HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
        }
        let count = await calls.all.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(CodexAccountVault.stored().first?.refreshToken, "rt-spent")

        // A new copy of the login (switched back to, signed in again) is tried afresh.
        CodexAccountVault.sync([auth("acct-a", days: 0.5, refresh: "rt-new")])
        let retried = await CodexAccountVault.renew(excluding: [], now: now) { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertEqual(retried, 0)
        XCTAssertEqual(CodexAccountVault.stored().first?.refreshToken, "rt-new")
    }

    func testOnlyCodexsOwnRefusalsEndALogin() async throws {
        func refusal(_ status: Int, _ body: String) -> Bool { CodexAccountVault.isRefusal(status: status, body: Data(body.utf8)) }
        XCTAssertTrue(refusal(400, #"{"error":"invalid_grant"}"#))
        XCTAssertTrue(refusal(401, #"{"error":{"code":"refresh_token_invalidated"}}"#))
        XCTAssertTrue(refusal(401, #"{"code":"token_revoked"}"#))
        XCTAssertFalse(refusal(401, "<html>Proxy sign-in</html>"))
        XCTAssertFalse(refusal(400, #"{"error":"invalid_request"}"#))
        XCTAssertFalse(refusal(400, ""))
        XCTAssertFalse(refusal(503, #"{"error":"unavailable"}"#))

        // A proxy's page leaves the login to be tried again.
        CodexAccountVault.sync([auth("acct-a", days: 1, refresh: "rt-a")])
        let calls = Sent()
        for _ in 0..<2 {
            await CodexAccountVault.renew(excluding: [], now: now) { request in
                await calls.add(request)
                return (Data("<html>".utf8), HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
        }
        let count = await calls.all.count
        XCTAssertEqual(count, 2)
    }

    func testASecondProcessNeverSpendsTheSameToken() async throws {
        CodexAccountVault.sync([auth("acct-a", days: 1, refresh: "rt-a")])
        // flock belongs to the open file, so another descriptor stands in for another process.
        let other = open(CodexAccountVault.root.appendingPathComponent(".renewing").path, O_CREAT | O_RDWR, 0o600)
        defer { close(other) }
        XCTAssertEqual(flock(other, LOCK_EX | LOCK_NB), 0)
        let renewed = await CodexAccountVault.renew(excluding: [], now: now) { _ in
            XCTFail("renewed while another process was"); throw URLError(.badURL)
        }
        XCTAssertEqual(renewed, 0)
        XCTAssertEqual(CodexAccountVault.stored().count, 1)
    }

    func testARenewalOutlivesTheRefreshThatAskedForIt() async throws {
        CodexAccountVault.sync([auth("acct-a", days: -60, refresh: "rt-a")])
        let fresh = jwt(["exp": now.timeIntervalSince1970 + 10 * 86_400])
        let sent = Sent()
        let refresh = Task {
            await CodexAccountVault.renewIfDue(excluding: { [] }) { request in
                await sent.add(request)
                try await Task.sleep(for: .milliseconds(300))   // throws if the cancellation got here
                let body = try JSONSerialization.data(withJSONObject: ["access_token": fresh, "refresh_token": "rt-a-2"])
                return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        while await sent.all.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        refresh.cancel()
        await refresh.value
        XCTAssertEqual(CodexAccountVault.stored().first?.refreshToken, "rt-a")  // still on its way
        for _ in 0..<200 where CodexAccountVault.stored().first?.refreshToken == "rt-a" {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(CodexAccountVault.stored().first?.refreshToken, "rt-a-2")
    }

    func testAnAccountSwitchedToMeanwhileIsLeftToTheCLI() async throws {
        CodexAccountVault.sync([auth("acct-a", days: 1, refresh: "rt-a")])
        final class Asked: @unchecked Sendable { var times = 0 }
        let asked = Asked()
        @Sendable func owned() -> Set<String> { asked.times += 1; return asked.times > 1 ? ["acct-a"] : [] }
        await CodexAccountVault.renew(excluding: owned(), now: now) { _ in
            XCTFail("renewed the account the CLI now uses"); throw URLError(.badURL)
        }
    }

    func testWriteBackLeavesAReplacedCopyAlone() throws {
        try writeStash(["a": auth("acct-a", days: 1, refresh: "rt-newer-from-cc-switch")])
        CodexAccountVault.writeBack(oldRefresh: "rt-a", tokens: ["refresh_token": "rt-a-2"], lastRefresh: "now")
        let tokens = try stashLogins()["a"]?["tokens"] as? [String: Any]
        XCTAssertEqual(tokens?["refresh_token"] as? String, "rt-newer-from-cc-switch")
    }
}

private actor Sent {
    var all: [URLRequest] = []
    func add(_ request: URLRequest) { all.append(request) }
}
