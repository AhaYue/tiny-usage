import CryptoKit
import Darwin
import Foundation

/// Every ChatGPT login Tiny Usage has seen, each kept as a Codex-style home of its own under the
/// support directory, so an account keeps its card after something else (CC Switch, a new
/// `codex login`) puts another account into ~/.codex.
///
/// Logins come from ~/.codex and from CC Switch's login stash; the newest copy of each account wins.
/// The account in ~/.codex (and in any ~/.codex-* home) belongs to the CLI and is never renewed here.
/// The others are, shortly before their access token lapses. A refresh token works once, so the new
/// tokens are also written back to CC Switch's copy of the same login, or CC Switch would hand
/// Codex a spent token on the next switch.
enum CodexAccountVault {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The Codex CLI's own OAuth client, as its logins record it.
    static let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    static let namePrefix = "Codex Account "
    /// Renew when the access token has less than this left. They last about ten days.
    static let renewWindow: TimeInterval = 2 * 86_400
    /// Set on a login whose refresh token was refused, so it isn't sent again every minute.
    private static let refusedKey = "tiny_usage_refused_refresh_token"

    static var root: URL {
        LiveUsageDataSource.supportDirectory.appendingPathComponent("Codex Accounts", isDirectory: true)
    }

    static var ccSwitchStash: URL {
        LiveUsageDataSource.userHome.appendingPathComponent(".cc-switch/codex-login-stash.json")
    }

    struct Login {
        let accountID: String
        var auth: [String: Any]
        var tokens: [String: Any] { auth["tokens"] as? [String: Any] ?? [:] }
        var accessToken: String? { tokens["access_token"] as? String }
        var refreshToken: String? { tokens["refresh_token"] as? String }
        var expiresAt: Date? { accessToken.flatMap(LiveUsageDataSource().jwtExpiry) }
    }

