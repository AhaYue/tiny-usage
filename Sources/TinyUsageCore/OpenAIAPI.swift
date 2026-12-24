import Foundation

struct OpenAIConfiguration: Sendable, Identifiable, Equatable {
    static let name = "OpenAI API"
    static let defaultAddress = "https://api.openai.com/v1"
    /// Stable id for a migrated single-entry config so its saved panel order and widget size carry over.
    static let legacyID = "default"
    static let maxNameLength = 40
    private static let file = "openai_api.json"

    private struct Saved: Codable {
        let id: String?
        let name: String?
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

    let id: String
    let label: String
    let base: URL
    let key: String
    var displayName: String { label.isEmpty ? Self.name : label }
    var isOpenAI: Bool { base.host?.lowercased() == "api.openai.com" }
    var root: URL { base.lastPathComponent == "v1" ? base.deletingLastPathComponent() : base }

    init(id: String = UUID().uuidString.lowercased(), name: String = "",
         address: String, key: String, current: Self? = nil) throws {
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
        let rawID = (current?.id ?? id).trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = rawID.isEmpty ? UUID().uuidString.lowercased() : rawID
        self.label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
        self.base = base
        if key.isEmpty, let current, current.base == base {
            self.key = current.key
        } else {
            guard let valid = APIKey.validKey(key) else { throw ConfigurationError.missingKey }
            self.key = valid
        }
    }

    /// Reads either the current array format or a legacy single-entry object, returning `nil` if corrupted.
    static func decode(_ text: String) -> [Self]? {
        let data = Data(text.utf8)
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([Saved].self, from: data) {
            if list.isEmpty { return [] }
            var seen = Set<String>()
            let configs = list.compactMap { saved -> Self? in
                guard let config = try? Self(id: saved.id ?? Self.legacyID, name: saved.name ?? "",
                                             address: saved.address, key: saved.key),
                      seen.insert(config.id).inserted else { return nil }
                return config
            }
            return configs.isEmpty ? nil : configs
        }
        if let saved = try? decoder.decode(Saved.self, from: data),
           let one = try? Self(id: saved.id ?? Self.legacyID, name: saved.name ?? "",
                               address: saved.address, key: saved.key) {
            return [one]
        }
        return nil
    }

    static func encode(_ configs: [Self]) throws -> String {
        let saved = configs.map {
            Saved(id: $0.id, name: $0.label.isEmpty ? nil : $0.label,
                  address: $0.base.absoluteString, key: $0.key)
        }
        let data = try JSONEncoder().encode(saved)
        return String(decoding: data, as: UTF8.self)
    }

    /// Empty when nothing is saved; `nil` when a saved file exists but cannot be decoded.
    static func loadAll() -> [Self]? {
        guard isConfigured else { return [] }
        guard let value = LocalSecretFile.read(file) else { return nil }
        return decode(value)
    }

    static func load(id: String) -> Self? {
        loadAll()?.first { $0.id == id }
    }

    static var isConfigured: Bool { APIKey.credentialsAllowed && LocalSecretFile.exists(file) }

    static func saveAll(_ configs: [Self]) throws {
        guard APIKey.credentialsAllowed else { throw ConfigurationError.saveFailed }
        if configs.isEmpty {
            do { try LocalSecretFile.remove(file) } catch { throw ConfigurationError.saveFailed }
            return
        }
        do {
            try LocalSecretFile.write(try encode(configs), to: file)
        } catch { throw ConfigurationError.saveFailed }
    }

    func save() throws {
        guard APIKey.credentialsAllowed else { throw ConfigurationError.saveFailed }
        let saved = Self.loadAll()
        if saved == nil {
            // The file can't be read, but it may still hold other keys: put it aside, never write over it.
            do { try LocalSecretFile.setAside(Self.file) } catch { throw ConfigurationError.saveFailed }
        }
        var configs = saved ?? []
        if let index = configs.firstIndex(where: { $0.id == id }) {
            configs[index] = self
        } else {
            configs.append(self)
        }
        try Self.saveAll(configs)
    }

