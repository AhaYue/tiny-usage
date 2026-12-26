import Foundation
import Security

@MainActor
final class UsageStore: ObservableObject {
    @Published var services: [ServiceStatus]
    @Published var isRefreshing = false
    private let source = LiveUsageDataSource()
    /// Per-service fetch cooldown: while `Date()` is before the stored value, that service is
    /// served from its snapshot instead of hitting the network (set after an HTTP 429 / expired
    /// token; cleared on the next live success). Stops Tiny Usage hammering a failing endpoint.
    private var schedule: AdaptiveUsageSchedule
    private var pendingRefresh = false
    private var pendingAuthorization = false
    private var openCodeConfigurationRevision = 0
    private var commandCodeConfigurationRevision = 0
    private var antigravityConfigurationRevision = 0

    @Published private(set) var antigravityAccounts: [AntigravityAccount] = []
    @Published private(set) var currentAgyEmail: String?
    @Published private(set) var currentCodexID: String?
    private var codexIdentityCheck: Task<Void, Never>?
    @Published private(set) var refreshingAgy: Set<UUID> = []
    @Published var connectingAgy = false
    private var identityCheck: Task<Void, Never>?
    private var identityCheckedAt = Date.distantPast
    private var identityUnknown = false
    private var accountTasks: [UUID: Task<Void, Never>] = [:]
    private var dueAccounts: Set<String> = []
    private let agyQuery: () -> AntigravityQuery?

    /// The Gemini API key card, apart from `services`: it has no quota, so it stays out of the menu
    /// bar, the low-quota alerts and the "couldn't fetch" banner. nil = no key saved.
    @Published var gemini: GeminiKeyStatus?
    @Published var checkingGemini = false
    @Published var geminiBalance: GeminiKeyConfiguration.ManualBalance?
    var geminiRevision = 0
    @Published var openAI: [OpenAIStatus] = []
    @Published var checkingOpenAI: Set<String> = []
    var openAITasks: [String: Task<Void, Never>] = [:]

    /// Claude and Codex logins the user unlinked. Each has a row in Settings that links it again.
    @Published private(set) var unlinked: [UnlinkedAccount]

    init(services: [ServiceStatus]? = nil, unlinked: [UnlinkedAccount] = [], accounts: [AntigravityAccount] = [],
         currentAgyEmail: String? = nil, currentCodexID: String? = nil,
         agyQuery: @escaping () -> AntigravityQuery? = AntigravityQuery.installed,
         schedule: AdaptiveUsageSchedule = AdaptiveUsageSchedule(), gemini: GeminiKeyStatus? = nil,
         geminiBalance: GeminiKeyConfiguration.ManualBalance? = nil, openAI: [OpenAIStatus] = []) {
        self.geminiBalance = services == nil ? GeminiKeyConfiguration.balance() : geminiBalance
        let profiles = services == nil && AntigravityConfiguration.isEnabled ? AntigravityAccount.load() : accounts
        self.agyQuery = agyQuery
        self.schedule = schedule
        self.gemini = services == nil && GeminiKeyConfiguration.isConfigured ? GeminiKeyStatus.load() : gemini
        self.openAI = openAI
        let unlinked = services == nil ? UnlinkedAccount.load() : unlinked
        self.unlinked = unlinked
        self.services = services ?? source.initialStatuses(accounts: profiles).filter { !unlinked.hides($0) }
        self.antigravityAccounts = profiles
        self.currentAgyEmail = currentAgyEmail
        self.currentCodexID = currentCodexID
    }

    var menuBarServices: [ServiceStatus] {
        services.filter { status in
            guard status.iconName == AntigravityConfiguration.iconName, !antigravityAccounts.isEmpty else { return true }
            return isCurrentAgy(status)
        }
    }

    func isCurrentAgy(_ status: ServiceStatus) -> Bool {
        guard let currentAgyEmail else { return false }
        return antigravityAccounts.contains { $0.email == currentAgyEmail && $0.matches(status) }
    }

    // A login switch can move the current account to a different card before the next quota refresh.
    var currentCodexName: String? {
        guard let currentCodexID, !currentCodexID.isEmpty else { return nil }
        let cards = services.filter { $0.providerTitle == "Codex" && ($0.isAvailable || $0.isStale || $0.name == "Codex") }
        guard cards.count > 1, let match = cards.first(where: { $0.account?.id == currentCodexID }) else { return nil }
        return match.name
    }

    func checkCurrentCodex() {
        codexIdentityCheck?.cancel()
        currentCodexID = nil
        guard services.contains(where: { $0.name.hasPrefix("Codex ") }) else { return }
        codexIdentityCheck = Task { [source] in
            let id = await Task.detached { source.codexAccount(home: nil)?.id }.value
            guard !Task.isCancelled else { return }
            currentCodexID = id
        }
    }

    func sortedForDisplay(_ list: [ServiceStatus]) -> [ServiceStatus] {
        let codex = currentCodexName
        return list.sortedByDisplayOrder { $0.name == codex || isCurrentAgy($0) }
    }

