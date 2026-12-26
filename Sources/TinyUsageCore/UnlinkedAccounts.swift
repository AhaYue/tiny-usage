import Foundation

/// A Claude or Codex login the user unlinked from the panel. The login itself belongs to another app
/// (Claude Code, Codex, Claude.app) and stays as it is, so all there is to keep is which one to leave
/// alone: it isn't read, asked about or shown until it's linked again in Settings.
struct UnlinkedAccount: Codable, Equatable, Identifiable {
    /// The card it was shown on ("Codex Work"). Another login on that card is still shown.
    let card: String
    let iconName: String
    var email: String? = nil
    var accountID: String? = nil
    var org: String? = nil
    /// Claude only: Claude.app had no card of its own, so its session goes along with this one.
    /// Whose session it is can't be told without a request.
    var coversDesktop = false

    var id: String { "\(iconName)|\(accountID ?? org ?? card)" }

    /// The provider when an e-mail tells its logins apart, else the card's own name ("Claude Desktop").
    var title: String {
        email == nil ? card : serviceDisplayOrder.first { card == $0 || card.hasPrefix("\($0) ") } ?? card
    }

    /// The same login where both sides say which one it is, otherwise the same card.
    func matches(card: String, iconName: String, account: AccountInfo?) -> Bool {
        guard iconName == self.iconName else { return false }
        if let accountID, let other = account?.id { return accountID == other }
        if let org, let other = account?.org { return org == other }
        return card == self.card
    }
}

extension UnlinkedAccount {
    init(_ status: ServiceStatus, coversDesktop: Bool = false) {
        self.init(card: status.name, iconName: status.iconName, email: status.account?.email,
                  accountID: status.account?.id, org: status.account?.org, coversDesktop: coversDesktop)
    }

    static let defaultsKey = "tinyusage.unlinkedAccounts"

    static func load(from defaults: UserDefaults = .standard) -> [Self] {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode([Self].self, from: $0) } ?? []
    }

    static func save(_ list: [Self], to defaults: UserDefaults = .standard) {
        if list.isEmpty { defaults.removeObject(forKey: defaultsKey) }
        else if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: defaultsKey) }
    }
}

extension [UnlinkedAccount] {
    func hides(_ card: String, iconName: String, account: AccountInfo?) -> Bool {
        contains { $0.matches(card: card, iconName: iconName, account: account) }
    }

    func hides(_ status: ServiceStatus) -> Bool {
        hides(status.name, iconName: status.iconName, account: status.account)
    }

    /// Claude.app's session is left alone altogether. Not decided by account like the others: finding
    /// out whose session it is already takes a request with it.
    func hidesClaudeDesktop(cli: AccountInfo?) -> Bool {
        contains { $0.card == LiveUsageDataSource.claudeDesktopCardName
            || $0.coversDesktop && $0.matches(card: "Claude", iconName: "claude", account: cli) }
    }
}

extension LiveUsageDataSource {
    /// Deletes what Tiny Usage itself keeps of a card's login: its last readings and its copies of the
    /// login or token. Nothing of the app the login came from is touched.
    func forget(_ status: ServiceStatus) throws {
        if status.iconName == "codex", let id = status.account?.id { try CodexAccountVault.forget(id) }
        if status.iconName == "claude" { forgetClaude(status.name, accountID: status.account?.id) }
        try? FileManager.default.removeItem(at: snapshotURL(for: status.name))
    }
}

/// What the "Unlink Account…" confirmation says: whose account, what Tiny Usage deletes, that the
/// original stays as it is, and how to get it back.
struct UnlinkPrompt {
    let title: String
    let detail: String

    init(_ card: PanelCard, agyAccounts: [AntigravityAccount] = [], hideEmail: Bool,
         isOnlyCopy: (String) -> Bool = CodexAccountVault.isOnlyCopy) {
        var effect = L("Tiny Usage deletes the key it saved.")
        var again = L("You can link it again from “Add account” in Settings.")
        var email: String?
        if case let .service(service) = card {
            email = service.account?.email
            if agyAccounts.contains(where: { $0.matches(service) }) {
                effect = L("Tiny Usage deletes its separate login for this account and the cached usage.")
            } else if !(service.name == OpenCodeGoConfiguration.name && OpenCodeGoConfiguration.mode == .personalKey
                        || service.name == CommandCodeConfiguration.name && CommandCodeConfiguration.mode == .personalKey) {
                effect = L("Tiny Usage stops reading this account and deletes its cached usage.")
            }
            if service.iconName == "codex", let id = service.account?.id, isOnlyCopy(id) {
                again = L("Only Tiny Usage still has this login. To link it again, sign in to Codex with this account first.")
            }
        }
        title = L("Unlink \(card.title)?")
        detail = [email.map { AccountEmailPrivacy.displayText(for: $0, hidden: hideEmail) },
                  effect, L("The original account isn't changed, and other apps stay signed in."),
                  again].compactMap { $0 }.joined(separator: "\n")
    }
}
