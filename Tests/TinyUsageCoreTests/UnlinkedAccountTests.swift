import XCTest
@testable import TinyUsageCore

/// An unlinked account must stay gone: not read, not shown, and not brought back by a login another
/// app still holds. The account itself, in that app, must be left exactly as it was.
@MainActor
final class UnlinkedAccountTests: XCTestCase {
    private let source = LiveUsageDataSource()
    private var home: URL { LiveUsageDataSource.userHome }
    private var codexAuth: URL { home.appendingPathComponent(".codex/auth.json") }

    override func setUp() async throws { clean() }
    override func tearDown() async throws { clean() }

    private func clean() {
        UserDefaults.standard.removeObject(forKey: UnlinkedAccount.defaultsKey)
        for url in [CodexAccountVault.root, home.appendingPathComponent(".codex"), home.appendingPathComponent(".claude"),
                    ClaudeStatusLineHook.claudeConfigFile, CodexAccountVault.ccSwitchStash.deletingLastPathComponent(),
                    source.snapshotURL(for: "Claude"), source.snapshotURL(for: "Codex"),
                    source.snapshotURL(for: LiveUsageDataSource.claudeDesktopCardName)] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func card(_ name: String, icon: String, _ account: AccountInfo?) -> ServiceStatus {
        ServiceStatus(name: name, iconName: icon, sessionResetAt: Date().addingTimeInterval(3600), weeklyResetAt: nil,
                      sessionRemainingPercent: 50, models: [], isAvailable: true, statusNote: nil, account: account,
                      observedAt: Date())
    }

    /// An expired login: enough to name the account, never sent anywhere.
    private func codexLogin(_ account: String) throws -> Data {
        func part(_ object: Any) throws -> String {
            try JSONSerialization.data(withJSONObject: object).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        func jwt(_ claims: [String: Any]) throws -> String { "\(try part(["alg": "none"])).\(try part(claims)).sig" }
        return try JSONSerialization.data(withJSONObject: ["tokens": [
            "account_id": account, "access_token": try jwt(["exp": Date().timeIntervalSince1970 - 60]),
            "id_token": try jwt(["email": "\(account)@example.com",
                                 "https://api.openai.com/auth": ["chatgpt_account_id": account]])]], options: .sortedKeys)
    }

    private func writeCodexLogin(_ account: String) throws {
        try FileManager.default.createDirectory(at: codexAuth.deletingLastPathComponent(), withIntermediateDirectories: true)
        try codexLogin(account).write(to: codexAuth)
    }

    private func writeClaudeLogin(user: String, org: String) throws {
        let file = ClaudeStatusLineHook.claudeConfigFile
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["accountUuid": user, "organizationUuid": org]]).write(to: file)
    }

    func testAnAccountIsMatchedByItsLoginAndOnlyThenByItsCard() {
        let list = [UnlinkedAccount(card("Codex", icon: "codex", AccountInfo(id: "a")))]
        XCTAssertTrue(list.hides(card("Codex", icon: "codex", AccountInfo(id: "a"))))
        // Switched away from in ~/.codex, the same login turns up on a card of its own.
        XCTAssertTrue(list.hides(card("Codex Account 1a2b3c", icon: "codex", AccountInfo(id: "a"))))
        XCTAssertFalse(list.hides(card("Codex", icon: "codex", AccountInfo(id: "b"))))
        XCTAssertFalse(list.hides(card("Codex Work", icon: "codex", nil)))
        XCTAssertFalse(list.hides(card("Codex", icon: "claude", AccountInfo(id: "a"))))
        XCTAssertTrue(list.hides(card("Codex", icon: "codex", nil)), "signed out, the unlinked card doesn't ask to be set up")

        // Claude.app's card knows only the organization.
        let claude = [UnlinkedAccount(card("Claude Desktop", icon: "claude", AccountInfo(org: "o")))]
        XCTAssertTrue(claude.hides(card("Claude", icon: "claude", AccountInfo(id: "u|o", org: "o"))))
        XCTAssertFalse(claude.hides(card("Claude", icon: "claude", AccountInfo(id: "u|p", org: "p"))))
    }