    func checkCurrentAgy(due: Set<String> = []) {
        guard !antigravityAccounts.isEmpty else { return }
        identityCheck?.cancel()
        // Opening the panel may supersede the startup identity check. Keep scheduled work and keep
        // the last known account until `agy login --status` returns so the menu bar doesn't collapse.
        dueAccounts.formUnion(due)
        identityCheckedAt = Date()
        hideResetAgyWindows()
        identityCheck = Task {
            let login = await agyQuery()?.loginStatus() ?? .signedOut
            guard !Task.isCancelled else { return }
            identityUnknown = login == .unknown
            switch login {
            case .signedIn(let email): currentAgyEmail = email
            case .signedOut: currentAgyEmail = nil
            case .unknown: break   // offline: the account known last stays in the menu bar
            }
            if !identityUnknown, let active = antigravityAccounts.first(where: { $0.email == currentAgyEmail && dueAccounts.contains($0.name) }) {
                refreshAccount(active, manual: false)
            }
            dueAccounts.removeAll()
        }
    }

    /// Whether a background refresh asks agy who is signed in, which is a network call of its own: when
    /// the current account's reading is due, or now and then while no added account is the current one.
    private func shouldCheckCurrentAgy(due: Set<String>) -> Bool {
        let current = antigravityAccounts.first { $0.email == currentAgyEmail }
        if let current, !due.contains(current.name) { return false }
        let wait = current != nil || identityUnknown ? 120 : AntigravityConfiguration.minimumInterval
        return Date().timeIntervalSince(identityCheckedAt) >= wait
    }

    /// An inactive account can go a long time between manual reads. Hide individual
    /// windows that have reset, including those in the Claude + GPT group.
    private func hideResetAgyWindows() {
        for account in antigravityAccounts {
            guard let index = services.firstIndex(where: account.matches) else { continue }
            let card = services[index]
            let now = Date()
            if (card.sessionRemainingPercent != nil && (card.sessionResetAt ?? .distantFuture) <= now) ||
                (card.weeklyRemainingPercent != nil && (card.weeklyResetAt ?? .distantFuture) <= now) ||
                card.models.contains(where: { ($0.resetAt ?? .distantFuture) <= now }) {
                services[index] = account.cachedStatus()
            }
        }
    }

    func disconnectAgy(_ account: AntigravityAccount) async throws {
        guard antigravityAccounts.contains(account) else { return }
        // Wait for any child that could still write to this home before removing it.
        let task = accountTasks[account.id]
        task?.cancel()
        await task?.value
        refreshingAgy.remove(account.id)
        accountTasks[account.id] = nil
        try account.disconnect()
        antigravityConfigurationChanged()
    }

    func refreshAccount(_ account: AntigravityAccount, manual: Bool = true) {
        guard antigravityAccounts.contains(account), refreshingAgy.insert(account.id).inserted else { return }
        if manual { checkCurrentAgy() }
        accountTasks[account.id] = Task {
            let status: ServiceStatus
            do {
                guard let query = agyQuery() else { throw AntigravityQuery.Failure.unsupported }
                status = try await query.read(account)
            } catch {
                let note = switch error as? AntigravityQuery.Failure {
                case .identity: "Account unverified. Reconnect in Settings."
                case .isolation: "Couldn't verify that the private agy profile is signed out. Try again."
                case .unsupported: "Install agy 1.5.28 or later to add an account."
                default: "Couldn't refresh this account."
                }
                status = account.cachedStatus().markedStale(note)
            }
            guard !Task.isCancelled else { return }
            defer {
                refreshingAgy.remove(account.id)
                accountTasks[account.id] = nil
                if refreshingAgy.isEmpty { checkCurrentAgy() }
            }
            guard antigravityAccounts.contains(account), account.matches(status),
                  let index = services.firstIndex(where: account.matches) else { return }
            source.saveSnapshot(status)
            schedule.record(status, now: Date(), mode: RefreshMode.current)
            services[index] = status
        }
    }

    /// Takes a Claude or Codex login off the panel and stops reading it, until `relink`. Recorded before
    /// its files go, so a refresh or renewal under way can't bring them back.
    func unlink(_ status: ServiceStatus) throws {
        let before = unlinked
        let desktop = LiveUsageDataSource.claudeDesktopCardName
        let entry = UnlinkedAccount(status, coversDesktop: status.name == "Claude"
            && !services.contains { $0.name == desktop } && !before.contains { $0.card == desktop })
        setUnlinked(before.filter { $0.id != entry.id } + [entry])
        do { try source.forget(status) } catch {
            setUnlinked(before)
            throw error
        }
        schedule.remove(status.name)
        services.removeAll { unlinked.hides($0) }
    }

    func relink(_ account: UnlinkedAccount) {
        setUnlinked(unlinked.filter { $0.id != account.id })
        schedule.remove(account.card)
        refresh(force: true)
    }

    private func setUnlinked(_ list: [UnlinkedAccount]) {
        unlinked = list
        UnlinkedAccount.save(list)
    }

    func openCodeConfigurationChanged() {
        openCodeConfigurationRevision += 1
        schedule.remove(OpenCodeGoConfiguration.name)
        services.removeAll { $0.name == OpenCodeGoConfiguration.name }
        refresh(force: true)
    }

