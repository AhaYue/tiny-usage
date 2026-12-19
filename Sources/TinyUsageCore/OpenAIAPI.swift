import Foundation

struct OpenAIConfiguration: Sendable {
    static let name = "OpenAI API"
    static let defaultAddress = "https://api.openai.com/v1"
    private static let file = "openai_api.json"

    private struct Saved: Codable {
        let address: String
        let key: String
    }

    enum ConfigurationError: LocalizedError {
        case invalidAddress, missingKey, saveFailed, removeFailed

        var errorDescription: String? {
            switch self {
            case .invalidAddress: L("Enter an HTTPS base URL without credentials, a query or a fragment.")
            case .missingKey: L("Enter an API key for this address.")
            case .saveFailed: L("Couldn't save the API settings.")
            case .removeFailed: L("Couldn't remove the API settings.")
            }
        }
    }

    let base: URL
    let key: String
    var isOpenAI: Bool { base.host?.lowercased() == "api.openai.com" }
    var root: URL { base.lastPathComponent == "v1" ? base.deletingLastPathComponent() : base }

    init(address: String, key: String, current: Self? = nil) throws {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: input), let host = parts.host, !host.isEmpty,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !parts.path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
            throw ConfigurationError.invalidAddress
        }
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        if parts.path.isEmpty { parts.path = host == "openrouter.ai" ? "/api/v1" : "/v1" }
        guard let base = parts.url else { throw ConfigurationError.invalidAddress }
        self.base = base
        if key.isEmpty, let current, current.base == base {
            self.key = current.key
        } else {
            guard let valid = APIKey.validKey(key) else { throw ConfigurationError.missingKey }
            self.key = valid
        }
    }

    static func load() -> Self? {
        guard APIKey.credentialsAllowed, let value = LocalSecretFile.read(file),
              let saved = try? JSONDecoder().decode(Saved.self, from: Data(value.utf8)) else { return nil }
        return try? Self(address: saved.address, key: saved.key)
    }

    static var isConfigured: Bool { APIKey.credentialsAllowed && LocalSecretFile.exists(file) }

    func save() throws {
        guard APIKey.credentialsAllowed else { throw ConfigurationError.saveFailed }
        do {
            let data = try JSONEncoder().encode(Saved(address: base.absoluteString, key: key))
            try LocalSecretFile.write(String(decoding: data, as: UTF8.self), to: Self.file)
        } catch { throw ConfigurationError.saveFailed }
    }

    static func remove() throws {
        guard APIKey.credentialsAllowed else { throw ConfigurationError.removeFailed }
        do { try LocalSecretFile.remove(file) } catch { throw ConfigurationError.removeFailed }
    }
}

struct OpenAIStatus: Sendable {
    var state: APIKeyState
    var host: String
    var keyHint: String
    var checkedAt: Date?
    var balances: [Balance] = []
    var models: [Model] = []
    var multiplier: Multiplier?
    var official = false

    enum Balance: Equatable {
        case amount(Decimal, currency: String?)
        case accountQuota(Decimal, currency: String? = nil)
        case keyQuota(Decimal, currency: String? = nil)
        case unlimitedKey
    }

    struct Multiplier: Equatable {
        enum Source { case reported, today, latestDay }
        let value: Decimal
        let source: Source
    }

    struct Model: Identifiable, Equatable {
        let id: String
    }
}

extension UsageStore {
    func checkAPIKeys(force: Bool = false) {
        checkGeminiIfDue(force: force)
        checkOpenAIIfDue(force: force)
    }

    func checkOpenAIIfDue(force: Bool = false) {
        guard OpenAIConfiguration.isConfigured, openAITask == nil else { return }
        if !force, let last = openAI?.checkedAt, Date().timeIntervalSince(last) < 30 * 60 { return }
        guard let config = OpenAIConfiguration.load() else {
            openAI = OpenAIStatus(state: .unreadable, host: "", keyHint: "", checkedAt: Date())
            return
        }
        if openAI == nil {
            openAI = OpenAIStatus(state: .checking, host: config.base.host ?? "", keyHint: APIKey.hint(for: config.key))
        }
        openAITask = Task {
            let status = await OpenAIProbe(configuration: config).check()
            guard !Task.isCancelled else { return }
            openAI = status
            openAITask = nil
        }
    }

    func openAIConfigurationChanged() {
        openAITask?.cancel()
        openAITask = nil
        openAI = nil
        checkOpenAIIfDue(force: true)
    }
}
