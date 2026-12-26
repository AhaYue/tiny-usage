import Foundation
import SwiftUI

extension PanelCard {
    /// The provider when an e-mail tells its logins apart, else the card's own name ("Claude Desktop").
    var title: String {
        switch self {
        case let .service(service): service.account?.email == nil ? service.name : service.providerTitle
        case let .openAI(status): status.displayName
        case .gemini: GeminiKeyConfiguration.name
        }
    }

    var iconName: String {
        switch self {
        case let .service(service): service.iconName
        case .openAI: "codex"
        case .gemini: GeminiKeyConfiguration.iconName
        }
    }

    /// Which of several alike: the e-mail, or an API's address (its key's ends while addresses are hidden).
    func detail(hideEmail: Bool) -> String? {
        switch self {
        case let .service(service):
            return service.account?.email.map { AccountEmailPrivacy.displayText(for: $0, hidden: hideEmail) }
        case let .openAI(status):
            if status.state == .unreadable { return L("Enter the key again once.") }
            let text = hideEmail || status.host.isEmpty ? status.keyHint : status.host
            return text.isEmpty ? nil : text
        case .gemini: return nil
        }
    }

    var isAntigravity: Bool {
        if case let .service(service) = self { return AntigravityConfiguration.owns(service.name) }
        return false
    }

    /// One of the two accounts signed in to separately, not the login the Antigravity app or agy uses.
    var isSeparateAntigravity: Bool {
        if case let .service(service) = self { return isAntigravity && service.name != AntigravityConfiguration.name }
        return false
    }
}

extension UsageStore {
    /// Every linked account, for the list in Settings. Also those the panel has no card for: a service in
    /// `connected` that has nothing to show yet could otherwise not be unlinked.
    func linkedAccounts(connected: Set<String>) -> [PanelCard] {
        let shown = services.filter(PopoverView.supported)
        let silent = [(AntigravityConfiguration.name, AntigravityConfiguration.iconName),
                      (OpenCodeGoConfiguration.name, OpenCodeGoConfiguration.iconName),
                      (CommandCodeConfiguration.name, CommandCodeConfiguration.iconName)]
            .filter { name, icon in connected.contains(name) && !shown.contains { $0.iconName == icon } }
            .map { LiveUsageDataSource().unavailableService(name: $0, iconName: $1, models: []) }
        return sortedForDisplay(shown + silent).map(PanelCard.service) + openAI.map(PanelCard.openAI)
            + (gemini == nil ? [] : [.gemini])
    }
}

/// "Accounts": every linked account in one menu, each with what can be done to it.
struct LinkedAccountsMenu: View {
    let accounts: [PanelCard]
    let settings: PopoverSettings
    let hideEmail: Bool
    /// A separate Antigravity sign-in is under way; its accounts stay put until it's through.
    let connecting: Bool

    var body: some View {
        Menu(L("\(accounts.count) linked")) {
            ForEach(accounts) { account in
                Menu {
                    if let configure = settings.keySettings(account) {
                        Button(account.isAPI ? L("API settings") : L("Edit Account…"), action: configure)
                    }
                    Button(L("Unlink Account…"), role: .destructive) { settings.unlink(account) }
                } label: {
                    AccountMenuLabel(iconName: account.iconName, title: account.title,
                                     detail: account.detail(hideEmail: hideEmail))
                }
                .disabled(connecting && account.isAntigravity)
            }
        }
        .disabled(accounts.isEmpty)
    }
}

/// "Add account": the unlinked ones to take back, then every kind there is. A kind that holds one account
/// and already has it is greyed out rather than missing.
struct AddAccountMenu: View {
    let accounts: [PanelCard]
    let unlinked: [UnlinkedAccount]
    let antigravityOn: Bool
    let turnOnAntigravity: () -> Void
    let settings: PopoverSettings
    let hideEmail: Bool

    var body: some View {
        Menu(L("Choose")) {
            if !unlinked.isEmpty {
                Section(L("Link again")) {
                    ForEach(unlinked) { account in
                        Button { settings.relink(account) } label: {
                            AccountMenuLabel(iconName: account.iconName, title: account.title,
                                             detail: account.email.map { AccountEmailPrivacy.displayText(for: $0, hidden: hideEmail) })
                        }
                    }
                }
            }
            Section {
                kind("claude", "Claude…") { settings.addLogin(.claude) }
                kind("codex", "Codex…") { settings.addLogin(.codex) }
                if antigravityOn {
                    kind(AntigravityConfiguration.iconName, L("Antigravity (separate sign-in)…"), action: settings.connectAgy)
                        .disabled(accounts.filter(\.isSeparateAntigravity).count >= 2)
                } else {
                    kind(AntigravityConfiguration.iconName, AntigravityConfiguration.name, action: turnOnAntigravity)
                }
                kind(OpenCodeGoConfiguration.iconName, OpenCodeGoConfiguration.name + "…", action: settings.configureOpenCodeGo)
                    .disabled(has(OpenCodeGoConfiguration.iconName))
                kind(CommandCodeConfiguration.iconName, CommandCodeConfiguration.name + "…", action: settings.configureCommandCode)
                    .disabled(has(CommandCodeConfiguration.iconName))
                kind("codex", OpenAIConfiguration.name + "…") { settings.configureOpenAI(nil) }
                kind(GeminiKeyConfiguration.iconName, GeminiKeyConfiguration.name + "…", action: settings.configureGemini)
                    .disabled(has(GeminiKeyConfiguration.iconName))
            }
        }
    }

    private func has(_ iconName: String) -> Bool { accounts.contains { $0.iconName == iconName } }

    private func kind(_ iconName: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { AccountMenuLabel(iconName: iconName, title: title) }
    }
}

private struct AccountMenuLabel: View {
    let iconName: String
    let title: String
    var detail: String? = nil

    var body: some View {
        Label {
            Text(verbatim: [title, detail].compactMap { $0 }.joined(separator: " · "))
        } icon: {
            if let image = BrandIconLoader.menuImage(named: iconName) { Image(nsImage: image) }
        }
    }
}

/// How to add a Claude or Codex login. Both belong to their own CLI, which Tiny Usage only reads, so
/// adding one means signing in there: the dialog hands over the command.
struct AddLoginGuide {
    enum Provider: String { case claude = "Claude", codex = "Codex" }

    let title: String
    let detail: String
    let command: String

    /// `signedIn`: the CLI's usual login is taken, so this is another account.
    init(_ provider: Provider, signedIn: Bool, home: URL = LiveUsageDataSource.userHome) {
        title = L("Add \(provider.rawValue) account")
        switch (provider, signedIn) {
        case (.claude, false):
            command = "claude"
            detail = L("Sign in to Claude Code with this command in Terminal, then refresh the panel.")
        case (.claude, true):
            // A folder of its own (see `ExtraAccount`): Claude Code holds one login per folder.
            let free = (2...).first { !FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude-\($0)").path) } ?? 2
            command = "CLAUDE_CONFIG_DIR=\"$HOME/.claude-\(free)\" claude"
            detail = L("Another account needs its own config folder. Your current login stays as it is. Sign in with this command in Terminal, then choose “\(L("Authorize reset credits"))” in Settings to read its quota.")
        case (.codex, false):
            command = "codex login"
            detail = L("Sign in to Codex with this command in Terminal, then refresh the panel.")
        case (.codex, true):
            command = "codex login"
            detail = L("Sign in to the other account with this command in Terminal. Codex switches to it, and the current account keeps its card here.")
        }
    }
}
