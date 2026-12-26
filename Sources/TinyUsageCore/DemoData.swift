import AppKit
import SwiftUI

/// Explicit synthetic data for preview and profiling; never mixed with live snapshots.
enum DemoData {
    static func services(now: Date = Date()) -> [ServiceStatus] {
        let source = LiveUsageDataSource()
        func iso(_ seconds: Double) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(seconds)) }
        let claudeRoot: [String: Any] = [
            "cedar_ember": ["grants": [
                ["resets_left": 2, "resets_total": 2, "paused": false, "usable_now": true,
                 "ends_at": iso(3 * 86_400 + 18 * 3600), "scope": ["model": ["display_name": "Fable"]]],
                ["resets_left": 1, "resets_total": 1, "paused": false, "usable_now": true,
                 "ends_at": iso(27 * 86_400 + 8 * 3600), "scope": "weekly"]
            ]]
        ]
        let claudeGrants = source.claudeResetGrantRows(claudeRoot, now: now)
        let codexRoot: [String: Any] = ["credits": [
            ["status": "available", "expires_at": iso(17 * 86_400 + 6 * 3600)],
            ["status": "available", "expires_at": iso(17 * 86_400 + 6 * 3600)],
            ["status": "available", "expires_at": iso(18 * 86_400 + 8 * 3600)],
            ["status": "available", "expires_at": iso(29 * 86_400 + 8 * 3600)]
        ]]
        let codexGrants = source.codexResetCreditRows(fromRoot: codexRoot, now: now)
        return [
            ServiceStatus(name: "Claude", iconName: "claude",
                          sessionResetAt: now.addingTimeInterval(4.5 * 3600), weeklyResetAt: now.addingTimeInterval(6 * 86_400 + 22 * 3600),
                          sessionRemainingPercent: 83, weeklyRemainingPercent: 99, weeklyWindowSeconds: 604_800,
                          models: [ModelStatus(name: "Fable", remainingPercent: 100,
                                               resetAt: now.addingTimeInterval(6 * 86_400 + 22 * 3600), window: .weekly)] + claudeGrants,
                          isAvailable: true, statusNote: "Demo data",
                          account: AccountInfo(plan: "Max", email: "alex@example.com"), observedAt: now),
            ServiceStatus(name: "Codex", iconName: "codex",
                          sessionResetAt: now.addingTimeInterval(4 * 3600 + 34 * 60), weeklyResetAt: now.addingTimeInterval(4 * 86_400 + 17 * 3600),
                          sessionRemainingPercent: 89, weeklyRemainingPercent: 41, weeklyWindowSeconds: 604_800,
                          models: codexGrants, isAvailable: true, statusNote: "Demo data",
                          account: AccountInfo(plan: "Plus", email: "alex.dev@example.com"), observedAt: now)
        ]
    }
}

/// Synthetic inputs shared by `#Preview` blocks and `--render-preview`. Nothing here reads or
/// changes settings, credentials or real quota files.
@MainActor
enum PreviewFixtures {
    static func settings(capture: ClaudeLocalCaptureState = .ready, didAuthorize: Bool = true,
                         authorizationLapsed: Bool = false,
                         menuBarProviders: Set<MenuBarProvider> = MenuBarProvider.all,
                         colorMode: MenuBarColors.Mode = .standard) -> PopoverSettings {
        var colors = MenuBarColors()
        colors.mode = colorMode
        return PopoverSettings(
            launchAtLogin: { false }, toggleLaunchAtLogin: {},
            localCaptureState: { capture },
            showRemaining: { true }, setShowRemaining: { _ in }, menuStyle: { 0 }, setMenuStyle: { _ in },
            menuBarColors: { colors }, setMenuBarColors: { colors = $0 },
            menuBarProviders: { menuBarProviders }, setMenuBarProviders: { _ in },
            refreshMode: { 0 }, setRefreshMode: { _ in },
            authorize: {}, didAuthorize: { didAuthorize }, authorizationLapsed: { authorizationLapsed }, refresh: {},
            connected: { [AntigravityConfiguration.name, OpenCodeGoConfiguration.name, CommandCodeConfiguration.name] },
            copyGeminiKey: { true },
            openDataFolder: {}, about: {}, quit: {})
    }

