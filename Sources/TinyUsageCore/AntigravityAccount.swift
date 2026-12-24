import Foundation

/// The slot controls presentation only. Each login gets a new private home, even when reusing a slot.
struct AntigravityAccount: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let slot: Int
    let email: String
    /// Recorded from `agy login` output at sign-in; agy offers no later way to read it per profile.
    var plan: String? = nil

    static var root: URL { LiveUsageDataSource.supportDirectory.appendingPathComponent("Antigravity Accounts") }
    var home: URL { Self.root.appendingPathComponent(id.uuidString) }
    var name: String { "\(AntigravityConfiguration.name) \(slot)" }
    var info: AccountInfo { AccountInfo(plan: plan, email: email, id: email) }

    static func load() -> [Self] {
        let directories = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var accounts: [Self] = []
        for directory in directories {
            guard let id = UUID(uuidString: directory.lastPathComponent),
                  let data = try? Data(contentsOf: directory.appendingPathComponent("account.json")),
                  let account = try? JSONDecoder().decode(Self.self, from: data), account.id == id,
                  (1...2).contains(account.slot), AntigravityQuery.email(account.email) == account.email,
                  !accounts.contains(where: { $0.slot == account.slot || $0.email == account.email }) else { continue }
            accounts.append(account)
        }
        return accounts.sorted { $0.slot < $1.slot }
    }

    func disconnect() throws {
        guard Self.load().contains(self) else { return }
        try FileManager.default.removeItem(at: home)
        try? FileManager.default.removeItem(at: LiveUsageDataSource().snapshotURL(for: name))
    }

    func matches(_ status: ServiceStatus) -> Bool {
        status.name == name && status.sourceID == id.uuidString &&
            status.account?.id == email && status.account?.email == email
    }

    func cachedStatus() -> ServiceStatus {
        // The account record owns the plan, so a snapshot saved before it was recorded still shows it.
        if let status = LiveUsageDataSource().loadSnapshot(for: name, iconName: AntigravityConfiguration.iconName),
           matches(status) { return status.replacingAccount(info) }
        return ServiceStatus(name: name, iconName: AntigravityConfiguration.iconName,
                             sessionResetAt: nil, weeklyResetAt: nil, models: [], isAvailable: false,
                             statusNote: nil, isStale: true, account: info, sourceID: id.uuidString)
    }
}

/// In dual-account mode the shared CLI is used only for the "Current" badge.
/// Never run a quota request or an interactive sign-in with its environment.
struct AntigravityQuery: Sendable {
    enum Failure: Error {
        case unsupported, isolation, storage, signIn, duplicate, identity, usage
    }

    let binary: String

    static func installed() -> Self? {
        guard AntigravityConfiguration.probesAllowed, let path = AntigravityCLIUsage.locateExecutable() else { return nil }
        return Self(binary: path)
    }