    func testUnlinkingSurvivesARelaunchAndLinkingAgainForgetsIt() async throws {
        let store = UsageStore(services: [card("Claude", icon: "claude", AccountInfo(email: "a@example.com", id: "u|o", org: "o")),
                                          card("Codex", icon: "codex", AccountInfo(id: "a"))])
        try store.unlink(store.services[0])
        XCTAssertEqual(store.services.map(\.name), ["Codex"])
        XCTAssertEqual(store.menuBarServices.map(\.name), ["Codex"])
        XCTAssertEqual(UnlinkedAccount.load(), store.unlinked)
        XCTAssertEqual(store.unlinked.map(\.title), ["Claude"])

        try writeClaudeLogin(user: "u", org: "o")
        XCTAssertFalse(UsageStore().services.contains { $0.name == "Claude" })
        try writeClaudeLogin(user: "other", org: "p")
        XCTAssertTrue(UsageStore().services.contains { $0.name == "Claude" }, "another login on the card is shown")

        try writeClaudeLogin(user: "u", org: "o")
        store.relink(store.unlinked[0])
        while store.isRefreshing { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(store.services.contains { $0.name == "Claude" && $0.account?.id == "u|o" })
        XCTAssertEqual(store.unlinked, [])
        XCTAssertEqual(UnlinkedAccount.load(), [])
    }

    func testAnUnlinkedCodexLoginIsNotReadOrSavedAgainAndItsOwnFileStays() async throws {
        try writeCodexLogin("acct-a")
        let before = try Data(contentsOf: codexAuth)
        var cards = await source.fetchAll(useDefaultAgy: false)
        let codex = try XCTUnwrap(cards.first { $0.name == "Codex" })
        XCTAssertEqual(CodexAccountVault.stored().map(\.accountID), ["acct-a"])

        let store = UsageStore(services: cards)
        try store.unlink(codex)
        XCTAssertEqual(CodexAccountVault.stored().count, 0)
        cards = await source.fetchAll(useDefaultAgy: false, unlinked: store.unlinked)
        XCTAssertFalse(cards.contains { $0.iconName == "codex" })
        XCTAssertEqual(CodexAccountVault.stored().count, 0, "the login still in ~/.codex isn't copied again")
        XCTAssertEqual(try Data(contentsOf: codexAuth), before)

        // Another account signed in to ~/.codex has its card, and the unlinked one doesn't come back beside it.
        try writeCodexLogin("acct-b")
        cards = await source.fetchAll(useDefaultAgy: false, unlinked: store.unlinked)
        XCTAssertEqual(cards.filter { $0.iconName == "codex" }.map { $0.account?.id }, ["acct-b"])
    }

    func testOnlyALoginNobodyElseHasIsReportedAsTheOnlyCopy() throws {
        try writeCodexLogin("acct-a")
        CodexAccountVault.sync(CodexAccountVault.sources(mainHome: home.appendingPathComponent(".codex")))
        XCTAssertFalse(CodexAccountVault.isOnlyCopy("acct-a"))
        try writeCodexLogin("acct-b")
        XCTAssertTrue(CodexAccountVault.isOnlyCopy("acct-a"))
        XCTAssertFalse(CodexAccountVault.isOnlyCopy("acct-c"))
    }

    func testClaudeAppFollowsTheClaudeCardUnlessItHasItsOwn() async throws {
        let cli = AccountInfo(id: "u|o", org: "o"), desktop = AccountInfo(org: "p")
        try writeClaudeLogin(user: "u", org: "o")
        let alone = UsageStore(services: [card("Claude", icon: "claude", cli)])
        try alone.unlink(alone.services[0])
        XCTAssertTrue(alone.unlinked.hidesClaudeDesktop(cli: cli))
        XCTAssertFalse(alone.unlinked.hidesClaudeDesktop(cli: AccountInfo(id: "v|q", org: "q")))
        let none = await source.fetchClaudeCards(userInitiated: false, unlinked: alone.unlinked)
        XCTAssertEqual(none.count, 0)

        let both = UsageStore(services: [card("Claude", icon: "claude", cli), card("Claude Desktop", icon: "claude", desktop)])
        source.saveSnapshot(both.services[1])
        try both.unlink(both.services[0])
        XCTAssertFalse(both.unlinked.hidesClaudeDesktop(cli: cli))
        let left = await source.fetchClaudeCards(userInitiated: false, unlinked: both.unlinked)
        XCTAssertEqual(left.map(\.name), ["Claude Desktop"])
        XCTAssertEqual(left.first?.sessionRemainingPercent, 50)

        try both.unlink(both.services[0])
        XCTAssertEqual(both.services.count, 0)
        XCTAssertEqual(both.unlinked.map(\.title), ["Claude", "Claude Desktop"])
        XCTAssertTrue(both.unlinked.hidesClaudeDesktop(cli: nil))
    }

    func testThePromptSaysTheOriginalAccountStays() {
        let untouched = L("The original account isn't changed, and other apps stay signed in.")
        let codex = card("Codex Account 1a2b3c", icon: "codex", AccountInfo(email: "alex@example.com", id: "a"))
        let shared = UnlinkPrompt(.service(codex), hideEmail: false, isOnlyCopy: { _ in false })
        XCTAssertEqual(shared.title, L("Unlink \("Codex")?"))
        XCTAssertEqual(shared.detail.components(separatedBy: "\n"),
                       ["alex@example.com", L("Tiny Usage stops reading this account and deletes its cached usage."), untouched,
                        L("You can link it again from “Add account” in Settings.")])
        let only = UnlinkPrompt(.service(codex), hideEmail: true, isOnlyCopy: { _ in true })
        XCTAssertFalse(only.detail.contains("alex@example.com"))
        XCTAssertTrue(only.detail.hasSuffix(
            L("Only Tiny Usage still has this login. To link it again, sign in to Codex with this account first.")))
        let key = UnlinkPrompt(.gemini, hideEmail: false)
        XCTAssertTrue(key.detail.hasPrefix(L("Tiny Usage deletes the key it saved.")))
        XCTAssertTrue(key.detail.contains(untouched))
    }
}