    static func store(_ services: [ServiceStatus] = DemoData.services()) -> UsageStore {
        UsageStore(services: services)
    }

    static func antigravity(now: Date = Date(), cached: Bool = false) -> ServiceStatus {
        ServiceStatus(
            name: AntigravityConfiguration.name,
            iconName: AntigravityConfiguration.iconName,
            sessionResetAt: now.addingTimeInterval(3 * 3600 + 58 * 60),
            weeklyResetAt: now.addingTimeInterval(6 * 86_400 + 22 * 3600),
            sessionRemainingPercent: 88,
            weeklyRemainingPercent: 97,
            weeklyWindowSeconds: 7 * 86_400,
            models: [
                ModelStatus(name: "Claude + GPT", remainingPercent: 100,
                            resetAt: now.addingTimeInterval(4 * 3600 + 6 * 60),
                            window: .session, groupLabel: AntigravityConfiguration.extraLimitGroup),
                ModelStatus(name: "Claude + GPT", remainingPercent: 100,
                            resetAt: now.addingTimeInterval(6 * 86_400 + 23 * 3600),
                            window: .weekly, groupLabel: AntigravityConfiguration.extraLimitGroup),
            ],
            isAvailable: true,
            statusNote: cached ? "snapshot" : AntigravityUsage.cliSourceNote,
            isStale: cached,
            account: AccountInfo(plan: "Google AI Pro", email: "alex@gmail.com", id: "alex@gmail.com"),
            observedAt: cached ? now.addingTimeInterval(-3600) : now
        )
    }

    static func agyAccounts(now: Date = Date(), unverified: Bool = false) -> UsageStore {
        let accounts = [AntigravityAccount(id: UUID(), slot: 1, email: "alex.personal@example.com", plan: "Pro"),
                        AntigravityAccount(id: UUID(), slot: 2, email: "alex.work@example.com", plan: "Ultra")]
        let services = accounts.map { account in
            let first = account.slot == 1
            let reading = AntigravityUsage.Reading(
                primary: .init(name: "Gemini",
                               session: .init(remaining: first ? 88 : 40, resetAt: now.addingTimeInterval(3600)),
                               weekly: .init(remaining: first ? 14 : 59, resetAt: now.addingTimeInterval(7200))),
                extras: [.init(name: "Claude + GPT",
                               session: .init(remaining: first ? 65 : 100, resetAt: now.addingTimeInterval(5400)),
                               weekly: .init(remaining: first ? 50 : 100, resetAt: now.addingTimeInterval(432000)))],
                account: account.info, sourceNote: AntigravityUsage.cliSourceNote,
                observedAt: first ? now.addingTimeInterval(-600) : now)
            let status = LiveUsageDataSource().antigravityServiceStatus(from: reading, name: account.name)
                .withSourceID(account.id.uuidString)
            return first && unverified ? status.markedStale("Account unverified. Reconnect in Settings.") : status
        }
        return UsageStore(services: services, accounts: accounts, currentAgyEmail: accounts[1].email)
    }

    static func openCodeGo(now: Date = Date(), cached: Bool = false) -> ServiceStatus {
        ServiceStatus(name: OpenCodeGoConfiguration.name, iconName: OpenCodeGoConfiguration.iconName,
                      sessionResetAt: cached ? nil : now.addingTimeInterval(45 * 60),
                      weeklyResetAt: now.addingTimeInterval(39 * 3600),
                      sessionRemainingPercent: cached ? nil : 65, weeklyRemainingPercent: 30,
                      weeklyWindowSeconds: 7 * 86_400, monthlyResetAt: now.addingTimeInterval(19 * 86_400),
                      monthlyRemainingPercent: 78, models: [], isAvailable: true,
                      statusNote: cached ? "snapshot" : "OpenCode Go usage", isStale: cached,
                      observedAt: cached ? now.addingTimeInterval(-3600) : now)
    }