    func commandCodeConfigurationChanged() {
        commandCodeConfigurationRevision += 1
        schedule.remove(CommandCodeConfiguration.name)
        services.removeAll { $0.name == CommandCodeConfiguration.name }
        refresh(force: true)
    }

    func antigravityConfigurationChanged() {
        antigravityConfigurationRevision += 1
        identityCheck?.cancel()
        dueAccounts.removeAll()
        for task in accountTasks.values { task.cancel() }
        accountTasks.removeAll()
        refreshingAgy.removeAll()
        for account in antigravityAccounts { schedule.remove(account.name) }
        antigravityAccounts = AntigravityConfiguration.isEnabled ? AntigravityAccount.load() : []
        if !antigravityAccounts.contains(where: { $0.email == currentAgyEmail }) {
            currentAgyEmail = nil
        }
        schedule.remove(AntigravityConfiguration.name)
        services.removeAll { $0.iconName == AntigravityConfiguration.iconName }
        services += antigravityAccounts.map { $0.cachedStatus() }
        Task { await AntigravityCLIUsage.shared.invalidateCache() }
        refresh(force: true)
    }

    /// Services whose "couldn't fetch" banner the user dismissed. Persisted so it survives a
    /// relaunch, but cleared as soon as the service reports data again — otherwise one dismissal
    /// would silence every future outage for that provider.
    @Published private(set) var dismissedUnavailable: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: UsageStore.dismissedKey) ?? [])

    private static let dismissedKey = "popover.dismissedUnavailable"

    func dismissUnavailable(_ name: String) {
        guard dismissedUnavailable.insert(name).inserted else { return }
        UserDefaults.standard.set(Array(dismissedUnavailable), forKey: Self.dismissedKey)
    }

    /// Only the explicit Authorize action passes `userInitiated: true` to permit a keychain dialog.
    /// Manual refresh, panel opening, and background refresh keep keychain access silent. An
    /// authorization asked for mid-refresh is queued, not dropped.
    func refresh(userInitiated: Bool = false, force: Bool = false) {
        guard !isRefreshing else {
            pendingRefresh = pendingRefresh || force || userInitiated
            pendingAuthorization = pendingAuthorization || userInitiated
            return
        }
        isRefreshing = true
        let now = Date()
        let openCode = OpenCodeGoConfiguration.name
        if services.first(where: { $0.name == openCode })?.sourceID != OpenCodeGoConfiguration.currentSourceID() {
            schedule.remove(openCode)
        }
        let commandCode = CommandCodeConfiguration.name
        if services.first(where: { $0.name == commandCode })?.sourceID != CommandCodeConfiguration.currentSourceID() {
            schedule.remove(commandCode)
        }
        let commandCodeRevision = commandCodeConfigurationRevision
        let skip = schedule.skipped(now: now, manual: force || userInitiated)
        let openCodeRevision = openCodeConfigurationRevision
        let antigravityRevision = antigravityConfigurationRevision
        let antigravity = AntigravityConfiguration.name
        let manualRefresh = force || userInitiated
        let useDefaultAgy = antigravityAccounts.isEmpty
        if !useDefaultAgy {
            // Background checks follow the current CLI user. Only a manual global refresh
            // (including initial connection) requests quota for both accounts.
            let due = Set(antigravityAccounts.map(\.name)).subtracting(skip)
            if manualRefresh { checkCurrentAgy() }
            else if shouldCheckCurrentAgy(due: due) { checkCurrentAgy(due: due) }
            else { hideResetAgyWindows() }
            if manualRefresh {
                for account in antigravityAccounts where due.contains(account.name) {
                    refreshAccount(account, manual: false)
                }
            }
        }
        let source = self.source
        let unlinkedAtStart = unlinked
        Task {
            let fetched = await Task.detached(priority: .userInitiated) {
                await source.fetchAll(skip: skip, userInitiated: userInitiated, force: manualRefresh,
                                      useDefaultAgy: useDefaultAgy, unlinked: unlinkedAtStart)
            }.value
            // Unlinked while the refresh was out: neither shown nor kept.
            for status in fetched where unlinked.hides(status) { try? source.forget(status) }
            let result = fetched.filter { !unlinked.hides($0) }
            defer {
                self.isRefreshing = false
                if self.pendingRefresh {
                    let authorize = self.pendingAuthorization
                    self.pendingRefresh = false
                    self.pendingAuthorization = false
                    self.refresh(userInitiated: authorize, force: true)
                }
            }
            let currentOpenCodeID = OpenCodeGoConfiguration.currentSourceID()
            let currentCommandCodeID = CommandCodeConfiguration.currentSourceID()
            let current = result.filter {
                if $0.name == openCode {
                    return openCodeConfigurationRevision == openCodeRevision &&
                        currentOpenCodeID != nil && $0.sourceID == currentOpenCodeID
                }
                if $0.name == commandCode {
                    return commandCodeConfigurationRevision == commandCodeRevision &&
                        currentCommandCodeID != nil && $0.sourceID == currentCommandCodeID
                }
                if $0.name == antigravity {
                    return antigravityConfigurationRevision == antigravityRevision && AntigravityConfiguration.isEnabled
                }
                return true
            }
            let mode = RefreshMode.current
            for status in current where !skip.contains(status.name) { self.schedule.record(status, now: Date(), mode: mode) }
            // Without the CLI's card beside it, Claude Desktop reports even when there is nothing to show
            // (see `fetchClaudeDesktopCard`): enough for the schedule, not for an icon in the menu bar.
            let shown = current.filter { $0.name != LiveUsageDataSource.claudeDesktopCardName || $0.isAvailable || $0.isStale }
            let resolved = shown.map { status -> ServiceStatus in
                guard skip.contains(status.name), let previous = self.services.first(where: { $0.name == status.name }),
                      previous.sourceID == status.sourceID, previous.account?.id == status.account?.id,
                      previous.isAvailable, !previous.isStale, let observed = previous.observedAt,
                      Date().timeIntervalSince(observed) < 1800,
                      previous.quotaResetDates.allSatisfy({ $0 > Date() }) else { return status }
                // Waiting for the next scheduled request is not a fetch failure. Keep a valid
                // recent reading unless a local source actually supplied newer data.
                if let newer = status.observedAt, newer > observed, status.isAvailable { return status }
                return previous
            }
            // Individual account refreshes finish independently of the other providers.
            // A late global result must never replace a newer per-account reading.
            let profiles = antigravityAccounts.compactMap { account in services.first(where: account.matches) }
            self.forgetRecoveredDismissals(resolved + profiles)
            self.services = (resolved + profiles).sortedByDisplayOrder()
            self.checkCurrentCodex()
        }
    }

    /// Drop dismissals for services that are no longer down, so the banner returns on the next
    /// genuine outage instead of staying hidden forever.
    func forgetRecoveredDismissals(_ result: [ServiceStatus]) {
        let stillDown = Set(result.filter(\.dataUnavailable).map(\.name))
        guard !dismissedUnavailable.isSubset(of: stillDown) else { return }
        dismissedUnavailable.formIntersection(stillDown)
        UserDefaults.standard.set(Array(dismissedUnavailable), forKey: Self.dismissedKey)
    }

}

