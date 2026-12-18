import CryptoKit
import Foundation
import Security

/// One Google AI Studio (Gemini API) key: checked every half hour with the free models list, shown as a
/// card the user clicks to copy the key. Google offers no endpoint for quota, spend or balance, so the
/// card says only whether the key works and which models it can call.
enum GeminiKeyConfiguration {
    enum ConfigurationError: LocalizedError {
        case missingKey, saveFailed, removeFailed

        var errorDescription: String? {
            switch self {
            case .missingKey: L("Enter a Gemini API key")
            case .saveFailed: L("Couldn't save the Gemini API key")
            case .removeFailed: L("Couldn't remove the Gemini API key")
            }
        }
    }

    static let name = "Gemini API"
    static let iconName = "gemini"
    static let checkInterval: TimeInterval = 30 * 60
    private static let configuredKey = "tinyusage.gemini.configured"
    private static let balanceKey = "tinyusage.gemini.balance"
    private static let balanceDateKey = "tinyusage.gemini.balanceDate"

    /// An amount the user types in themselves (Google has no balance API), shown as written.
    struct ManualBalance: Equatable {
        var amount: String
        var notedAt: Date
    }

    static func balance(in defaults: UserDefaults = .standard) -> ManualBalance? {
        guard let amount = defaults.string(forKey: balanceKey), !amount.isEmpty else { return nil }
        let noted = defaults.object(forKey: balanceDateKey) as? Date ?? Date()
        return ManualBalance(amount: amount, notedAt: noted)
    }

    /// Empty clears it. The date moves only when the amount actually changes.
    static func setBalance(_ text: String?, now: Date = Date(), in defaults: UserDefaults = .standard) {
        let amount = String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard amount != balance(in: defaults)?.amount else { return }
        if amount.isEmpty {
            defaults.removeObject(forKey: balanceKey)
            defaults.removeObject(forKey: balanceDateKey)
        } else {
            defaults.set(amount, forKey: balanceKey)
            defaults.set(now, forKey: balanceDateKey)
        }
    }
    private static let keyFile = "gemini_api_key"
    /// Builds up to 1.4.3-personal kept the key in the keychain, which a newer build can't read
    /// silently. Such a key still counts as saved, so the card asks for it again instead of vanishing.
    private static let legacyKeychainService = "TinyUsage-gemini-api"

    static var isConfigured: Bool {
        credentialsAllowed && (LocalSecretFile.exists(keyFile) || UserDefaults.standard.bool(forKey: configuredKey))
    }

    /// nil removes the key.
    static func save(_ key: String?) throws {
        guard credentialsAllowed else { throw ConfigurationError.saveFailed }
        if let key {
            guard let key = validKey(key) else { throw ConfigurationError.missingKey }
            do { try LocalSecretFile.write(key, to: keyFile) } catch { throw ConfigurationError.saveFailed }
        } else {
            do { try LocalSecretFile.remove(keyFile) } catch { throw ConfigurationError.removeFailed }
        }
        UserDefaults.standard.removeObject(forKey: configuredKey)
        removeLegacyKeychainItem()
        try? FileManager.default.removeItem(at: GeminiKeyStatus.snapshotURL)
    }

    /// No dialog: a background check and the copy click just read the file.
    static func key() -> String? {
        guard credentialsAllowed else { return nil }
        return validKey(LocalSecretFile.read(keyFile))
    }

    /// Best effort and silent. An item the keychain won't let go of without asking just stays.
    private static func removeLegacyKeychainItem() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: legacyKeychainService,
                                    kSecAttrAccount as String: NSUserName()]
        _ = KeychainAccess.perform { SecItemDelete(query as CFDictionary) }
    }

    static func validKey(_ value: String?) -> String? {
        guard let key = value?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return key
    }

    /// "AQ.A••••xYz9": enough to tell two keys apart, never enough to use one.
    static func hint(for key: String) -> String {
        guard key.count > 10 else { return String(repeating: "•", count: 8) }
        return "\(key.prefix(4))••••\(key.suffix(4))"
    }

    /// Identifies the key without storing it, so a result for a replaced key is thrown away.
    static func keyID(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static var credentialsAllowed: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["TINY_USAGE_TEST_HOME"] == nil && KeychainAccess.newUserSessionID == nil
            && env["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
            && !CommandLine.arguments.contains(where: ["--demo", "--render-preview", "--smoke-test"].contains)
    }

}