    static func commandCode(now: Date = Date(), cached: Bool = false) -> ServiceStatus {
        let reading = CommandCodeUsage.Reading(
            fiveHour: .init(remaining: 100, resetAt: now.addingTimeInterval(4 * 3600 + 11 * 60)),
            weekly: .init(remaining: 78, resetAt: now.addingTimeInterval(5 * 86_400 + 16 * 3600)),
            monthlyCredits: 8.66, planCredits: 10, plan: "Go",
            periodEnd: now.addingTimeInterval(26 * 86_400 + 3 * 3600), email: "alex.code@example.com")
        let status = LiveUsageDataSource().commandCodeStatus(reading, now: cached ? now.addingTimeInterval(-3600) : now)
        return cached ? status.markedStale("snapshot") : status
    }

    /// Every card at once, for the widget grid: one Claude, two Codex, two Antigravity, OpenCode Go,
    /// Command Code and API keys (including multiple OpenAI APIs).
    static func allCards(now: Date = Date()) -> UsageStore {
        let codex = codexAccounts(now: now)
        let agy = agyAccounts(now: now)
        return UsageStore(services: [DemoData.services(now: now)[0]] + codex.services + agy.services
                              .filter { $0.iconName == AntigravityConfiguration.iconName }
                              + [openCodeGo(now: now), commandCode(now: now)],
                          accounts: agy.antigravityAccounts, currentAgyEmail: agy.currentAgyEmail,
                          currentCodexID: "work", gemini: gemini(now: now),
                          geminiBalance: .init(amount: "$42.50", notedAt: now.addingTimeInterval(-2 * 86_400)),
                          openAI: multipleOpenAI(now: now))
    }

    /// Every card of `allCards` as a small widget.
    static var allSmall: PanelArrangement {
        let cards = allCards()
        let ids = cards.services.map { PanelCardID.service($0.name) }
            + cards.openAI.map { PanelCardID.openAI($0.id) } + [PanelCardID.gemini]
        return PanelArrangement(sizes: Dictionary(ids.map { ($0, .small) }, uniquingKeysWith: { first, _ in first }))
    }

    static func multipleOpenAI(now: Date = Date()) -> [OpenAIStatus] {
        [
            OpenAIStatus(id: OpenAIConfiguration.legacyID, name: "", state: .working,
                         host: "relay.example.com", keyHint: "sk-p••••a2b3", checkedAt: now,
                         balances: [.amount(12.45, currency: "USD")],
                         models: [.init(id: "gpt-4.1-mini"), .init(id: "gpt-5.4")],
                         multiplier: .init(value: 0.08, source: .today)),
            OpenAIStatus(id: "openrouter", name: "OpenRouter", state: .working,
                         host: "openrouter.ai", keyHint: "sk-o••••9f12",
                         checkedAt: now.addingTimeInterval(-300),
                         balances: [.amount(34.80, currency: "USD")],
                         models: [.init(id: "openai/gpt-5.4"), .init(id: "anthropic/claude-sonnet-4"),
                                  .init(id: "google/gemini-2.5-pro")])
        ]
    }

    static func openAIMultipleStore(now: Date = Date()) -> UsageStore {
        UsageStore(services: DemoData.services(now: now), gemini: gemini(now: now),
                   geminiBalance: .init(amount: "$42.50", notedAt: now.addingTimeInterval(-2 * 86_400)),
                   openAI: multipleOpenAI(now: now))
    }

    static func codexAccounts(now: Date = Date()) -> UsageStore {
        let main = DemoData.services(now: now)[1].replacingAccount(
            AccountInfo(plan: "Plus", email: "alex.dev@example.com", id: "personal"))
        let work = ServiceStatus(name: "Codex Work", iconName: "codex",
                                 sessionResetAt: now.addingTimeInterval(3600), weeklyResetAt: now.addingTimeInterval(86400),
                                 sessionRemainingPercent: 65, weeklyRemainingPercent: 80, models: [],
                                 isAvailable: true, statusNote: "Demo data",
                                 account: AccountInfo(plan: "Team", email: "alex.work@example.org", id: "work"), observedAt: now)
        return UsageStore(services: [main, work], currentCodexID: "work",
                          openAI: [multipleOpenAI(now: now)[0]])
    }