struct LiveUsageDataSource {
    func initialStatuses(accounts: [AntigravityAccount] = []) -> [ServiceStatus] {
        let claudeAccount = Self.claudeAccount(configFile: ClaudeStatusLineHook.claudeConfigFile)
        let agy = accounts.isEmpty ? [antigravityCachedStatus()].compactMap { $0 } : accounts.map { $0.cachedStatus() }
        return [claudePrimarySnapshot(account: claudeAccount), codexSnapshotOrFallback()]
            + agy + [openCodeGoCachedStatus(), commandCodeCachedStatus()].compactMap { $0 }
    }

    static func fallbackServices() -> [ServiceStatus] {
        [
            ServiceStatus(
                name: "Claude",
                iconName: "claude",
                sessionResetAt: nil,
                weeklyResetAt: nil,
                models: [],
                isAvailable: false,
                statusNote: "no local source"
            ),
            ServiceStatus(
                name: "Codex",
                iconName: "codex",
                sessionResetAt: nil,
                weeklyResetAt: nil,
                models: [],
                isAvailable: false,
                statusNote: "no local source"
            )
        ]
    }

    /// Fetch every service. Services named in `skip` are in a fetch cooldown (e.g. after a 429)
    /// and are served from their snapshot instead of hitting the network. A live fetch that times
    /// out also falls back to the snapshot, so a transient failure never empties a card.
    func fetchAll(skip: Set<String> = [], userInitiated: Bool = false, force: Bool = false,
                  useDefaultAgy: Bool = true, unlinked: [UnlinkedAccount] = []) async -> [ServiceStatus] {
        // A second config dir signed in to a login another card already reads is the same account:
        // one card, not two. Read from local profiles only, so this costs no request.
        let claudeMain = Self.claudeAccount(configFile: ClaudeStatusLineHook.claudeConfigFile)
        let codexMain = codexHome()
        let claudeExtras = Self.distinct(ExtraAccount.claude, seen: claudeMain?.id) {
            Self.claudeAccount(configFile: $0.dir.appendingPathComponent(".claude.json"))
        }.filter { !unlinked.hides($0.0.name, iconName: "claude", account: $0.1) }
        let codexDirs = codexExtraAccounts(mainHome: codexMain)
        // Accounts saved by Tiny Usage (seen in ~/.codex or kept by CC Switch) that no Codex home
        // shows right now: the one CC Switch just switched away from keeps its card.
        @Sendable func owned() -> Set<String> {
            Set(([codexMain] + codexDirs.map(\.dir)).compactMap { codexAccount(home: $0)?.id })
        }
        CodexAccountVault.sync(CodexAccountVault.sources(mainHome: codexMain))
        await CodexAccountVault.renewIfDue(excluding: owned)
        let codexExtras = (codexDirs + CodexAccountVault.accounts(excluding: owned()))
            .filter { !unlinked.hides($0.name, iconName: "codex", account: codexAccount(home: $0.dir)) }
        let readsCodexMain = !unlinked.hides("Codex", iconName: "codex", account: codexAccount(home: codexMain))
        // A manual refresh retries endpoints that refused the login; rate limits still hold.
        if force { await EndpointBackoff.shared.retryRejected() }

        return await withTaskGroup(of: [ServiceStatus].self) { group in
            group.addTask {
                // Claude.app's card follows the CLI's, or its own schedule when that one is unlinked.
                let paced = unlinked.hides("Claude", iconName: "claude", account: claudeMain) ? Self.claudeDesktopCardName : "Claude"
                if skip.contains(paced) {
                    return self.claudeSavedCards(main: { account in
                        if let org = account?.org { self.noteClaudeAccount(org, profileID: account?.id) }
                        return self.readClaudeHookUsage(maxAge: 30 * 60).map {
                            self.claudeCardFromHook($0).withAccount(account)
                        } ?? self.claudePrimarySnapshot(account: account)
                    }, unlinked: unlinked)
                }
                // Claude Code's own `/usage` may follow two failed requests, and takes a while on a slow network.
                if let cards = await withTimeout(seconds: 28, operation: {
                    await fetchClaudeCards(userInitiated: userInitiated, unlinked: unlinked)
                }) { return cards }
                return self.claudeSavedCards(main: { self.claudePrimarySnapshot(account: $0) }, unlinked: unlinked)
            }
            if readsCodexMain {
                group.addTask {
                    if skip.contains("Codex") { return [self.codexLocalOrSnapshot(home: codexMain)] }
                    return [await withTimeout(seconds: 8) { await fetchCodex(home: codexMain) }
                        ?? self.codexSnapshotOrFallback(home: codexMain)]
                }
            }
            // Second logins (`~/.claude-work`, `~/.codex-work`): one card each, only when the dir exists.
            for (extra, account) in claudeExtras {
                group.addTask {
                    if skip.contains(extra.name) {
                        return [self.snapshotOrFallback(extra.name, iconName: "claude").withAccount(account)]
                    }
                    return [(await withTimeout(seconds: 8) {
                        await fetchClaudeExtraAccount(name: extra.name, dir: extra.dir, userInitiated: userInitiated,
                                                     accountID: account?.id)
                    } ?? self.snapshotOrFallback(extra.name, iconName: "claude")).withAccount(account)]
                }
            }
            for extra in codexExtras {
                group.addTask {
                    if skip.contains(extra.name) { return [self.codexLocalOrSnapshot(name: extra.name, home: extra.dir)] }
                    return [await withTimeout(seconds: 8) { await fetchCodex(name: extra.name, home: extra.dir) }
                        ?? self.codexSnapshotOrFallback(name: extra.name, home: extra.dir)]
                }
            }
            if useDefaultAgy && AntigravityConfiguration.isEnabled {
                group.addTask {
                    if skip.contains(AntigravityConfiguration.name) {
                        return [self.antigravityCachedStatus()].compactMap { $0 }
                    }
                    if let result = await withTimeout(seconds: 28, operation: { await fetchAntigravity(force: force) }) {
                        return [result].compactMap { $0 }
                    }
                    return [self.antigravityCachedStatus()].compactMap { $0 }
                }
            }
            if OpenCodeGoConfiguration.mode != .disabled {
                group.addTask {
                    if skip.contains(OpenCodeGoConfiguration.name) {
                        return [self.openCodeGoCachedStatus()].compactMap { $0 }
                    }
                    if let result = await withTimeout(seconds: 8, operation: { await fetchOpenCodeGo() }) {
                        return [result].compactMap { $0 }
                    }
                    return [self.openCodeGoCachedStatus()].compactMap { $0 }
                }
            }
            if CommandCodeConfiguration.mode != .disabled {
                group.addTask {
                    if skip.contains(CommandCodeConfiguration.name) {
                        return [self.commandCodeCachedStatus()].compactMap { $0 }
                    }
                    // Three requests in a row (who, then credits and plan together).
                    if let result = await withTimeout(seconds: 14, operation: { await fetchCommandCode() }) {
                        return [result].compactMap { $0 }
                    }
                    return [self.commandCodeCachedStatus()].compactMap { $0 }
                }
            }

            var out: [ServiceStatus] = []
            for await items in group {
                out.append(contentsOf: items)
            }
            return out.sortedByDisplayOrder()
        }
    }