    static func email(_ value: String) -> String? {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.range(of: #"^[^\s@,;]+@[^\s@,;]+$"#, options: .regularExpression) != nil else { return nil }
        return clean
    }

    /// `agy login` ends with "Signed in as <email> (Google AI Pro)."; keep the tier word, as Claude's "Team".
    static func loginPlan(_ output: Data, email expected: String) -> String? {
        let lines = String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let line = lines.last(where: { $0.hasPrefix("Signed in as ") }),
              let open = line.lastIndex(of: "("), line.hasSuffix(")."),
              email(String(line.dropFirst("Signed in as ".count)[..<open])) == expected else { return nil }
        var plan = line[line.index(after: open)..<line.index(line.endIndex, offsetBy: -2)]
            .trimmingCharacters(in: .whitespaces)
        if plan.hasPrefix("Google AI ") { plan.removeFirst("Google AI ".count) }
        guard !plan.isEmpty, plan.count <= 24, !["Google OAuth", "OAuth"].contains(plan) else { return nil }
        return plan
    }

    static func statusEmail(_ output: Data) -> String? {
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "Signed in as ", suffix = " (Google OAuth)."
        guard text.hasPrefix(prefix), text.hasSuffix(suffix) else { return nil }
        return email(String(text.dropFirst(prefix.count).dropLast(suffix.count)))
    }

    // An allowlist keeps API keys, auth overrides, config directories and shell customizations out.
    private func environment(home: URL?) -> [String: String] {
        var env = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                   "HOME": (home ?? LiveUsageDataSource.userHome).path,
                   "AGY_CLI_DISABLE_AUTO_UPDATE": "true"]
        if home != nil { env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1" }
        return env
    }

    private func identity(home: URL?) async -> String? {
        let result = await AntigravitySubprocess.run(executable: binary, arguments: ["login", "--status"],
            environment: environment(home: home), timeout: .seconds(10), blockBrowserLaunchers: true)
        return result.flatMap(Self.statusEmail)
    }

    enum LoginStatus: Equatable {
        case signedIn(String), signedOut
        /// agy checks the login with Google, so a slow or missing network says nothing about it.
        case unknown
    }

    /// The login of one account's private home, or of the shared CLI (nil).
    func loginStatus(home: URL? = nil) async -> LoginStatus {
        guard let result = await AntigravitySubprocess.runResult(executable: binary, arguments: ["login", "--status"],
            environment: environment(home: home), timeout: .seconds(10), blockBrowserLaunchers: true, includeStderr: true)
        else { return .unknown }
        let lines = String(decoding: result.data, as: UTF8.self).split(whereSeparator: \.isNewline)
        if result.code == 0, let email = lines.lazy.compactMap({ Self.statusEmail(Data($0.utf8)) }).first { return .signedIn(email) }
        return lines.contains { $0.contains("not signed in") } ? .signedOut : .unknown
    }

    /// `login --status` exits 1 and writes its reason to stderr when the profile can't be used.
    private func privateStatusError(home: URL) async -> String? {
        guard let result = await AntigravitySubprocess.runResult(executable: binary, arguments: ["login", "--status"],
                environment: environment(home: home), timeout: .seconds(10),
                blockBrowserLaunchers: true, includeStderr: true),
              result.code != 0 else { return nil }
        return String(decoding: result.data, as: UTF8.self)
    }

    private func verifyIsolation(emptyHome: URL) async throws {
        guard let message = await privateStatusError(home: emptyHome),
              message.contains("not signed in") else { throw Failure.isolation }
    }

    /// Check where agy actually looks, even when the shared CLI is signed out. In a newly
    /// allocated home only, put an empty directory at the legacy token path, which agy reads
    /// when no unified token exists. agy must report that exact path, then report a
    /// signed-out profile once the directory is gone.
    func verifyNewHome(_ home: URL) async throws {
        let manager = FileManager.default
        let marker = Self.legacyLoginURL(in: home)
        try manager.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.createDirectory(at: marker, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        let message = await privateStatusError(home: home)
        guard rmdir(marker.path) == 0, let message,
              message.contains(marker.path + ": is a directory") else { throw Failure.storage }
        try await verifyIsolation(emptyHome: home)
    }

    func connect() async throws -> AntigravityAccount {
        let manager = FileManager.default
        let id = UUID()
        let directory = AntigravityAccount.root.appendingPathComponent(id.uuidString)
        try manager.createDirectory(at: AntigravityAccount.root, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        var saved = false
        defer { if !saved { try? manager.removeItem(at: directory) } }
        let env = environment(home: directory)
        guard let version = await AntigravitySubprocess.run(executable: binary, arguments: ["--version"],
                environment: env, timeout: .seconds(4)),
              let parsed = AntigravityCLIUsage.parseVersion(String(decoding: version, as: UTF8.self)),
              parsed >= .init(major: 1, minor: 5, patch: 28) else { throw Failure.unsupported }
        try await verifyNewHome(directory)
        guard let login = await AntigravitySubprocess.run(executable: binary, arguments: ["login"], environment: env,
                                                         timeout: .seconds(300)),
              Self.hasPrivateLogin(in: directory), let email = await identity(home: directory),
              !Task.isCancelled else { throw Failure.signIn }

        let existing = AntigravityAccount.load()
        guard !existing.contains(where: { $0.email == email }),
              let slot = (1...2).first(where: { slot in !existing.contains { $0.slot == slot } })
        else { throw Failure.duplicate }
        let account = AntigravityAccount(id: id, slot: slot, email: email, plan: Self.loginPlan(login, email: email))
        try LiveUsageDataSource.secureAtomicWrite(data: JSONEncoder().encode(account),
                                                   to: directory.appendingPathComponent("account.json"))
        saved = true
        return account
    }

    private static func loginDirectory(in home: URL) -> URL {
        home.appendingPathComponent(".gemini/antigravity-cli")
    }

    private static func legacyLoginURL(in home: URL) -> URL {
        loginDirectory(in: home).appendingPathComponent("antigravity-oauth-token")
    }

    // agy 1.5.30 saves new logins as `-unified` and still reads the legacy file as a fallback.
    private static func loginURLs(in home: URL) -> [URL] {
        [loginDirectory(in: home).appendingPathComponent("antigravity-oauth-token-unified"), legacyLoginURL(in: home)]
    }

    // Only check file metadata. The CLI owns the credential and refreshes it in this home.
    static func hasPrivateLogin(in home: URL) -> Bool {
        let manager = FileManager.default
        let directory = loginDirectory(in: home)
        guard directory.resolvingSymlinksInPath().path == home.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(home.lastPathComponent).appendingPathComponent(".gemini/antigravity-cli").path,
              let attrs = try? manager.attributesOfItem(atPath: home.path),
              (attrs[.posixPermissions] as? Int).map({ $0 & 0o077 == 0 }) == true else { return false }
        return loginURLs(in: home).contains { token in
            guard let file = try? manager.attributesOfItem(atPath: token.path) else { return false }
            return file[.type] as? FileAttributeType == .typeRegular &&
                (file[.posixPermissions] as? Int).map({ $0 & 0o077 == 0 }) == true
        }
    }

    /// The private home is still signed in to exactly this account. Offline is a failed refresh, not a
    /// reason to reconnect.
    private func verify(_ account: AntigravityAccount) async throws {
        guard Self.hasPrivateLogin(in: account.home) else { throw Failure.identity }
        switch await loginStatus(home: account.home) {
        case .signedIn(account.email): return
        case .unknown: throw Failure.usage
        case .signedIn, .signedOut: throw Failure.identity
        }
    }

    func read(_ account: AntigravityAccount) async throws -> ServiceStatus {
        // An agy update may have changed storage behavior since enrollment. Refuse a shared
        // fallback even when the currently signed-in user happens to match this card.
        let manager = FileManager.default
        let empty = manager.temporaryDirectory.appendingPathComponent("tiny-usage-agy-check-\(UUID().uuidString)")
        try manager.createDirectory(at: empty, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: empty) }
        try await verifyIsolation(emptyHome: empty)
        try await verify(account)
        let log = account.home.appendingPathComponent("usage-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: log) }
        guard let output = await AntigravitySubprocess.run(executable: binary,
            arguments: ["--log-file", log.path, "usage", "--json"], environment: environment(home: account.home),
            timeout: .seconds(25), blockBrowserLaunchers: true),
              let reading = AntigravityCLIUsage.parseCLIReport(output) else { throw Failure.usage }
        // Quota JSON has no e-mail. Require the *same process* to have authenticated exactly
        // this account, plus matching identity on both sides of the request.
        guard let logText = try? String(contentsOf: log, encoding: .utf8),
              Set(AntigravityCLIUsage.logEmails(logText).map { $0.lowercased() }) == [account.email] else { throw Failure.identity }
        try await verify(account)
        guard !Task.isCancelled else { throw Failure.identity }
        let settled = AntigravityUsage.WindowMemory.shared.settle(reading.withAccount(account.info))
        return LiveUsageDataSource().antigravityServiceStatus(from: settled, name: account.name).withSourceID(account.id.uuidString)
    }
}