    /// Three Codex logins beside one Claude: the third is on the second page of Codex's carousel.
    static func threeCodexAccounts(now: Date = Date()) -> UsageStore {
        let third = ServiceStatus(name: "Codex Account 1a2b3c", iconName: "codex",
                                  sessionResetAt: now.addingTimeInterval(2.5 * 3600), weeklyResetAt: now.addingTimeInterval(3 * 86_400),
                                  sessionRemainingPercent: 24, weeklyRemainingPercent: 57, models: [],
                                  isAvailable: true, statusNote: "Demo data",
                                  account: AccountInfo(plan: "Pro 100", email: "alex.lab@example.net", id: "lab"), observedAt: now)
        return UsageStore(services: [DemoData.services(now: now)[0]] + codexAccounts(now: now).services + [third, commandCode(now: now)],
                          currentCodexID: "work")
    }

    static func openAICard(_ example: String, now: Date = Date()) -> some View {
        let official = example == "openai-official"
        let models: [OpenAIStatus.Model] = [
            .init(id: "gpt-4.1-mini"),
            .init(id: "gpt-5.4"),
            .init(id: "a-very-long-model-name-image-preview")
        ]
        var status = OpenAIStatus(state: .working, host: official ? "api.openai.com" : "relay.example.com",
                                  keyHint: "sk-p••••a2b3", checkedAt: now.addingTimeInterval(-180),
                                  balances: [.amount(12.45, currency: "USD")], models: models,
                                  official: official)
        switch example {
        case "openai-multiplier": status.multiplier = .init(value: 0.08, source: .today)
        case "openai-quota":
            status.balances = [.accountQuota(500000), .unlimitedKey]
            status.multiplier = .init(value: 0.08, source: .reported)
        case "openai-rejected": status.state = .rejected
        case "openai-official":
            status.balances = []
            status.models += (1...9).map { OpenAIStatus.Model(id: "example-model-\($0)") }
        case "openai-unavailable":
            status.balances = []
            status.models = [.init(id: "gpt-4.1-mini")]
        default: break
        }
        return OpenAIKeyCard(status: status, checking: false, now: now, copyKey: { true }, configure: {},
                             expanded: example != "openai-quota")
            .padding(11).frame(width: PopoverMetrics.width).background(PopoverBackdrop())
    }

    static func gemini(_ state: GeminiKeyStatus.State = .working, now: Date = Date()) -> GeminiKeyStatus {
        let models = ["gemini-3.8-flash", "gemini-3.5-flash", "gemini-3.5-flash-lite", "gemini-3.1-pro-preview",
                      "gemini-4-neon", "gemini-flash-latest", "gemini-pro-latest", "gemma-4-31b-it"]
        return GeminiKeyStatus(state: state, models: state == .rejected ? [] : models,
                               checkedAt: state == .checking ? nil : now.addingTimeInterval(-12 * 60),
                               keyHint: "AQ.A••••x9Qk", keyID: "preview")
    }

    static func geminiStore(_ state: GeminiKeyStatus.State = .working, now: Date = Date()) -> UsageStore {
        UsageStore(services: DemoData.services(now: now), gemini: gemini(state, now: now),
                   geminiBalance: .init(amount: "$42.50", notedAt: now.addingTimeInterval(-2 * 86_400)))
    }

    static let unlinked = [
        UnlinkedAccount(card: "Claude", iconName: "claude", email: "alex@example.com", accountID: "claude"),
        UnlinkedAccount(card: "Codex Account 1a2b3c", iconName: "codex", email: "alex.work@example.org", accountID: "work"),
        UnlinkedAccount(card: "Claude Desktop", iconName: "claude", org: "org")
    ]

    static func settingsFace(menuBarProviders: Set<MenuBarProvider> = MenuBarProvider.all,
                             colorMode: MenuBarColors.Mode = .standard, store: UsageStore? = nil,
                             unlinked: [UnlinkedAccount] = [], connecting: Bool = false) -> some View {
        SettingsFace(settings: settings(menuBarProviders: menuBarProviders, colorMode: colorMode),
                     language: .constant(AppLanguage.current), editingColor: colorMode == .custom ? .plenty : nil,
                     accounts: (store ?? allCards()).linkedAccounts, unlinked: unlinked, connecting: connecting, onBack: {})
    }

