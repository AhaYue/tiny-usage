import XCTest
@testable import TinyUsageCore

/// The two account menus in Settings are the only list of what is linked, so nothing may be missing from it.
@MainActor
final class AccountMenuTests: XCTestCase {
    func testTheListHoldsEveryCardAndServicesWithoutOne() {
        let all = PreviewFixtures.allCards()
        let listed = all.linkedAccounts(connected: [AntigravityConfiguration.name, OpenCodeGoConfiguration.name,
                                                    CommandCodeConfiguration.name])
        XCTAssertEqual(listed.map(\.title), ["Claude", "Codex", "Codex", "Antigravity", "Antigravity", "OpenCode Go",
                                             "Command Code", "OpenAI API", "OpenRouter", "Gemini API"])
        XCTAssertEqual(Set(listed.map(\.id)).count, listed.count)
        XCTAssertEqual(listed.filter(\.isSeparateAntigravity).count, 2)

        // Turned on without a reading, a service has no card on the panel but can still be unlinked here.
        let store = UsageStore(services: DemoData.services())
        XCTAssertEqual(store.linkedAccounts(connected: []).map(\.title), ["Claude", "Codex"])
        let silent = store.linkedAccounts(connected: [CommandCodeConfiguration.name, AntigravityConfiguration.name])
        XCTAssertEqual(silent.map(\.title), ["Claude", "Codex", "Antigravity", "Command Code"])
        XCTAssertEqual(silent.filter(\.isSeparateAntigravity).count, 0)
    }

    func testAlikeAccountsAreToldApartWithoutShowingHiddenAddresses() {
        let listed = PreviewFixtures.allCards().linkedAccounts(connected: [])
        let codex = listed.filter { $0.title == "Codex" }
        XCTAssertEqual(Set(codex.compactMap { $0.detail(hideEmail: false) }), ["alex.dev@example.com", "alex.work@example.org"])
        XCTAssertFalse(listed.compactMap { $0.detail(hideEmail: true) }.contains { $0.contains("example") || $0.contains("openrouter") })
        XCTAssertEqual(Set(listed.filter(\.isAPI).compactMap { $0.detail(hideEmail: true) }), ["sk-p••••a2b3", "sk-o••••9f12"])
    }

    func testAnotherClaudeAccountGetsAFolderNothingUsesYet() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertEqual(AddLoginGuide(.claude, signedIn: false, home: home).command, "claude")
        XCTAssertEqual(AddLoginGuide(.claude, signedIn: true, home: home).command, "CLAUDE_CONFIG_DIR=\"$HOME/.claude-2\" claude")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude-2"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: home.appendingPathComponent(".claude-2/.claude.json").path, contents: Data())
        XCTAssertEqual(AddLoginGuide(.claude, signedIn: true, home: home).command, "CLAUDE_CONFIG_DIR=\"$HOME/.claude-3\" claude")
        // The folder the command makes is one Tiny Usage looks in.
        XCTAssertEqual(ExtraAccount.find(base: ".claude", title: "Claude", marker: ".claude.json", home: home).map(\.name), ["Claude 2"])
    }
}
