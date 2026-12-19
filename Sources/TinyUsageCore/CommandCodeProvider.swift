import CryptoKit
import Foundation

/// Command Code's plan quota: the 5-hour and weekly windows, the month's credits and when the plan
/// period ends — the same read-only endpoints the CLI's own `/usage` calls. None of them spend credits.
enum CommandCodeConfiguration {
    enum Mode: String {
        case disabled
        /// The key `commandcode login` wrote to ~/.commandcode/auth.json.
        case reuse
        case personalKey
    }

    enum ConfigurationError: LocalizedError {
        case missingKey, saveFailed, removeFailed

        var errorDescription: String? {
            switch self {
            case .missingKey: L("Enter a Command Code key")
            case .saveFailed: L("Couldn't save the Command Code key")
            case .removeFailed: L("Couldn't remove the Command Code key")
            }
        }
    }

    static let name = "Command Code"
    static let iconName = "commandcode"
    private static let modeKey = "tinyusage.commandCode.credentialMode"
    private static let keyFile = "commandcode_key"
    private static let lock = NSLock()
    // Read and updated only while holding lock. A request that spans a reconfiguration is discarded.
    nonisolated(unsafe) private static var revision = 0

    fileprivate struct Credential {
        let key: String?
        let sourceID: String
        let revision: Int
    }

    static var mode: Mode { lock.withLock { configuredMode } }

    static func setMode(_ mode: Mode, personalKey: String? = nil) throws {
        try lock.withLock {
            guard credentialsAllowed else { throw ConfigurationError.saveFailed }
            if mode == .personalKey {
                guard let key = validKey(personalKey) else { throw ConfigurationError.missingKey }
                do { try LocalSecretFile.write(key, to: keyFile) } catch { throw ConfigurationError.saveFailed }
            } else {
                do { try LocalSecretFile.remove(keyFile) } catch { throw ConfigurationError.removeFailed }
            }
            try? FileManager.default.removeItem(at: LiveUsageDataSource().snapshotURL(for: name))
            UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
            revision += 1
        }
    }

    static func currentSourceID() -> String? {
        withCredential { $0?.sourceID }
    }

    fileprivate static func withCredential<T>(_ body: (Credential?) -> T) -> T {
        lock.withLock {
            let mode = configuredMode
            let key: String?
            switch mode {
            case .disabled: return body(nil)
            case .reuse: key = try? reusableKey(at: authFile)
            case .personalKey: key = validKey(LocalSecretFile.read(keyFile))
            }
            return body(Credential(key: key, sourceID: sourceID(mode: mode, key: key), revision: revision))
        }
    }

    /// Re-read on every refresh, so a new `commandcode login` is followed without asking.
    static func reusableKey(at url: URL) throws -> String? {
        let data = try Data(contentsOf: url)
        let auth = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return validKey(auth?["apiKey"] as? String)
    }

    static func sourceID(mode: Mode, key: String?) -> String {
        let digest = key.map { key in
            SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        } ?? "missing"
        return "commandcode:\(mode.rawValue):\(digest)"
    }

    static var authFile: URL {
        LiveUsageDataSource.userHome.appendingPathComponent(".commandcode/auth.json")
    }

    static func validKey(_ value: String?) -> String? {
        guard let key = value?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return key
    }

    /// Until the user picks, a signed-in CLI is used and no CLI means no card.
    private static var configuredMode: Mode {
        guard credentialsAllowed else { return .disabled }
        if let saved = UserDefaults.standard.string(forKey: modeKey).flatMap(Mode.init(rawValue:)) { return saved }
        return FileManager.default.fileExists(atPath: authFile.path) ? .reuse : .disabled
    }

    private static var credentialsAllowed: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["TINY_USAGE_TEST_HOME"] == nil && KeychainAccess.newUserSessionID == nil
            && env["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
            && !CommandLine.arguments.contains(where: ["--demo", "--render-preview", "--smoke-test"].contains)
    }
}

enum CommandCodeUsage {
    struct Reading: Equatable {
        struct Window: Equatable {
            let remaining: Int
            let resetAt: Date?
        }

        var fiveHour: Window?
        var weekly: Window?
        /// What's left of the month's plan credits, and the plan's monthly amount when known.
        var monthlyCredits: Double?
        var planCredits: Double?
        var purchasedCredits: Double = 0
        var plan: String?
        /// End of the paid period: when the credits refill, and the date the plan runs to.
        var periodEnd: Date?
        var email: String?
        var userID: String?

        var creditsRemainingPercent: Int? {
            guard let left = monthlyCredits, let total = planCredits, total > 0 else { return nil }
            return LiveUsageDataSource().remainingPercent(fromUsed: (1 - left / total) * 100)
        }
    }