    static let emptyClaude = ServiceStatus(name: "Claude", iconName: "claude", sessionResetAt: nil,
                                           weeklyResetAt: nil, models: [], isAvailable: false,
                                           statusNote: "claude token missing")

    static func savedClaude(now: Date = Date()) -> ServiceStatus {
        let models = DemoData.services(now: now).first?.models ?? []
        return ServiceStatus(name: "Claude", iconName: "claude", sessionResetAt: now.addingTimeInterval(1800),
                             weeklyResetAt: now.addingTimeInterval(86400), sessionRemainingPercent: 0,
                             weeklyRemainingPercent: 81, models: models, isAvailable: true,
                             statusNote: "snapshot", isStale: true, observedAt: now.addingTimeInterval(-7200))
    }

    /// First-run and recovery states: (file name, Claude service, local capture state).
    static func recoveryExamples(now: Date = Date()) -> [(String, ServiceStatus, ClaudeLocalCaptureState)] {
        [
            ("waiting-first-data", emptyClaude, .waiting),
            ("waiting-update", emptyClaude, .outdated),
            ("saved-data", savedClaude(now: now), .waiting),
            ("login-expired", emptyClaude.withStatusNote("token expired — open Claude Code"), .waiting),
            ("rate-limited", emptyClaude.withStatusNote("claude http 429"), .waiting)
        ]
    }

    /// The real popover with a fixed height, for previews (AppKit sizes it in the app).
    static func panel(_ store: UsageStore, capture: ClaudeLocalCaptureState = .ready,
                      hideEmail: Bool? = nil) -> some View {
        PanelPreview(store: store, capture: capture, hideEmail: hideEmail)
    }
}

/// The popover sized as the app sizes the panel: as wide as it asks to be (one column or two) and,
/// without a fixed height, as tall as it reports.
struct PanelPreview: View {
    let store: UsageStore
    var capture: ClaudeLocalCaptureState = .ready
    var authorizationLapsed = false
    var hideEmail: Bool? = nil
    var arrangement: PanelArrangement? = nil
    var columns: PanelColumns? = nil
    var startPages: [String: Int] = [:]
    var height: CGFloat? = 620
    @State private var width = PopoverMetrics.width
    @State private var reportedHeight: CGFloat = 0

    var body: some View {
        PopoverView(store: store, onDismiss: {}, onContentHeightChange: { reportedHeight = $0 },
                    onContentWidthChange: { width = $0 }, settings: PreviewFixtures.settings(capture: capture, authorizationLapsed: authorizationLapsed),
                    appVersion: "1.4.8-personal", arrangementOverride: arrangement, columnsOverride: columns,
                    startPages: startPages)
            .environment(\.hideAccountEmailOverride, hideEmail)
            .frame(width: width, height: height ?? min(PopoverMetrics.maxHeight, max(120, reportedHeight)))
    }
}