    static func remove(id: String) throws {
        guard APIKey.credentialsAllowed else { throw ConfigurationError.removeFailed }
        guard var configs = loadAll() else {
            do { try LocalSecretFile.remove(file) } catch { throw ConfigurationError.removeFailed }
            return
        }
        configs.removeAll { $0.id == id }
        do { try saveAll(configs) } catch { throw ConfigurationError.removeFailed }
    }
}

struct OpenAIStatus: Sendable, Identifiable {
    var id: String = OpenAIConfiguration.legacyID
    var name: String = ""
    var state: APIKeyState
    var host: String
    var keyHint: String
    var checkedAt: Date?
    var balances: [Balance] = []
    var models: [Model] = []
    var multiplier: Multiplier?
    var official = false

    var displayName: String { name.isEmpty ? OpenAIConfiguration.name : name }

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
        guard OpenAIConfiguration.isConfigured else {
            cancelAllOpenAITasks()
            openAI = []
            return
        }
        guard let configs = OpenAIConfiguration.loadAll() else {
            cancelAllOpenAITasks()
            openAI = [OpenAIStatus(id: OpenAIConfiguration.legacyID, state: .unreadable,
                                   host: "", keyHint: "", checkedAt: Date())]
            return
        }
        if configs.isEmpty {
            cancelAllOpenAITasks()
            openAI = []
            return
        }
        let validIDs = Set(configs.map(\.id))
        for id in openAITasks.keys where !validIDs.contains(id) {
            openAITasks.removeValue(forKey: id)?.cancel()
            checkingOpenAI.remove(id)
        }
        let existing = Dictionary(uniqueKeysWithValues: openAI.map { ($0.id, $0) })
        openAI = configs.map { config in
            let host = config.base.host?.lowercased() ?? ""
            let hint = APIKey.hint(for: config.key)
            if var current = existing[config.id], current.state != .unreadable {
                current.name = config.label
                current.host = host
                current.keyHint = hint
                current.official = config.isOpenAI
                return current
            }
            return OpenAIStatus(id: config.id, name: config.label, state: .checking,
                                host: host, keyHint: hint, official: config.isOpenAI)
        }
        for config in configs {
            checkOpenAI(config, force: force)
        }
    }

    func checkOpenAI(id: String, force: Bool = true) {
        guard let config = OpenAIConfiguration.load(id: id) else { return }
        if !openAI.contains(where: { $0.id == id }) { checkOpenAIIfDue(force: false) }
        checkOpenAI(config, force: force)
    }

    private func checkOpenAI(_ config: OpenAIConfiguration, force: Bool) {
        guard openAITasks[config.id] == nil else { return }
        if !force, let status = openAI.first(where: { $0.id == config.id }), let last = status.checkedAt,
           Date().timeIntervalSince(last) < status.state.recheckAfter { return }
        checkingOpenAI.insert(config.id)
        openAITasks[config.id] = Task {
            let status = await OpenAIProbe(configuration: config).check()
            guard !Task.isCancelled else { return }
            if let index = openAI.firstIndex(where: { $0.id == config.id }) {
                openAI[index] = status
            }
            checkingOpenAI.remove(config.id)
            openAITasks[config.id] = nil
        }
    }

    func openAIConfigurationChanged(id: String? = nil) {
        if let id {
            openAITasks.removeValue(forKey: id)?.cancel()
            checkingOpenAI.remove(id)
            openAI.removeAll { $0.id == id }
            checkOpenAIIfDue(force: false)
        } else {
            cancelAllOpenAITasks()
            openAI = []
            checkOpenAIIfDue(force: true)
        }
    }

    private func cancelAllOpenAITasks() {
        for task in openAITasks.values { task.cancel() }
        openAITasks.removeAll()
        checkingOpenAI.removeAll()
    }
}
