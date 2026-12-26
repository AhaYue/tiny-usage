import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UserNotifications

private final class QuotaPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    // An accessory app has no Edit menu to route shortcuts to the active text field.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
           let editor = firstResponder as? NSTextView, editor.isFieldEditor {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": editor.selectAll(nil); return true
            case "c": editor.copy(nil); return true
            case "v": editor.paste(nil); return true
            case "x": editor.cut(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    override public init() {
        demo = ["--demo", "--render-preview", "--smoke-test"].contains { CommandLine.arguments.contains($0) }
        store = UsageStore(services: demo ? DemoData.services() : nil)
        super.init()
    }
    private let store: UsageStore
    private var agySignIn: Task<Void, Never>?
    private var statusItem: NSStatusItem?
    private var panel: QuotaPanel?
    private var timer: Timer?
    private var subscribers: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isSleeping = false
    /// Inputs of the last menu-bar draw (see `renderKey`), so an identical redraw is skipped.
    private var lastRenderKey: String?
    /// When the background tick last read local sources — paces it to `RefreshMode.localInterval`.
    private var lastAutoRefresh: Date?
    private var updater: AppUpdater?
    private let passReminder = ResetPassReminder()
    private let demo: Bool
    private var style: MenuBarRenderer.Style {
        MenuBarRenderer.Style(rawValue: UserDefaults.standard.integer(forKey: "tinyusage.menuStyle")) ?? .bars
    }
    private var remaining: Bool { UserDefaults.standard.bool(forKey: "tinyusage.showRemaining") }

    /// Never shown (the app has no menu bar of its own), but text fields only get ⌘V, ⌘C, ⌘X, ⌘A and
    /// ⌘Z through the main menu's key equivalents. Without it, pasting a key into a dialog just beeped.
    static func editingMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Tiny Usage", action: nil, keyEquivalent: ""))
        menu.addItem(editItem)
        return menu
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["tinyusage.showRemaining": true, "tinyusage.menuStyle": 0])
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = Self.editingMenu()
        if let index = CommandLine.arguments.firstIndex(of: "--render-preview"),
           CommandLine.arguments.indices.contains(index + 1) {
            PreviewRenderer.render(store: store, to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
            NSApp.terminate(nil)
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        store.$services.receive(on: RunLoop.main).sink { [weak self] _ in self?.renderTitle() }.store(in: &subscribers)
        store.$currentAgyEmail.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.renderTitle() }.store(in: &subscribers)
        NSApp.publisher(for: \.effectiveAppearance).receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.renderTitle() }.store(in: &subscribers)
        // The button's own appearance follows the menu bar, which can differ from the app's (a dark
        // wallpaper in light mode). Setting the image re-evaluates it, so this fires in answer to our
        // own draw — harmless only because `renderTitle` skips an identical image (see `renderKey`).
        // Before that guard this loop kept the app at a full core for its whole run.
        item.button?.publisher(for: \.effectiveAppearance, options: [.new]).receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.renderTitle() }.store(in: &subscribers)
        renderTitle()
        wireClaudeHookIfNeeded()
        if !demo { updater = AppUpdater() }
        if !demo, ResetPassReminder.isAvailable { UNUserNotificationCenter.current().delegate = self }
        if !demo, RefreshMode.current != .manual { lastAutoRefresh = Date(); store.refresh() }
        if !demo, RefreshMode.current == .manual { store.checkCurrentAgy() }
        if !demo { store.checkAPIKeys() }
        startTimer()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isSleeping = true; self?.timer?.invalidate(); self?.timer = nil }
        })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isSleeping = false
                // Not a refresh right here: the network is still coming up as the lid opens. The timer's
                // first tick, a minute from now, reads whatever is due.
                self?.startTimer()
                self?.renderTitle()
            }
        })
        if CommandLine.arguments.contains("--show-panel") { showPanel() }
        if let index = CommandLine.arguments.firstIndex(of: "--smoke-test"), CommandLine.arguments.indices.contains(index + 1) {
            runSmokeTest(in: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
        if !demo { showFirstUsePanelIfNeeded() }
    }

    // MARK: - Local first, authorization only for the extras

    static let hookRemovedKey = "tinyusage.claudeHookRemoved"
    static let didAuthorizeKey = "tinyusage.didAuthorizeClaude"

    /// Claude's usage is read locally by default: the status-line hook is wired silently, keeping
    /// any status line the user already has. Only a removal from About keeps it off. Never in demo,
    /// smoke-test or isolated-test runs, which must not touch the real Claude Code config.
    private func wireClaudeHookIfNeeded() {
        guard !demo, !CommandLine.arguments.contains("--smoke-test"),
              ProcessInfo.processInfo.environment["TINY_USAGE_TEST_HOME"] == nil,
              !UserDefaults.standard.bool(forKey: Self.hookRemovedKey) else { return }
        // An app update brings a new capture helper; the installed copy follows it.
        ClaudeStatusLineHook.refreshCapture()
        guard !ClaudeStatusLineHook.isWired() else { return }
        ClaudeStatusLineHook.enable()
    }

    /// About's fallback switch. Removing is remembered so launch doesn't wire it straight back.
    private func setClaudeHook(_ on: Bool) {
        guard !demo else { return }
        if case .failed(let message) = on ? ClaudeStatusLineHook.enable() : ClaudeStatusLineHook.disable() {
            alert(on ? L("Couldn't connect the Claude status line") : L("Couldn't disconnect the Claude status line"), message)
            return
        }
        UserDefaults.standard.set(!on, forKey: Self.hookRemovedKey)
        store.refresh(force: true)
    }


    private static let didOfferLocalKey = "tinyusage.didOfferLocal"

    /// First use opens the inline setup card; enabling capture needs no extra modal.
    private func showFirstUsePanelIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.didOfferLocalKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.didOfferLocalKey)
        if store.services.contains(where: { $0.name == "Claude" && !$0.isAvailable }) { showPanel() }
    }

    /// The only path that may show the macOS keychain dialog, and only after this confirmation.
    /// Only the fact of having asked is remembered (it hides the card's hint): a granted source is
    /// read silently on every refresh from then on, a refused one simply stays unavailable, and
    /// the button can be pressed again.
    private func authorize() {
        guard !demo else { return }
        let alert = NSAlert()
        alert.messageText = L("Authorize viewing Claude reset credits?")
        alert.informativeText = L("Only reads the login credential to query reset credits and the full quota; it doesn't change your login. When macOS asks, choose “Always Allow”; it asks again only after the app is updated.")
        alert.addButton(withTitle: L("Authorize"))
        alert.addButton(withTitle: L("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        UserDefaults.standard.set(true, forKey: Self.didAuthorizeKey)
        store.refresh(userInitiated: true, force: true)
    }

    private func setPassReminder(_ on: Bool) {
        guard !demo, ResetPassReminder.isAvailable else { return }
        UserDefaults.standard.set(on, forKey: ResetPassReminder.enabledKey)
        guard on else { return }
        Task {
            if await ResetPassReminder.requestPermission() { passReminder.check(store.services); return }
            UserDefaults.standard.set(false, forKey: ResetPassReminder.enabledKey)
            hidePanel()
            NSApp.activate(ignoringOtherApps: true)
            alert(L("Reset credit reminder"), L("Allow notifications for Tiny Usage in System Settings → Notifications, then turn this on again."))
            showPanel()
        }
    }

    private func connectAgy() {
        guard !demo, AntigravityConfiguration.isEnabled else { return }
        if let agySignIn { agySignIn.cancel(); return }
        hidePanel()
        NSApp.activate(ignoringOtherApps: true)
        let title = L("Add Antigravity account")
        let prompt = NSAlert()
        prompt.messageText = title
        prompt.informativeText = L("Sign in once per account, including your current one. agy saves each login in a private local file. Only these accounts appear in Tiny Usage. Your usual agy login stays separate.")
        prompt.addButton(withTitle: L("Continue in browser"))
        prompt.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        guard prompt.runModal() == .alertFirstButtonReturn else { showPanel(); return }
        store.connectingAgy = true
        agySignIn = Task {
            defer {
                store.connectingAgy = false
                agySignIn = nil
                showPanel()
            }
            do {
                guard let query = AntigravityQuery.installed() else { throw AntigravityQuery.Failure.unsupported }
                _ = try await query.connect()
                store.antigravityConfigurationChanged()
            } catch {
                guard !Task.isCancelled else { return }
                let detail: String = switch error as? AntigravityQuery.Failure {
                case .unsupported: L("Install agy 1.5.28 or later to add an account.")
                case .isolation: L("Couldn't verify that the private agy profile is signed out. Try again.")
                case .storage: L("agy didn't confirm the private login folder. Sign-in stopped.")
                case .duplicate: L("This account is already connected. Choose a different Google account.")
                default: L("Couldn't verify the separate sign-in. Please try again.")
                }
                NSApp.activate(ignoringOtherApps: true)
                alert(title, detail)
            }
        }
    }

    private func addLogin(_ provider: AddLoginGuide.Provider) {
        guard !demo else { return }
        hidePanel()
        NSApp.activate(ignoringOtherApps: true)
        let signedIn = switch provider {
        case .claude: LiveUsageDataSource.claudeAccount(configFile: ClaudeStatusLineHook.claudeConfigFile) != nil
        case .codex: LiveUsageDataSource().codexAccount(home: nil) != nil
        }
        let guide = AddLoginGuide(provider, signedIn: signedIn)
        let dialog = NSAlert()
        dialog.messageText = guide.title
        dialog.informativeText = guide.detail
        let command = NSTextField(wrappingLabelWithString: guide.command)
        command.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        command.isSelectable = true
        command.frame.size = command.sizeThatFits(NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        dialog.accessoryView = command
        dialog.addButton(withTitle: L("Copy Command"))
        dialog.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        if dialog.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(guide.command, forType: .string)
        }
        showPanel()
    }

    /// Every card's "Unlink Account…". What goes is what Tiny Usage keeps (a key, a separate login, cached
    /// usage); the account it came from is never touched, and the prompt says so.
    private func unlink(_ card: PanelCard) {
        guard !demo else { return }
        hidePanel()
        NSApp.activate(ignoringOtherApps: true)
        let prompt = UnlinkPrompt(card, agyAccounts: store.antigravityAccounts,
                                  hideEmail: UserDefaults.standard.bool(forKey: AccountEmailPrivacy.defaultsKey))
        let dialog = NSAlert()
        dialog.messageText = prompt.title
        dialog.informativeText = prompt.detail
        dialog.addButton(withTitle: L("Unlink")).hasDestructiveAction = true
        dialog.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        guard dialog.runModal() == .alertFirstButtonReturn else { showPanel(); return }
        Task {
            do { try await removeAccount(of: card) }
            catch { alert(prompt.title, error.localizedDescription) }
            showPanel()
        }
    }

    private func removeAccount(of card: PanelCard) async throws {
        switch card {
        case let .openAI(status):
            try OpenAIConfiguration.remove(id: status.id)
            store.openAIConfigurationChanged(id: status.id)
        case .gemini:
            try GeminiKeyConfiguration.save(nil)
            GeminiKeyConfiguration.setBalance(nil)
            store.geminiConfigurationChanged()
        case let .service(service):
            switch service.name {
            case OpenCodeGoConfiguration.name:
                try OpenCodeGoConfiguration.setMode(.disabled)
                store.openCodeConfigurationChanged()
            case CommandCodeConfiguration.name:
                try CommandCodeConfiguration.setMode(.disabled)
                store.commandCodeConfigurationChanged()
            case AntigravityConfiguration.name:
                AntigravityConfiguration.setEnabled(false)
                store.antigravityConfigurationChanged()
            default:
                if let account = store.antigravityAccounts.first(where: { $0.matches(service) }) {
                    try await store.disconnectAgy(account)
                    // Otherwise the Antigravity app's own login would take its place, a card nobody asked for.
                    if store.antigravityAccounts.isEmpty {
                        AntigravityConfiguration.setEnabled(false)
                        store.antigravityConfigurationChanged()
                    }
                } else {
                    try store.unlink(service)
                }
            }
        }
    }

    private func configureOpenCodeGo() {
        guard !demo else { return }
        hidePanel()
        NSApp.activate(ignoringOtherApps: true)

        let dialog = NSAlert()
        dialog.messageText = L("Configure OpenCode Go")
        dialog.informativeText = L("Use the key already connected in OpenCode, or enter a personal key from the Go subscription’s workspace.")
        dialog.addButton(withTitle: L("Use OpenCode key"))
        dialog.addButton(withTitle: L("Enter personal key"))
        dialog.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        let connected = OpenCodeGoConfiguration.mode != .disabled
        if connected {
            dialog.addButton(withTitle: L("Disconnect")).hasDestructiveAction = true
        }
        dialog.addButton(withTitle: L("Open billing"))
        let answer = dialog.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        switch (answer, connected) {
        case (0, _): updateOpenCodeGo(.reuse)
        case (1, _):
            let keyDialog = NSAlert()
            keyDialog.messageText = L("Enter an OpenCode Go key")
            keyDialog.informativeText = L("The key is stored in your Mac’s keychain.")
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.placeholderString = L("Personal API key")
            keyDialog.accessoryView = field
            keyDialog.addButton(withTitle: L("Save"))
            keyDialog.addButton(withTitle: L("Cancel"))
            keyDialog.window.initialFirstResponder = field
            if keyDialog.runModal() == .alertFirstButtonReturn {
                updateOpenCodeGo(.personalKey, personalKey: field.stringValue)
            }
        case (3, true): updateOpenCodeGo(.disabled)
        case (4, true), (3, false):
            if let url = URL(string: "https://opencode.ai/console") { NSWorkspace.shared.open(url) }
            return
        default: break
        }
        showPanel()
    }

    private func updateOpenCodeGo(_ mode: OpenCodeGoConfiguration.Mode, personalKey: String? = nil) {
        do {
            try OpenCodeGoConfiguration.setMode(mode, personalKey: personalKey)
            store.openCodeConfigurationChanged()
        } catch {
            alert(L("Configure OpenCode Go"), error.localizedDescription)
        }
    }

    private func configureCommandCode() {
        guard !demo else { return }
        hidePanel()
        NSApp.activate(ignoringOtherApps: true)

        let dialog = NSAlert()
        dialog.messageText = L("Configure Command Code")
        dialog.informativeText = L("Use the key Command Code CLI saved when you signed in, or enter one of your own. Reading usage spends no credits.")
        dialog.addButton(withTitle: L("Use CLI key"))
        dialog.addButton(withTitle: L("Enter personal key"))
        dialog.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        let connected = CommandCodeConfiguration.mode != .disabled
        if connected { dialog.addButton(withTitle: L("Disconnect")).hasDestructiveAction = true }
        dialog.addButton(withTitle: L("Open billing"))
        let answer = dialog.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        switch (answer, connected) {
        case (0, _): updateCommandCode(.reuse)
        case (1, _):
            let keyDialog = NSAlert()
            keyDialog.messageText = L("Enter a Command Code key")
            keyDialog.informativeText = L("The key stays in Tiny Usage’s data folder, readable only by your account.")
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.placeholderString = L("Personal API key")
            keyDialog.accessoryView = field
            keyDialog.addButton(withTitle: L("Save"))
            keyDialog.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
            keyDialog.window.initialFirstResponder = field
            if keyDialog.runModal() == .alertFirstButtonReturn {
                updateCommandCode(.personalKey, personalKey: field.stringValue)
            }
        case (3, true): updateCommandCode(.disabled)
        case (4, true), (3, false):
            if let url = URL(string: "https://commandcode.ai/billing") { NSWorkspace.shared.open(url) }
            return
        default: break
        }
        showPanel()
    }

    private func updateCommandCode(_ mode: CommandCodeConfiguration.Mode, personalKey: String? = nil) {
        do {
            try CommandCodeConfiguration.setMode(mode, personalKey: personalKey)
            store.commandCodeConfigurationChanged()
        } catch {
            alert(L("Configure Command Code"), error.localizedDescription)
        }
    }

    private func configureOpenAI(id: String? = nil) {
        guard !demo else { return }
        hidePanel()
        NSApp.activate(ignoringOtherApps: true)
        defer { showPanel() }
        let current = id.flatMap(OpenAIConfiguration.load(id:))
        let dialog = NSAlert()
        dialog.messageText = id == nil ? L("Add OpenAI API") : (current?.displayName ?? OpenAIConfiguration.name)
        dialog.informativeText = L("Use a trusted OpenAI or compatible API. The key is saved locally and sent only to this site. Enter a new key if you change the address.")
        let address = NSTextField(frame: NSRect(x: 0, y: 124, width: 320, height: 24))
        let hideAddress = current != nil && UserDefaults.standard.bool(forKey: AccountEmailPrivacy.defaultsKey)
        if hideAddress {
            address.placeholderString = L("Leave empty to keep the hidden address")
        } else {
            address.stringValue = current?.base.absoluteString ?? OpenAIConfiguration.defaultAddress
        }
        let key = NSSecureTextField(frame: NSRect(x: 0, y: 62, width: 320, height: 24))
        key.placeholderString = current == nil ? L("API key") : L("Leave empty to keep the current key")
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        name.placeholderString = L("Optional, e.g. OpenRouter")
        name.stringValue = current?.label ?? ""
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 170))
        for (title, field) in [(L("API base URL"), address), (L("API key"), key), (L("Name (optional)"), name)] {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 0, y: field.frame.maxY + 3, width: 320, height: 16)
            form.addSubview(label)
            form.addSubview(field)
        }
        address.nextKeyView = key
        key.nextKeyView = name
        name.nextKeyView = address
        dialog.accessoryView = form
        dialog.addButton(withTitle: L("Save"))
        dialog.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        let canRemove = id != nil && (current != nil || OpenAIConfiguration.isConfigured)
        if canRemove { dialog.addButton(withTitle: L("Remove key")).hasDestructiveAction = true }
        dialog.window.initialFirstResponder = address
        while true {
            do {
                switch dialog.runModal() {
                case .alertFirstButtonReturn:
                    let entered = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    let url = hideAddress && entered.isEmpty ? current?.base.absoluteString ?? "" : entered
                    let saved: OpenAIConfiguration
                    if let id {
                        saved = try OpenAIConfiguration(id: current?.id ?? id, name: name.stringValue,
                                                        address: url, key: key.stringValue, current: current)
                    } else {
                        saved = try OpenAIConfiguration(name: name.stringValue, address: url, key: key.stringValue)
                    }
                    try saved.save()
                    store.openAIConfigurationChanged(id: saved.id)
                case .alertThirdButtonReturn where canRemove:
                    if let id {
                        try OpenAIConfiguration.remove(id: id)
                        store.openAIConfigurationChanged(id: id)
                    }
                default: return
                }
                return
            } catch {
                alert(dialog.messageText, error.localizedDescription)
            }
        }
    }

    private func configureGemini() {
        guard !demo else { return }
        hidePanel()
        NSApp.activate(ignoringOtherApps: true)

        let configured = GeminiKeyConfiguration.isConfigured
        let dialog = NSAlert()
        dialog.messageText = GeminiKeyConfiguration.name
        dialog.informativeText = L("Enter a Google AI Studio API key. Tiny Usage checks it every 30 minutes by listing models, which uses no tokens. The key stays in Tiny Usage’s data folder, readable only by your account.")
        let keyField = NSSecureTextField(frame: NSRect(x: 0, y: 66, width: 300, height: 24))
        keyField.placeholderString = configured ? L("Leave empty to keep the current key") : L("Gemini API key")
        let amountField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        amountField.placeholderString = L("Optional, e.g. $50")
        amountField.stringValue = GeminiKeyConfiguration.balance()?.amount ?? ""
        keyField.nextKeyView = amountField
        amountField.nextKeyView = keyField
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 112))
        for (text, y) in [(L("API key"), 92.0), (L("Balance (entered by you)"), 26.0)] {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 0, y: y, width: 300, height: 16)
            form.addSubview(label)
        }
        form.addSubview(keyField)
        form.addSubview(amountField)
        dialog.accessoryView = form
        dialog.addButton(withTitle: L("Save"))
        dialog.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        if configured { dialog.addButton(withTitle: L("Remove key")).hasDestructiveAction = true }
        dialog.addButton(withTitle: L("Open AI Studio"))
        dialog.window.initialFirstResponder = keyField
        let answer = dialog.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        do {
            switch (answer, configured) {
            case (0, _):
                // With a key saved, an empty field means "just change the balance".
                let newKey = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !configured || !newKey.isEmpty { try GeminiKeyConfiguration.save(newKey) }
                GeminiKeyConfiguration.setBalance(amountField.stringValue)
                if !configured || !newKey.isEmpty {
                    store.geminiConfigurationChanged()
                } else {
                    store.geminiBalance = GeminiKeyConfiguration.balance()
                }
            case (2, true):
                try GeminiKeyConfiguration.save(nil)
                GeminiKeyConfiguration.setBalance(nil)
                store.geminiConfigurationChanged()
            case (3, true), (2, false):
                if let url = URL(string: "https://aistudio.google.com/apikey") { NSWorkspace.shared.open(url) }
                return
            default: break
            }
        } catch {
            alert(GeminiKeyConfiguration.name, error.localizedDescription)
        }
        showPanel()
    }

    private func copyGeminiKey() -> Bool {
        guard !demo, let key = GeminiKeyConfiguration.key() else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(key, forType: .string)
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isSleeping else { return }
                self.renderTitle()
                // API keys keep their own half-hour clock, whatever the refresh setting.
                if !self.demo { self.store.checkAPIKeys(); self.passReminder.check(self.store.services) }
                // The redraw above is every minute; reading files and the network follows the
                // user's refresh setting.
                let now = Date()
                if !self.demo, RefreshMode.current.tickShouldRefresh(lastRefresh: self.lastAutoRefresh, now: now) {
                    self.lastAutoRefresh = now
                    self.store.refresh()
                }
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return false
    }
    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "tinyusage" {
            switch url.host {
            case "hide": hidePanel()
            case "toggle-display": toggleRemaining()
            case "refresh": if !demo { store.refresh(force: true) }
            default: showPanel()
            }
        }
    }
    public func applicationWillTerminate(_ notification: Notification) {
        agySignIn?.cancel()
        timer?.invalidate()
        removeMonitors()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    private func renderTitle() {
        guard let button = statusItem?.button else { return }
        let selected = MenuBarProvider.selectedServices(from: store.menuBarServices, selection: MenuBarProvider.selection())
        var services = selected.sortedByDisplayOrder()
        // Bound width on crowded menu bars; the tooltip still lists every selected account.
        let budget = max(100, (button.window?.screen?.auxiliaryTopRightArea?.width
            ?? button.window?.screen?.frame.width ?? 900) - 260)
        let style = self.style, remaining = self.remaining, colors = MenuBarColors.load()
        // The time cursor moves once a minute, so a render is only ever needed on a new minute or on
        // changed inputs. Without this, an appearance notification arriving in answer to our own
        // image assignment redrew the title again for as long as the app ran.
        let now = Date()
        let key = MenuBarRenderer.renderKey(services: services, style: style, remaining: remaining,
                                            colors: colors, appearanceName: button.effectiveAppearance.name.rawValue,
                                            minute: Int(now.timeIntervalSince1970 / 60), budget: budget)
        guard key != lastRenderKey else { return }
        lastRenderKey = key
        var image = MenuBarRenderer.image(services: services, style: style, remaining: remaining, now: now, colors: colors)
        while services.count > 1 && image.size.width > budget {
            services.removeLast()
            image = MenuBarRenderer.image(services: services, style: style, remaining: remaining, now: now, colors: colors)
        }
        let widthChanged = button.image?.size.width != image.size.width
        button.image = image
        button.imagePosition = .imageOnly
        // No hover tooltip: macOS draws it as a floating box that follows the cursor along the menu bar.
        // The account summary stays available to VoiceOver through the accessibility label.
        let usage = MenuBarRenderer.tooltip(services: selected, remaining: remaining)
        button.setAccessibilityLabel(usage.isEmpty ? "Tiny Usage" : "Tiny Usage\n" + usage)
        if widthChanged, panel?.isVisible == true {
            DispatchQueue.main.async { [weak self] in self?.positionPanel() }
        }
    }

    @objc private func togglePanel() {
        if panel?.isVisible == true { hidePanel() } else { showPanel() }
    }
    private func showPanel() {
        if !demo {
            store.checkCurrentAgy()
            store.checkCurrentCodex()
        }
        if panel?.isVisible == true { panel?.makeKey(); return }
        let panel = QuotaPanel(contentRect: NSRect(x: 0, y: 0, width: PopoverMetrics.width, height: 500),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        self.panel = panel
        let host = NSHostingView(rootView: PopoverView(
            store: store,
            onDismiss: { [weak self] in self?.hidePanel() },
            onContentHeightChange: { [weak self] height in self?.resizePanel(height: height) },
            onContentWidthChange: { [weak self] width in self?.resizePanel(width: width) },
            settings: settings()
        ))
        host.wantsLayer = true
        host.layer?.cornerRadius = PopoverMetrics.panelCornerRadius
        host.layer?.masksToBounds = true
        panel.contentView = host
        positionPanel()
        panel.makeKeyAndOrderFront(nil)
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.hidePanel() }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            if event.type == .keyDown && event.keyCode == 53 { self?.hidePanel(); return nil }
            if event.type != .keyDown, let window = event.window, window !== self?.panel,
               window !== self?.statusItem?.button?.window { self?.hidePanel() }
            return event
        }
    }
    /// The height follows the face that's up, the width the panel's columns; each call changes one
    /// and keeps the other.
    private func resizePanel(width: CGFloat? = nil, height: CGFloat? = nil) {
        guard let panel else { return }
        let screen = statusItem?.button?.window?.screen ?? NSScreen.main
        let maximum = min(PopoverMetrics.maxHeight, (screen?.visibleFrame.height ?? 900) - 30)
        let current = panel.contentRect(forFrameRect: panel.frame).size
        panel.setContentSize(NSSize(width: width ?? current.width,
                                    height: height.map { min(maximum, max(120, $0)) } ?? current.height))
        positionPanel()
    }
    private func positionPanel() {
        guard let panel, let button = statusItem?.button, let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let x = max(visible.minX + 8, min(anchor.midX - panel.frame.width / 2, visible.maxX - panel.frame.width - 8))
        panel.setFrameOrigin(NSPoint(x: x, y: max(visible.minY + 8, anchor.minY - panel.frame.height - 6)))
    }
    private func hidePanel() {
        removeMonitors()
        panel?.orderOut(nil)
        panel?.contentView = nil  // Release the view tree and its TimelineView while hidden.
        panel?.close()
        panel = nil
    }
    private func removeMonitors() {
        if let monitor = globalMonitor { NSEvent.removeMonitor(monitor); globalMonitor = nil }
        if let monitor = localMonitor { NSEvent.removeMonitor(monitor); localMonitor = nil }
    }
    private func settings() -> PopoverSettings {
        PopoverSettings(
            launchAtLogin: { SMAppService.mainApp.status == .enabled },
            toggleLaunchAtLogin: { [weak self] in self?.toggleLogin() },
            localCaptureState: { ClaudeLocalCaptureState.current() },
            showRemaining: { [weak self] in self?.remaining ?? true },
            setShowRemaining: { [weak self] in UserDefaults.standard.set($0, forKey: "tinyusage.showRemaining"); self?.renderTitle() },
            menuStyle: { [weak self] in self?.style.rawValue ?? 0 },
            setMenuStyle: { [weak self] in UserDefaults.standard.set($0, forKey: "tinyusage.menuStyle"); self?.renderTitle() },
            menuBarColors: { MenuBarColors.load() },
            setMenuBarColors: { [weak self] colors in colors.save(); self?.renderTitle() },
            menuBarProviders: { MenuBarProvider.selection() },
            setMenuBarProviders: { [weak self] in MenuBarProvider.save($0); self?.renderTitle() },
            refreshMode: { RefreshMode.current.rawValue },
            setRefreshMode: { UserDefaults.standard.set($0, forKey: RefreshMode.defaultsKey) },
            languageDidChange: { [weak self] in
                guard let self else { return }
                self.renderTitle()
                if let aboutWindow = self.aboutWindow { self.localizeAboutWindow(aboutWindow) }
            },
            authorize: { [weak self] in self?.authorize() },
            didAuthorize: { UserDefaults.standard.bool(forKey: Self.didAuthorizeKey) },
            authorizationLapsed: { ClaudeAuthorization.hasLapsed() },
            refresh: { [weak self] in
                guard let self, !self.demo else { return }
                self.store.refresh(force: true)
                self.store.checkAPIKeys(force: true)
            },
            passReminder: { ResetPassReminder.isEnabled },
            setPassReminder: { [weak self] in self?.setPassReminder($0) },
            connected: {
                var names: Set<String> = []
                if AntigravityConfiguration.isEnabled { names.insert(AntigravityConfiguration.name) }
                if OpenCodeGoConfiguration.mode != .disabled { names.insert(OpenCodeGoConfiguration.name) }
                if CommandCodeConfiguration.mode != .disabled { names.insert(CommandCodeConfiguration.name) }
                return names
            },
            addLogin: { [weak self] in self?.addLogin($0) },
            enableAntigravity: { [weak self] in
                guard let self, !self.demo else { return }
                AntigravityConfiguration.setEnabled(true)
                self.store.antigravityConfigurationChanged()
            },
            connectAgy: { [weak self] in self?.connectAgy() },
            unlink: { [weak self] in self?.unlink($0) },
            relink: { [weak self] account in
                guard let self, !self.demo else { return }
                self.store.relink(account)
            },
            configureOpenCodeGo: { [weak self] in self?.configureOpenCodeGo() },
            configureCommandCode: { [weak self] in self?.configureCommandCode() },
            configureGemini: { [weak self] in self?.configureGemini() },
            copyGeminiKey: { [weak self] in self?.copyGeminiKey() ?? false },
            configureOpenAI: { [weak self] id in self?.configureOpenAI(id: id) },
            copyOpenAIKey: { [weak self] id in
                guard let self, !self.demo, let key = OpenAIConfiguration.load(id: id)?.key else { return false }
                NSPasteboard.general.clearContents()
                return NSPasteboard.general.setString(key, forType: .string)
            },
            openDataFolder: {
                try? FileManager.default.createDirectory(at: LiveUsageDataSource.supportDirectory, withIntermediateDirectories: true)
                NSWorkspace.shared.open(LiveUsageDataSource.supportDirectory)
            },
            about: { [weak self] in self?.showAbout() },
            canCheckForUpdates: updater?.isAvailable == true,
            checkForUpdates: { [weak self] in self?.hidePanel(); self?.updater?.checkForUpdates() },
            quit: { NSApp.terminate(nil) }
        )
    }
    private var aboutWindow: NSWindow?
    /// A plain window rather than a third popover face: license text is long and wants to scroll
    /// and be selectable, and it should stay open while the popover closes.
    private func showAbout() {
        hidePanel()
        if aboutWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            localizeAboutWindow(window)
            window.center()
            aboutWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow?.makeKeyAndOrderFront(nil)
    }
    private func localizeAboutWindow(_ window: NSWindow) {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        window.title = L("About Tiny Usage")
        window.contentView = NSHostingView(rootView: AboutView(
            version: version, hookWired: { ClaudeStatusLineHook.isWired() },
            setHook: { [weak self] in self?.setClaudeHook($0) }))
    }
    private func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L("OK"))
        alert.runModal()
    }
    private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { alert(L("Couldn't change launch at login"), error.localizedDescription) }
    }
    /// Drive our own AppKit button and window; no Accessibility or screen-recording permission.
    /// Explicit smoke-test mode uses synthetic data and never installs hooks or accesses logins.
    private func runSmokeTest(in directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func capture(_ name: String) {
            guard let view = self.panel?.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if let data = bitmap.representation(using: .png, properties: [:]) {
                try? data.write(to: directory.appendingPathComponent(name))
            }
        }
        statusItem?.button?.performClick(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            let opened = self.panel?.isVisible == true
            capture("window-quota.png")
            if let panel = self.panel {
                let point = NSPoint(x: panel.frame.width - 33, y: panel.frame.height - 25)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
                        panel.sendEvent(event)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                capture("window-settings.png")
                let oldDisplay = self.remaining
                self.toggleRemaining()
                let changed = oldDisplay != self.remaining
                self.toggleRemaining()
                self.hidePanel()
                let released = self.panel == nil
                self.statusItem?.button?.performClick(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self else { return }
                    let reopened = self.panel?.isVisible == true
                    capture("window-reopened.png")
                    self.hidePanel()
                    self.showAbout()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        if let view = self?.aboutWindow?.contentView,
                           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                            view.cacheDisplay(in: view.bounds, to: bitmap)
                            try? bitmap.representation(using: .png, properties: [:])?
                                .write(to: directory.appendingPathComponent("window-about.png"))
                        }
                        self?.aboutWindow?.close()
                    }
                    let result: [String: Any] = ["mode": "synthetic", "panelOpened": opened, "displayToggle": changed,
                                                 "panelReleasedOnHide": released, "panelReopened": reopened,
                                                 "settingsClickSent": true]
                    if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                        try? data.write(to: directory.appendingPathComponent("smoke-result.json"))
                    }
                }
            }
        }
    }

    @objc private func toggleRemaining() {
        UserDefaults.standard.set(!remaining, forKey: "tinyusage.showRemaining")
        renderTitle()
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Shown while the panel is open too: macOS otherwise keeps an active app's own notifications quiet.
    nonisolated public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
    nonisolated public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse) async {
        await MainActor.run { showPanel() }
    }
}