/// `--render-preview <dir>/name.png` → PNGs of the real views, dark and light, without the .app:
/// `scripts/preview.sh` builds the bare binary and runs this in a couple of seconds.
@MainActor
enum PreviewRenderer {
    static func render(store: UsageStore, to url: URL) {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let filter = ProcessInfo.processInfo.environment["PREVIEW_ONLY"].flatMap { $0.isEmpty ? nil : $0 }
        func wanted(_ name: String) -> Bool { filter.map { name.contains($0) } ?? true }
        let now = Date()

        // The real popover, quota face. Its size is whatever it reports, as in the app.
        if wanted("panel") {
            for (suffix, hideEmail) in [("panel", false), ("panel-hidden-email", true)] where wanted(suffix) {
                for dark in [true, false] {
                    snapshot(PanelPreview(store: store, hideEmail: hideEmail, height: nil), dark: dark,
                             to: directory.appendingPathComponent("\(suffix)-\(dark ? "dark" : "light").png"), ownSize: true)
                }
            }
        }
        if wanted("authorization-lapsed") {
            for dark in [true, false] {
                snapshot(PanelPreview(store: store, authorizationLapsed: true, height: nil), dark: dark,
                         to: directory.appendingPathComponent("authorization-lapsed-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
        // The settings face (the back of the card).
        let settingsExamples: [(String, Set<MenuBarProvider>, MenuBarColors.Mode)] = [
            ("settings", MenuBarProvider.all, .standard),
            ("settings-codex-only", [.codex], .standard),
            ("settings-custom-colors", MenuBarProvider.all, .custom)
        ]
        for (name, providers, colorMode) in settingsExamples where wanted(name) {
            for dark in [true, false] {
                snapshot(PreviewFixtures.settingsFace(menuBarProviders: providers, colorMode: colorMode).padding(.vertical, 4)
                            .background(PopoverBackdrop()),
                         dark: dark, to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        // The settings while a separate Antigravity sign-in is open in the browser.
        if wanted("settings-connecting") {
            for dark in [true, false] {
                snapshot(PreviewFixtures.settingsFace(connecting: true).padding(.vertical, 4).background(PopoverBackdrop()),
                         dark: dark, to: directory.appendingPathComponent("settings-connecting-\(dark ? "dark" : "light").png"))
            }
        }
        // A panel with every account taken off it.
        if wanted("unlinked-panel") {
            for dark in [true, false] {
                snapshot(PanelPreview(store: UsageStore(services: [], unlinked: PreviewFixtures.unlinked), height: nil),
                         dark: dark, to: directory.appendingPathComponent("unlinked-panel-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
        // First-run and recovery cards.
        for (name, service, capture) in PreviewFixtures.recoveryExamples(now: now) where wanted(name) {
            let recovery = ClaudeUsageGuidance.resolve(service: service, capture: capture).map {
                ClaudeUsageHelp(guidance: $0, refreshing: false, authorize: {}, refresh: {})
            }
            let settings = PreviewFixtures.settings(capture: capture)
            for dark in [true, false] {
                let content = Group {
                    if service.isAvailable {
                        ServiceCard(service: service, now: now, recovery: recovery)
                    } else {
                        SetupCard(service: service, settings: settings, recovery: recovery)
                    }
                }
                .padding(11)
                .background(PopoverBackdrop())
                snapshot(content, dark: dark, to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        if wanted("menu-bar") {
            let services = store.services + [PreviewFixtures.antigravity(now: now), PreviewFixtures.openCodeGo(now: now),
                                             PreviewFixtures.commandCode(now: now)]
            let image = MenuBarRenderer.image(services: services, style: .both, remaining: true, now: now)
            if let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: directory.appendingPathComponent("menu-bar.png"))
            }
        }
        // The widget grid: the default sizes (one account a row, two accounts side by side), every
        // card small, and the same cards pinned to one column.
        let grids: [(String, PanelArrangement, PanelColumns?)] = [
            ("panel-widgets", PanelArrangement(), nil),
            ("panel-widgets-small", PreviewFixtures.allSmall, nil),
            ("panel-widgets-one-column", PanelArrangement(), .one)
        ]
        for (name, arrangement, columns) in grids where wanted(name) {
            for dark in [true, false] {
                snapshot(PanelPreview(store: PreviewFixtures.allCards(now: now), arrangement: arrangement,
                                      columns: columns, height: nil),
                         dark: dark, to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
        // Three accounts of one provider: both pages of the carousel, tiled instead, and in one column.
        let carousels: [(String, PanelArrangement, PanelColumns?, Int)] = [
            ("carousel-first", PanelArrangement(), nil, 0),
            ("carousel-second", PanelArrangement(), nil, 1),
            ("carousel-tiled", PanelArrangement(layouts: ["Codex": .tiled]), nil, 0),
            ("carousel-one-column", PanelArrangement(), .one, 0),
            ("carousel-picked-sizes", PanelArrangement(sizes: [PanelCardID.service("Codex"): .small, PanelCardID.service("Codex Work"): .medium,
                                                               PanelCardID.service("Codex Account 1a2b3c"): .medium]), nil, 0)
        ]
        for (name, arrangement, columns, page) in carousels where wanted(name) {
            for dark in [true, false] {
                snapshot(PanelPreview(store: PreviewFixtures.threeCodexAccounts(now: now), arrangement: arrangement,
                                      columns: columns, startPages: ["Codex": page], height: nil),
                         dark: dark, to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
        for name in ["codex-accounts", "codex-accounts-hidden"] where wanted(name) {
            for dark in [true, false] {
                let view = PreviewFixtures.panel(PreviewFixtures.codexAccounts(now: now), hideEmail: name.hasSuffix("-hidden"))
                snapshot(view, dark: dark, to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"),
                         ownSize: true)
            }
        }
        for name in ["agy-accounts", "agy-unverified"] where wanted(name) {
            let store = PreviewFixtures.agyAccounts(now: now, unverified: name == "agy-unverified")
            for dark in [true, false] {
                let url = directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
                snapshot(PreviewFixtures.panel(store, hideEmail: name == "agy-unverified"), dark: dark, to: url, ownSize: true)
            }
        }
        for cached in [false, true] {
            let name = cached ? "antigravity-cached" : "antigravity-panel"
            guard wanted(name) else { continue }
            let store = PreviewFixtures.store(DemoData.services(now: now) + [PreviewFixtures.antigravity(now: now, cached: cached)])
            for dark in [true, false] {
                snapshot(PreviewFixtures.panel(store), dark: dark,
                         to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
        for cached in [false, true] {
            let name = cached ? "commandcode-cached" : "commandcode-panel"
            guard wanted(name) else { continue }
            // Alone, so the whole card fits the fixed-height preview.
            let store = PreviewFixtures.store([PreviewFixtures.commandCode(now: now, cached: cached)])
            for dark in [true, false] {
                snapshot(PreviewFixtures.panel(store), dark: dark,
                         to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
        for name in ["openai-multiplier", "openai-official", "openai-quota", "openai-rejected", "openai-unavailable"] where wanted(name) {
            for dark in [true, false] {
                snapshot(PreviewFixtures.openAICard(name, now: now), dark: dark,
                         to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        if wanted("openai-multiple") {
            for dark in [true, false] {
                snapshot(PanelPreview(store: PreviewFixtures.openAIMultipleStore(now: now), height: nil),
                         dark: dark, to: directory.appendingPathComponent("openai-multiple-\(dark ? "dark" : "light").png"),
                         ownSize: true)
            }
        }
        let geminiExamples: [(String, GeminiKeyStatus.State)] = [
            ("gemini-panel", .working), ("gemini-rejected", .rejected), ("gemini-unreachable", .unreachable)
        ]
        for (name, state) in geminiExamples where wanted(name) {
            for dark in [true, false] {
                snapshot(PreviewFixtures.panel(PreviewFixtures.geminiStore(state, now: now)), dark: dark,
                         to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
        for cached in [false, true] {
            let name = cached ? "opencode-cached" : "opencode-panel"
            guard wanted(name) else { continue }
            let store = PreviewFixtures.store(DemoData.services(now: now) + [PreviewFixtures.openCodeGo(now: now, cached: cached)])
            for dark in [true, false] {
                snapshot(PreviewFixtures.panel(store), dark: dark,
                         to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"), ownSize: true)
            }
        }
    }

    /// Hosts the view in an offscreen window (ImageRenderer drops native AppKit controls such as
    /// buttons and pickers) and writes a 2x PNG. A solid backdrop stands in for the desktop blur.
    /// The view is one column wide unless it has its own size (`ownSize`, a `PanelPreview`).
    private static func snapshot<V: View>(_ view: V, dark: Bool, to url: URL, ownSize: Bool = false) {
        let content = view.environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: ownSize ? AnyView(content) : AnyView(content.frame(width: PopoverMetrics.width)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PopoverMetrics.width, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = dark ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1)
                                      : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: PopoverMetrics.width, height: 900)
        // Let SwiftUI lay out and settle before sizing: a panel reports its width, then its height.
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let size = host.fittingSize
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let rect = host.bounds
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width * 2), pixelsHigh: Int(rect.height * 2),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = rect.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        window.backgroundColor.setFill()
        rect.fill()
        NSGraphicsContext.restoreGraphicsState()
        host.cacheDisplay(in: rect, to: bitmap)
        if let png = bitmap.representation(using: .png, properties: [:]) { try? png.write(to: url) }
        window.close()
    }
}