    enum Result: Equatable {
        case reading(Reading)
        case failed(note: String, cooldown: TimeInterval? = nil)
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let liveNote = "Command Code usage"
    static let missingKeyNote = "Couldn't find a Command Code key"
    static let rejectedKeyNote = "Command Code rejected the key"
    static let unavailableNote = "Command Code usage is temporarily unavailable"

    /// Monthly credits and names per plan, as the CLI's own table has them. Matched by prefix,
    /// longest first, so `individual-go-v1` is Go and `individual-goat` isn't.
    static let planCredits: [String: Double] = [
        "individual-go": 10, "individual-go-v1": 10, "individual-goat": 70, "individual-pro": 30,
        "individual-pro-v1": 80, "individual-provider": 15, "individual-max": 150, "individual-ultra": 300,
        "teams-pro": 40,
    ]
    static let planNames: [String: String] = [
        "individual-go": "Go", "individual-go-v1": "Go", "individual-goat": "GOAT", "individual-pro": "Pro",
        "individual-pro-v1": "Pro", "individual-provider": "Provider", "individual-max": "Max",
        "individual-ultra": "Ultra", "teams-pro": "Teams Pro",
    ]

    static func planKey(_ planID: String?) -> String? {
        guard let id = planID?.lowercased().replacingOccurrences(of: "_", with: "-"), !id.isEmpty else { return nil }
        return planCredits.keys.sorted { $0.count > $1.count }.first { id.hasPrefix($0) }
    }

    private static let base = URL(string: "https://api.commandcode.ai")!

    private enum Failure: Error {
        case status(Int, retryAfter: String?)
        case network
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    static func fetch(key: String, transport: Transport = { request in
        try await URLSession.shared.data(for: request, delegate: NoRedirect())
    }) async -> Result {
        do {
            // Who first: a team plan's credits are asked for by its organization.
            let whoami = try? await get("/alpha/whoami", query: [:], key: key, transport: transport)
            let root = whoami.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let org = (root?["org"] as? [String: Any])?["id"] as? String
            let query = org.map { ["orgId": $0] } ?? [:]
            async let credits = get("/alpha/billing/credits", query: query, key: key, transport: transport)
            async let subscription = try? get("/alpha/billing/subscriptions", query: query, key: key, transport: transport)
            guard let reading = parse(credits: try await credits, subscription: await subscription, whoami: whoami) else {
                return .failed(note: unavailableNote)
            }
            return .reading(reading)
        } catch Failure.status(let code, let retryAfter) {
            switch code {
            case 401, 403: return .failed(note: rejectedKeyNote)
            case 429: return .failed(note: unavailableNote, cooldown: AdaptiveUsageSchedule.retryAfter(retryAfter) ?? 15 * 60)
            default: return .failed(note: unavailableNote)
            }
        } catch {
            return .failed(note: unavailableNote)
        }
    }