    /// Second logins paired with their account, dropping any whose login a card already reads
    /// (`seen` is the main card's) or an earlier dir already holds. A dir whose profile can't be
    /// read is kept — better a card too many than a login silently missing.
    static func distinct(_ extras: [ExtraAccount], seen main: String?,
                         account: (ExtraAccount) -> AccountInfo?) -> [(ExtraAccount, AccountInfo?)] {
        var seen = Set([main].compactMap { $0 })
        return extras.compactMap { extra in
            let info = account(extra)
            if let id = info?.id, !seen.insert(id).inserted { return nil }
            return (extra, info)
        }
    }

    func remainingPercent(fromUsed used: Double) -> Int {
        guard used.isFinite, used < 100 else { return 0 }
        return max(1, Int(min(100, 100 - used).rounded()))
    }

    /// Claude pay-as-you-go billing from the usage API's `extra_usage: { is_enabled, monthly_limit,
    /// used_credits, utilization, currency }`. Returns nil when not enabled (Pro without overage), so
    /// the row is omitted — matching the issue's "fall back silently when billing isn't applicable".



    // MARK: - Generic last-known snapshot (shared by all services)

    /// Where Tiny Usage keeps its caches and snapshots.
    static var userHome: URL {
        if let path = ProcessInfo.processInfo.environment["TINY_USAGE_TEST_HOME"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static var supportDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["TINY_USAGE_TEST_HOME"], !path.isEmpty {
            return URL(fileURLWithPath: path).appendingPathComponent("Library/Application Support/Tiny Usage")
        }
        if let path = ProcessInfo.processInfo.environment["TINY_USAGE_HOME"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return userHome.appendingPathComponent("Library/Application Support/Tiny Usage")
    }

    func snapshotURL(for service: String) -> URL {
        Self.supportDirectory.appendingPathComponent("\(service.lowercased())_snapshot.json")
    }

    /// Persist the last live reading of any service so it can be shown (dimmed, marked stale)
    /// when the live source later fails, instead of the card silently vanishing. Never persists
    /// an unavailable reading. Captures the two account-level windows (Claude/Codex) and/or the
    /// per-model rows; every key is optional, so each service writes only what it has.
    func saveSnapshot(_ status: ServiceStatus) {
        guard status.isAvailable, !status.isStale else { return }
        let hasData = status.sessionRemainingPercent != nil
            || status.weeklyRemainingPercent != nil
            || status.monthlyRemainingPercent != nil
            || !status.models.isEmpty
        guard hasData else { return }

        let iso = ISO8601DateFormatter()
        var payload: [String: Any] = ["version": 2, "savedAt": iso.string(from: status.observedAt ?? Date())]
        if let p = status.sessionRemainingPercent { payload["sessionRemainingPercent"] = p }
        if let p = status.weeklyRemainingPercent { payload["weeklyRemainingPercent"] = p }
        if let p = status.monthlyRemainingPercent { payload["monthlyRemainingPercent"] = p }
        if let d = status.sessionResetAt { payload["sessionResetAt"] = iso.string(from: d) }
        if let d = status.weeklyResetAt { payload["weeklyResetAt"] = iso.string(from: d) }
        if let d = status.monthlyResetAt { payload["monthlyResetAt"] = iso.string(from: d) }
        if let sourceID = status.sourceID { payload["sourceID"] = sourceID }
        // Without the window's real length a restored snapshot falls back to "7 days", which both
        // mislabels a longer window (ChatGPT Go's ~30-day one) and rolls a lapsed reset forward by
        // the wrong step.
        if let s = status.weeklyWindowSeconds { payload["weeklyWindowSeconds"] = s }
        // Which login the numbers belong to, so a card shown from its snapshot still names it.
        if let plan = status.account?.plan { payload["plan"] = plan }
        if let email = status.account?.email { payload["email"] = email }
        if let id = status.account?.id { payload["accountID"] = id }
        if let org = status.account?.org { payload["org"] = org }
        if !status.models.isEmpty {
            payload["models"] = status.models.map { m -> [String: Any] in
                var dict: [String: Any] = ["name": m.name, "remainingPercent": m.remainingPercent]
                if let reset = m.resetAt { dict["resetAt"] = iso.string(from: reset) }
                if let valueText = m.valueText { dict["valueText"] = valueText }
                if let w = m.window { dict["window"] = (w == .weekly) ? "weekly" : "session" }
                // Without these a restored card loses its grouping: renewal passes fall out of their
                // chip and a plan's extra quota reads as a single-model limit.
                if let g = m.groupLabel { dict["groupLabel"] = g }
                if let sym = m.symbol { dict["symbol"] = sym }
                if let c = m.caption { dict["caption"] = c }
                if m.isLow { dict["isLow"] = true }
                return dict
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let url = snapshotURL(for: status.name)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Write `data` to `targetURL` without ever exposing it through a world-readable window. The usual
    /// `write(.atomic)` + `setAttributes(0o600)` leaves the file briefly at the umask default (e.g.
    /// 0644) before the chmod — a TOCTOU window where another local process could read a token. Instead,
    /// create a temp file already at `permissions`, then atomically swap it in. Used for the credential/
    /// token writes (Codex auth, Claude credential file), not the non-secret quota snapshots.
    static func secureAtomicWrite(data: Data, to targetURL: URL, permissions: Int = 0o600) throws {
        let fm = FileManager.default
        // Follow symlinks to the real file: if the credential path is a symlink (a common dotfile-
        // manager pattern, e.g. ~/.codex/auth.json → elsewhere), update the linked file and keep the
        // link, rather than replacing the symlink node itself and stranding the real file. The old
        // `write(.atomic)` wrote through the link, so this preserves that behaviour.
        let target = targetURL.resolvingSymlinksInPath()
        let dir = target.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let tempURL = dir.appendingPathComponent(UUID().uuidString)
        guard fm.createFile(atPath: tempURL.path, contents: data,
                            attributes: [.posixPermissions: permissions]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            if fm.fileExists(atPath: target.path) {
                // `.usingNewMetadataOnly` keeps the temp's restrictive permissions instead of
                // inheriting the original file's (which may be looser).
                _ = try fm.replaceItemAt(target, withItemAt: tempURL, options: .usingNewMetadataOnly)
            } else {
                try fm.moveItem(at: tempURL, to: target)
            }
        } catch {
            try? fm.removeItem(at: tempURL)
            throw error
        }
    }

    /// Load a service's snapshot, classifying each window by reset time: a window whose reset is
    /// still in the future shows its cached percent; one that has already reset is blanked (the
    /// real quota has refilled). Any fresh window/model → a normal (available) card from cache;
    /// all stale → a dimmed `isStale` card marked with `staleNote`, still visible so the service
    /// never vanishes. Returns nil only when the file is missing, corrupt, or past the 30-day cap.
    func loadSnapshot(for service: String, iconName: String,
                              freshNote: String = "snapshot", staleNote: String = "out of date") -> ServiceStatus? {
        guard let data = try? Data(contentsOf: snapshotURL(for: service)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let now = Date()
        // Past ~30 days a snapshot is archaeology, not data.
        if let savedRaw = root["savedAt"] as? String, let saved = parseISO8601(savedRaw),
           now.timeIntervalSince(saved) > 30 * 24 * 3_600 {
            return nil
        }

        let allModels: [ModelStatus] = (root["models"] as? [[String: Any]] ?? []).compactMap { dict in
            guard let name = dict["name"] as? String else { return nil }
            let percent = dict["remainingPercent"] as? Int ?? 0
            let reset = (dict["resetAt"] as? String).flatMap { parseISO8601($0) }
            let window: ModelWindow? = switch dict["window"] as? String {
            case "weekly": .weekly
            case "session": .session
            default: nil
            }
            // Earlier snapshots stored translated grouping labels.
            let storedGroup = dict["groupLabel"] as? String
            let group: String? = switch storedGroup {
            case "Renewal credit", "Reset credit", "重置卡": ModelStatus.renewalCreditGroup
            default: storedGroup
            }
            let storedCaption = dict["caption"] as? String
            let caption: String? = if group == ModelStatus.renewalCreditGroup {
                switch storedCaption {
                case "Weekly quota", "周配额": ModelStatus.weeklyRenewalScope
                case "All models", "全部模型": ModelStatus.allModelsRenewalScope
                default: storedCaption
                }
            } else {
                storedCaption
            }
            return ModelStatus(name: name, remainingPercent: percent, resetAt: reset,
                               valueText: dict["valueText"] as? String, isLow: dict["isLow"] as? Bool ?? false,
                               window: window, caption: caption,
                               symbol: dict["symbol"] as? String, groupLabel: group)
        }
        let sessionReset = (root["sessionResetAt"] as? String).flatMap { parseISO8601($0) }
        let weeklyReset = (root["weeklyResetAt"] as? String).flatMap { parseISO8601($0) }
        let monthlyReset = (root["monthlyResetAt"] as? String).flatMap { parseISO8601($0) }
        // Absent in snapshots written before this key existed — nil then, and the callers fall back
        // to the 7-day default exactly as they did before. Bounds-checked because the on-disk value
        // is untrusted: a corrupt/hand-edited number outside (6h, 366d] would trap in the
        // Double→Int of quotaWindowDays (e.g. 1e300) or hang rollForward's stepping loop (≤0).
        let weeklyWindow = (root["weeklyWindowSeconds"] as? NSNumber)
            .map(\.doubleValue)
            .flatMap { $0.isFinite && $0 > 6 * 3600 && $0 <= 366 * 86_400 ? $0 : nil }
        let plan = root["plan"] as? String, email = root["email"] as? String
        let id = root["accountID"] as? String, org = root["org"] as? String
        let account = plan == nil && email == nil && id == nil && org == nil ? nil : AccountInfo(plan: plan, email: email, id: id, org: org)

        return staleClassifiedCard(
            name: service, iconName: iconName,
            sessionPct: root["sessionRemainingPercent"] as? Int, sessionReset: sessionReset,
            weeklyPct: root["weeklyRemainingPercent"] as? Int, weeklyReset: weeklyReset,
            weeklyWindowSeconds: weeklyWindow,
            monthlyPct: root["monthlyRemainingPercent"] as? Int, monthlyReset: monthlyReset,
            models: allModels, freshNote: freshNote, staleNote: staleNote)?
            .withAccount(account).withObservedAt((root["savedAt"] as? String).flatMap(parseISO8601))
            .withSourceID(root["sourceID"] as? String)
    }

    /// Standard reset periods for the quota windows both providers expose: a 5-hour session and a
    /// 7-day week. Used only to roll a *lapsed* last-known reset forward to the next boundary so the
    /// countdown stays meaningful (the window itself really did refill); the live fetch always carries
    /// the exact `resets_at`.
    static let sessionResetPeriod: TimeInterval = 5 * 60 * 60
    static let weeklyResetPeriod: TimeInterval = 7 * 24 * 60 * 60

    /// A cached window keeps its last percentage until its recorded reset. After that, its
    /// current percentage is unknown until the provider supplies another reading.
    func staleClassifiedCard(name: String, iconName: String,
                                     sessionPct: Int?, sessionReset: Date?,
                                     weeklyPct: Int?, weeklyReset: Date?,
                                     weeklyWindowSeconds: TimeInterval? = nil,
                                     monthlyPct: Int? = nil, monthlyReset: Date? = nil,
                                     models: [ModelStatus],
                                     freshNote: String, staleNote: String) -> ServiceStatus? {
        guard sessionPct != nil || weeklyPct != nil || monthlyPct != nil || !models.isEmpty else { return nil }
        let now = Date()
        func window(_ pct: Int?, _ reset: Date?) -> (pct: Int?, reset: Date?, live: Bool) {
            guard let pct else { return (nil, nil, false) }
            let live = reset.map { now < $0 } ?? true
            return live ? (pct, reset, true) : (nil, reset, false)
        }

        let s = window(sessionPct, sessionReset)
        let w = window(weeklyPct, weeklyReset)
        let month = window(monthlyPct, monthlyReset)
        // Value rows carry no resetting percentage.
        let rows = models.compactMap { m -> (row: ModelStatus, live: Bool)? in
            if m.valueText != nil { return (m, true) }
            let live = m.resetAt.map { now < $0 } ?? true
            if live { return (m, true) }
            return nil
        }

        let anyLive = s.live || w.live || month.live || rows.contains { $0.live }
        return ServiceStatus(
            name: name, iconName: iconName,
            sessionResetAt: s.reset, weeklyResetAt: w.reset,
            sessionRemainingPercent: s.pct, weeklyRemainingPercent: w.pct,
            weeklyWindowSeconds: weeklyWindowSeconds,
            monthlyResetAt: month.live ? month.reset : nil,
            monthlyRemainingPercent: month.pct,
            models: rows.map(\.row),
            isAvailable: true,
            statusNote: anyLive ? freshNote : staleNote,
            isStale: true)
    }

    /// Last-known snapshot for a service, else its hidden fallback card. Used when a fetch is
    /// skipped (cooldown) or times out, so the card shows stale data instead of disappearing.
    func snapshotOrFallback(_ name: String, iconName: String) -> ServiceStatus {
        loadSnapshot(for: name, iconName: iconName)
            ?? Self.fallbackServices().first { $0.name == name }
            ?? unavailableService(name: name, iconName: iconName, models: [])
    }



    func unavailableService(name: String, iconName: String, models: [String], note: String? = nil) -> ServiceStatus {
        ServiceStatus(
            name: name,
            iconName: iconName,
            sessionResetAt: nil,
            weeklyResetAt: nil,
            models: models.map { ModelStatus(name: $0, remainingPercent: 0, resetAt: nil) },
            isAvailable: false,
            statusNote: note ?? "source unavailable"
        )
    }

    func latestJSONLFile(in directory: URL) -> URL? {
        latestFile(in: directory, pathExtension: "jsonl")
    }

    func latestFile(in directory: URL, pathExtension: String) -> URL? {
        guard let e = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return nil
        }
        var latest: (URL, Date)?
        while let raw = e.nextObject() {
            guard let url = raw as? URL, url.pathExtension == pathExtension,
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let date = values.contentModificationDate else { continue }
            if latest == nil || date > latest!.1 {
                latest = (url, date)
            }
        }
        return latest?.0
    }



    /// Claude stores `expiresAt` as epoch milliseconds (distinct from the ISO8601 used elsewhere).
    func epochMillisToDate(_ raw: Any?) -> Date? {
        guard let ms = doubleValue(raw), ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    static let claudeKeychainService = "Claude Code-credentials"


    func decodeJWTPayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = (4 - base64.count % 4) % 4
        if padding > 0 {
            base64 += String(repeating: "=", count: padding)
        }
        guard let data = Data(base64Encoded: base64),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return payload
    }

    func jwtExpiry(_ token: String) -> Date? {
        guard let payload = decodeJWTPayload(token),
              let exp = doubleValue(payload["exp"]) else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }


    func doubleValue(_ raw: Any?) -> Double? {
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        if let value = raw as? NSNumber { return value.doubleValue }
        if let value = raw as? String { return Double(value) }
        return nil
    }

    func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    func parseISO8601(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }

        let standard = ISO8601DateFormatter()
        return standard.date(from: raw)
    }

    func extractFlag(_ key: String, from command: String) -> String? {
        // Handles both --key value and --key=value styles
        let pattern = "\(NSRegularExpression.escapedPattern(for: key))(?:[\\s=]+)([^\\s]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = command as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let m = regex.firstMatch(in: command, range: range), m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}

func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async -> T
) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await operation() }
        group.addTask {
            let nanos = UInt64(max(0, seconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