/// The last check of the key. Holds no secret, so it is cached on disk and shown at launch.
struct GeminiKeyStatus: Codable, Equatable {
    enum State: String, Codable {
        /// Saved, first check still running.
        case checking
        case working
        /// Google refused the key: wrong, deleted or its project disabled.
        case rejected
        /// No answer this time (network, Google, rate limit). The models are the last known ones.
        case unreachable
        /// Marked saved but no key file: one kept in the keychain by an older build. Asks for it again.
        case unreadable
    }

    var state: State
    var models: [String]
    var checkedAt: Date?
    var keyHint: String
    var keyID: String

    static var snapshotURL: URL {
        LiveUsageDataSource.supportDirectory.appendingPathComponent("gemini_key.json")
    }

    static func load() -> GeminiKeyStatus? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GeminiKeyStatus.self, from: data)
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.snapshotURL, options: .atomic)
    }
}

enum GeminiKeyProbe {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Lists the models: read-only, costs no tokens and no money.
    static func check(key: String, previous: GeminiKeyStatus? = nil, now: Date = Date(),
                      transport: Transport = { try await URLSession.shared.data(for: $0) }) async -> GeminiKeyStatus {
        let id = GeminiKeyConfiguration.keyID(key)
        let known = previous?.keyID == id ? previous?.models ?? [] : []
        func status(_ state: GeminiKeyStatus.State, _ models: [String]) -> GeminiKeyStatus {
            GeminiKeyStatus(state: state, models: models, checkedAt: now,
                            keyHint: GeminiKeyConfiguration.hint(for: key), keyID: id)
        }

        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        // In a header rather than `?key=`, so the key stays out of URLs and logs.
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        do {
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse else { return status(.unreachable, known) }
            switch http.statusCode {
            case 200...299:
                guard let models = parseModels(data) else { return status(.unreachable, known) }
                return status(.working, models)
            case 401, 403: return status(.rejected, [])
            // A bad key comes back as 400 INVALID_ARGUMENT with reason API_KEY_INVALID.
            case 400 where String(decoding: data, as: UTF8.self).contains("API_KEY_INVALID")
                || String(decoding: data, as: UTF8.self).contains("API key not valid"):
                return status(.rejected, [])
            default: return status(.unreachable, known)
            }
        } catch {
            return status(.unreachable, known)
        }
    }

    /// Models that can generate text, without the `models/` prefix, in Google's order.
    static func parseModels(_ data: Data) -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return nil }
        return models.compactMap { model in
            guard let name = model["name"] as? String,
                  (model["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true else { return nil }
            return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
        }
    }
}

extension UsageStore {
    /// Checks at most every half hour unless forced (a manual refresh, a new key).
    func checkGeminiIfDue(force: Bool = false) {
        guard GeminiKeyConfiguration.isConfigured, !checkingGemini else { return }
        if !force, let last = gemini?.checkedAt, Date().timeIntervalSince(last) < GeminiKeyConfiguration.checkInterval {
            return
        }
        let previous = gemini
        guard let key = GeminiKeyConfiguration.key() else {
            gemini = GeminiKeyStatus(state: .unreadable, models: previous?.models ?? [], checkedAt: Date(),
                                     keyHint: previous?.keyHint ?? "", keyID: previous?.keyID ?? "")
            return
        }
        let revision = geminiRevision
        checkingGemini = true
        if gemini == nil {
            gemini = GeminiKeyStatus(state: .checking, models: [], checkedAt: nil,
                                     keyHint: GeminiKeyConfiguration.hint(for: key), keyID: GeminiKeyConfiguration.keyID(key))
        }
        Task {
            let result = await GeminiKeyProbe.check(key: key, previous: previous)
            guard revision == geminiRevision else { return }
            checkingGemini = false
            gemini = result
            result.save()
        }
    }

    func geminiConfigurationChanged() {
        geminiBalance = GeminiKeyConfiguration.balance()
        geminiRevision += 1
        checkingGemini = false
        gemini = GeminiKeyConfiguration.key().map {
            GeminiKeyStatus(state: .checking, models: [], checkedAt: nil,
                            keyHint: GeminiKeyConfiguration.hint(for: $0), keyID: GeminiKeyConfiguration.keyID($0))
        }
        checkGeminiIfDue(force: true)
    }
}