    private static func get(_ path: String, query: [String: String], key: String,
                            transport: Transport) async throws -> Data {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, response: URLResponse
        do { (data, response) = try await transport(request) } catch { throw Failure.network }
        guard let http = response as? HTTPURLResponse else { throw Failure.network }
        guard (200...299).contains(http.statusCode) else {
            throw Failure.status(http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }
        return data
    }

    static func parse(credits: Data, subscription: Data?, whoami: Data?) -> Reading? {
        guard let root = try? JSONSerialization.jsonObject(with: credits) as? [String: Any] else { return nil }
        var reading = Reading()
        let limits = root["windowLimits"] as? [String: Any]
        reading.fiveHour = window(limits?["fiveHour"])
        reading.weekly = window(limits?["weekly"])
        let balance = root["credits"] as? [String: Any]
        reading.monthlyCredits = number(balance?["monthlyCredits"])
        reading.purchasedCredits = number(balance?["purchasedCredits"]) ?? 0

        let sub = subscription.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [String: Any]
        let planID = sub?["planId"] as? String ?? balance?["planId"] as? String
        if let plan = planKey(planID) {
            reading.plan = planNames[plan]
            reading.planCredits = planCredits[plan]
        }
        if sub?["status"] as? String != "canceled", let end = sub?["currentPeriodEnd"] as? String {
            reading.periodEnd = LiveUsageDataSource().parseISO8601(end)
        }

        let user = whoami.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["user"] as? [String: Any]
        reading.email = user?["email"] as? String ?? user?["userName"] as? String
        reading.userID = user?["id"] as? String

        guard reading.fiveHour != nil || reading.weekly != nil || reading.monthlyCredits != nil else { return nil }
        return reading
    }

    private static func window(_ value: Any?) -> Reading.Window? {
        guard let window = value as? [String: Any], let used = number(window["used"]),
              let cap = number(window["cap"]), cap > 0 else { return nil }
        // An unused window reports 0: it has no reset until the first request starts its clock.
        let reset = number(window["resetAt"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        return Reading.Window(remaining: LiveUsageDataSource().remainingPercent(fromUsed: used / cap * 100), resetAt: reset)
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    /// "8.66", and "10" rather than "10.00" for a whole amount.
    static func creditsText(_ value: Double) -> String {
        let cents = (value * 100).rounded()
        let format = cents.truncatingRemainder(dividingBy: 100) == 0 ? "%.0f" : "%.2f"
        return String(format: format, locale: Locale(identifier: "en_US_POSIX"), cents / 100)
    }
}

extension ModelStatus {
    static let commandCodeCreditsRow = "Credits left"
    static let commandCodePurchasedRow = "Purchased credits"
    static let commandCodeValidUntilRow = "Valid until"
}

extension LiveUsageDataSource {
    func commandCodeStatus(_ reading: CommandCodeUsage.Reading, now: Date = Date()) -> ServiceStatus {
        var models: [ModelStatus] = []
        if let left = reading.monthlyCredits {
            let text = reading.planCredits.map {
                "\(CommandCodeUsage.creditsText(left)) / \(CommandCodeUsage.creditsText($0))"
            } ?? CommandCodeUsage.creditsText(left)
            models.append(ModelStatus(name: ModelStatus.commandCodeCreditsRow,
                                      remainingPercent: reading.creditsRemainingPercent ?? 100,
                                      resetAt: reading.periodEnd, valueText: text,
                                      isLow: (reading.creditsRemainingPercent ?? 100) < 10 && reading.purchasedCredits <= 0,
                                      symbol: "creditcard"))
        }
        if reading.purchasedCredits > 0 {
            models.append(ModelStatus(name: ModelStatus.commandCodePurchasedRow, remainingPercent: 100, resetAt: nil,
                                      valueText: CommandCodeUsage.creditsText(reading.purchasedCredits),
                                      symbol: "plus.circle"))
        }
        if let end = reading.periodEnd {
            // The text is a stand-in; the card formats `resetAt` in the language shown at the time.
            models.append(ModelStatus(name: ModelStatus.commandCodeValidUntilRow, remainingPercent: 100, resetAt: end,
                                      valueText: ISO8601DateFormatter().string(from: end), symbol: "calendar"))
        }
        return ServiceStatus(
            name: CommandCodeConfiguration.name, iconName: CommandCodeConfiguration.iconName,
            sessionResetAt: reading.fiveHour?.resetAt, weeklyResetAt: reading.weekly?.resetAt,
            sessionRemainingPercent: reading.fiveHour?.remaining, weeklyRemainingPercent: reading.weekly?.remaining,
            weeklyWindowSeconds: 7 * 86_400,
            monthlyResetAt: reading.creditsRemainingPercent == nil ? nil : reading.periodEnd,
            monthlyRemainingPercent: reading.creditsRemainingPercent,
            models: models, isAvailable: true, statusNote: CommandCodeUsage.liveNote, cooldownHint: 0,
            account: AccountInfo(plan: reading.plan, email: reading.email, id: reading.userID), observedAt: now
        )
    }

    func commandCodeCachedStatus() -> ServiceStatus? {
        CommandCodeConfiguration.withCredential { credential in
            guard let credential else { return nil }
            return commandCodeFallback(credential)
        }
    }

    func fetchCommandCode() async -> ServiceStatus? {
        guard let credential = CommandCodeConfiguration.withCredential({ $0 }) else { return nil }
        guard let key = credential.key else { return commandCodeCachedStatus() }
        let result = await CommandCodeUsage.fetch(key: key)
        return CommandCodeConfiguration.withCredential { current in
            guard !Task.isCancelled, let current, current.revision == credential.revision,
                  current.sourceID == credential.sourceID else { return nil }
            switch result {
            case let .reading(reading):
                let status = commandCodeStatus(reading).withSourceID(credential.sourceID)
                saveSnapshot(status)
                return status
            case let .failed(note, cooldown):
                return commandCodeFallback(credential, note: note).withCooldownHint(cooldown)
            }
        }
    }

    private func commandCodeFallback(_ credential: CommandCodeConfiguration.Credential,
                                     note: String = CommandCodeUsage.unavailableNote) -> ServiceStatus {
        let note = credential.key == nil ? CommandCodeUsage.missingKeyNote : note
        if credential.key != nil, let cached = loadCommandCodeSnapshot(sourceID: credential.sourceID, note: note) {
            return cached
        }
        return unavailableService(name: CommandCodeConfiguration.name, iconName: CommandCodeConfiguration.iconName,
                                  models: [], note: note)
            .withSourceID(credential.sourceID)
    }

    func loadCommandCodeSnapshot(sourceID: String, note: String) -> ServiceStatus? {
        let cached = loadSnapshot(for: CommandCodeConfiguration.name, iconName: CommandCodeConfiguration.iconName,
                                  freshNote: note, staleNote: note)
        return cached?.sourceID == sourceID ? cached : nil
    }
}