    /// A ChatGPT login in Codex's auth.json shape. API-key logins have no account and are skipped.
    static func login(from auth: [String: Any]) -> Login? {
        guard let tokens = auth["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String, !access.isEmpty else { return nil }
        let claims = (tokens["id_token"] as? String).flatMap(LiveUsageDataSource().decodeJWTPayload)
        let fromClaims = (claims?["https://api.openai.com/auth"] as? [String: Any])?["chatgpt_account_id"] as? String
        guard let id = (tokens["account_id"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? fromClaims else { return nil }
        return Login(accountID: id, auth: auth)
    }

    static func directory(for accountID: String) -> URL {
        let digest = SHA256.hash(data: Data(accountID.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(String(digest.prefix(12)), isDirectory: true)
    }

    static func stored() -> [Login] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { dir in
            read(dir.appendingPathComponent("auth.json"))
        }
    }

    private static func read(_ file: URL) -> Login? {
        guard let data = try? Data(contentsOf: file),
              let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return login(from: auth)
    }

    /// Logins found outside Tiny Usage: ~/.codex, then every ChatGPT login CC Switch keeps.
    static func sources(mainHome: URL) -> [[String: Any]] {
        var found: [[String: Any]] = []
        if let data = try? Data(contentsOf: mainHome.appendingPathComponent("auth.json")),
           let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            found.append(auth)
        }
        if let data = try? Data(contentsOf: ccSwitchStash),
           let stash = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let logins = stash["logins"] as? [String: Any] {
            found += logins.keys.sorted().compactMap { logins[$0] as? [String: Any] }
        }
        return found
    }

    /// Keeps the newest copy of each account: the one whose access token runs longest.
    static func sync(_ sources: [[String: Any]]) {
        var newest: [String: Login] = [:]
        for login in stored() + sources.compactMap(login(from:)) {
            if let held = newest[login.accountID],
               (held.expiresAt ?? .distantPast) >= (login.expiresAt ?? .distantPast) { continue }
            newest[login.accountID] = login
        }
        let current = Dictionary(stored().map { ($0.accountID, $0.accessToken) }, uniquingKeysWith: { a, _ in a })
        for login in newest.values where current[login.accountID] != login.accessToken {
            save(login.auth, for: login.accountID)
        }
    }

    /// Deletes the saved copy of an account the user unlinked. `save` keeps it from coming back.
    static func forget(_ accountID: String) throws {
        let dir = directory(for: accountID)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        try FileManager.default.removeItem(at: dir)
    }

    /// Whether the copy kept here is the only one: no Codex home and not CC Switch has the account.
    static func isOnlyCopy(_ accountID: String) -> Bool {
        let source = LiveUsageDataSource(), main = source.codexHome()
        let homes = [main] + source.codexExtraAccounts(mainHome: main).map(\.dir)
        return stored().contains { $0.accountID == accountID }
            && !homes.contains { source.codexAccount(home: $0)?.id == accountID }
            && !sources(mainHome: main).compactMap(login(from:)).contains { $0.accountID == accountID }
    }

    /// One card per saved account, apart from those a Codex home already shows.
    static func accounts(excluding owned: Set<String>) -> [ExtraAccount] {
        stored().filter { !owned.contains($0.accountID) }.map { login in
            let dir = directory(for: login.accountID)
            return ExtraAccount(name: namePrefix + dir.lastPathComponent.prefix(6), dir: dir)
        }
    }

    /// Saved logins about to lapse that no Codex home uses.
    private static func due(excluding owned: Set<String>, now: Date) -> [Login] {
        stored().filter { login in
            guard !owned.contains(login.accountID), let refresh = login.refreshToken, !refresh.isEmpty,
                  login.auth[refusedKey] as? String != refresh else { return false }
            return (login.expiresAt ?? .distantPast).timeIntervalSince(now) < renewWindow
        }
    }

    /// Renews what is due without holding up a refresh for long. The renewal runs in a task of its own
    /// and is never cancelled: OpenAI spends a refresh token as it answers, so an answer nobody waits
    /// for loses the login. `owned` is asked again before each request, as CC Switch may just have put
    /// that account into ~/.codex.
    static func renewIfDue(excluding owned: @escaping @Sendable () -> Set<String>,
                           transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }) async {
        guard !due(excluding: owned(), now: Date()).isEmpty else { return }
        await renewals.start {
            await renew(excluding: owned(), transport: transport)
            return due(excluding: owned(), now: Date()).isEmpty
        }
        _ = await withTimeout(seconds: 12) {
            while await renewals.isRunning, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        }
    }

    /// One renewal at a time, and five minutes' rest after one that didn't go through.
    private actor Renewals {
        private var running: Task<Void, Never>?
        private var notBefore = Date.distantPast
        var isRunning: Bool { running != nil }

        func start(_ work: @escaping @Sendable () async -> Bool) {
            guard running == nil, Date() >= notBefore else { return }
            running = Task.detached { await self.finish(settled: await work()) }
        }
        private func finish(settled: Bool) {
            notBefore = settled ? .distantPast : Date().addingTimeInterval(300)
            running = nil
        }
    }
    private static let renewals = Renewals()

    /// Held while renewing, so a second Tiny Usage (a local build beside the installed one) doesn't
    /// spend the same refresh token. nil when another process has it.
    private static func lockRenewals() -> Int32? {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // O_CLOEXEC: a CLI started meanwhile must not inherit the lock.
        let file = open(root.appendingPathComponent(".renewing").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { return nil }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else { close(file); return nil }
        return file
    }

    /// Renews saved logins that are about to lapse and that no Codex home uses.
    @discardableResult
    static func renew(excluding owned: @autoclosure @Sendable () -> Set<String>, now: Date = Date(),
                      transport: Transport = { try await URLSession.shared.data(for: $0) }) async -> Int {
        guard let lock = lockRenewals() else { return 0 }
        defer { close(lock) }
        var renewed = 0
        for login in due(excluding: owned(), now: now) where !owned().contains(login.accountID) {
            guard let refresh = login.refreshToken else { continue }
            var auth = login.auth
            switch await requestTokens(refresh: refresh, transport: transport) {
            case let .renewed(fresh):
                var tokens = login.tokens
                for (key, value) in fresh { tokens[key] = value }
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let stamp = formatter.string(from: now)
                auth["tokens"] = tokens
                auth["last_refresh"] = stamp
                auth[refusedKey] = nil
                // A sign-in saved while this one was being renewed is kept if it lasts longer.
                if stored().first(where: { $0.accountID == login.accountID })?.refreshToken == refresh {
                    save(auth, for: login.accountID)
                } else {
                    sync([auth])
                }
                writeBack(oldRefresh: refresh, tokens: fresh, lastRefresh: stamp)
                renewed += 1
            case .refused:
                auth[refusedKey] = refresh
                save(auth, for: login.accountID)
            case .unavailable:
                continue
            }
        }
        return renewed
    }

    private enum Renewal {
        case renewed([String: String])
        case refused
        case unavailable
    }

    private static func requestTokens(refresh: String, transport: Transport) async -> Renewal {
        var request = URLRequest(url: URL(string: "https://auth.openai.com/oauth/token")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "client_id": clientID, "grant_type": "refresh_token",
            "refresh_token": refresh, "scope": "openid profile email",
        ])
        guard let (data, response) = try? await transport(request),
              let http = response as? HTTPURLResponse else { return .unavailable }
        guard (200...299).contains(http.statusCode) else {
            return isRefusal(status: http.statusCode, body: data) ? .refused : .unavailable
        }
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = body["access_token"] as? String, !access.isEmpty else { return .unavailable }
        var fresh = ["access_token": access]
        for key in ["id_token", "refresh_token"] {
            if let value = body[key] as? String, !value.isEmpty { fresh[key] = value }
        }
        return .renewed(fresh)
    }

    /// Whether the token is spent or revoked for good, by Codex's own rule. Anything else may pass: a
    /// proxy's 401 page or another 400 says nothing about the login.
    static func isRefusal(status: Int, body: Data) -> Bool {
        let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let code = (root?["error"] as? String ?? (root?["error"] as? [String: Any])?["code"] as? String
            ?? root?["code"] as? String ?? "").lowercased()
        if ["refresh_token_expired", "refresh_token_reused", "refresh_token_invalidated"].contains(code) { return true }
        return status == 400 && code == "invalid_grant" || status == 401 && !code.isEmpty
    }

    /// Updates CC Switch's copy of the renewed login — matched by the refresh token just spent, so a
    /// copy CC Switch has replaced in the meantime is left alone.
    static func writeBack(oldRefresh: String, tokens: [String: String], lastRefresh: String,
                          file: URL = ccSwitchStash) {
        guard let data = try? Data(contentsOf: file),
              var stash = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var logins = stash["logins"] as? [String: Any] else { return }
        var changed = false
        for (key, value) in logins {
            guard var entry = value as? [String: Any], var held = entry["tokens"] as? [String: Any],
                  held["refresh_token"] as? String == oldRefresh else { continue }
            for (name, token) in tokens { held[name] = token }
            entry["tokens"] = held
            entry["last_refresh"] = lastRefresh
            logins[key] = entry
            changed = true
        }
        guard changed else { return }
        stash["logins"] = logins
        guard let out = try? JSONSerialization.data(withJSONObject: stash, options: [.prettyPrinted, .withoutEscapingSlashes])
        else { return }
        try? LocalSecretFile.write(out, at: file)
    }

    private static func save(_ auth: [String: Any], for accountID: String) {
        // Every refresh finds an unlinked login in ~/.codex or CC Switch again, and a renewal may be
        // on its way as it is unlinked.
        guard !UnlinkedAccount.load().contains(where: { $0.iconName == "codex" && $0.accountID == accountID }),
              let data = try? JSONSerialization.data(withJSONObject: auth,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return }
        let dir = directory(for: accountID)
        try? LocalSecretFile.write(data, at: dir.appendingPathComponent("auth.json"))
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    }
}
