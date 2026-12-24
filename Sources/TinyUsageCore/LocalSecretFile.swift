import Foundation

/// A key the user typed in, kept in a file of its own under the support directory, readable only by
/// this user (0600). Not the keychain: Tiny Usage is ad-hoc signed, so every update and every local
/// build changes its signature, and the keychain then refuses the silent read a background check
/// needs — a key saved a minute ago showed as unreadable after the next build.
enum LocalSecretFile {
    static func url(_ name: String) -> URL {
        LiveUsageDataSource.supportDirectory.appendingPathComponent(name)
    }

    static func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url(name).path)
    }

    static func read(_ name: String) -> String? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, to name: String) throws {
        try write(Data(value.utf8), at: url(name))
    }

    /// Any path, for secrets that live in a folder of their own (a saved Codex login).
    static func write(_ data: Data, at target: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Created 0600 from the start, then moved into place, so the key is never readable by others.
        let staging = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString)")
        guard manager.createFile(atPath: staging.path, contents: data,
                                 attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            if manager.fileExists(atPath: target.path) {
                _ = try manager.replaceItemAt(target, withItemAt: staging)
            } else {
                try manager.moveItem(at: staging, to: target)
            }
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    /// Renames a file that can't be read, next to where it was and still readable only by this user.
    static func setAside(_ name: String, now: Date = Date()) throws {
        let target = url("\(name).unreadable-\(Int(now.timeIntervalSince1970))")
        try FileManager.default.moveItem(at: url(name), to: target)
    }

    static func remove(_ name: String) throws {
        do {
            try FileManager.default.removeItem(at: url(name))
        } catch CocoaError.fileNoSuchFile {
        }
    }
}
