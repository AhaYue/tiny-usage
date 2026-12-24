import Foundation
import UserNotifications

/// An unused reset pass lapses on its own date, and nothing in the menu bar says so. When turned on in
/// Settings, a notification goes out a day ahead, once per pass.
@MainActor
final class ResetPassReminder {
    struct Notice: Equatable {
        let id: String
        let title: String
        let count: Int
        let expiresAt: Date
    }

    static let enabledKey = "tinyusage.resetPassReminder"
    private static let toldKey = "tinyusage.resetPassReminder.told"
    nonisolated static let lead: TimeInterval = 24 * 3600

    static var isEnabled: Bool { isAvailable && UserDefaults.standard.bool(forKey: enabledKey) }
    /// The notification center needs a real app bundle: asked for from the bare binary, it crashes.
    static var isAvailable: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// The passes that lapse within `lead` and haven't been told of, those of one card that lapse
    /// together in one notice. `told` maps a notice's id to its passes' expiry (seconds since 1970).
    nonisolated static func due(in services: [ServiceStatus], told: [String: Double], now: Date,
                                hideEmail: Bool = false) -> [Notice] {
        services.flatMap { service -> [Notice] in
            let expiries = service.models.filter { $0.groupLabel == ModelStatus.renewalCreditGroup }.compactMap(\.resetAt)
                .filter { $0 > now && $0.timeIntervalSince(now) <= lead }
            // To the minute: two readings of one pass can differ by a fraction of a second.
            return Dictionary(grouping: expiries) { Int(($0.timeIntervalSince1970 / 60).rounded()) }
                .sorted { $0.key < $1.key }
                .map { minute, passes in
                    Notice(id: "\(service.account?.id ?? service.name)|\(minute)", title: service.titleWithAccount(hideEmail: hideEmail),
                           count: passes.count, expiresAt: Date(timeIntervalSince1970: Double(minute) * 60))
                }
                .filter { told[$0.id] == nil }
        }
    }

    private var sending = false

    func check(_ services: [ServiceStatus], now: Date = Date()) {
        guard Self.isEnabled, !sending else { return }
        let defaults = UserDefaults.standard
        let told = (defaults.dictionary(forKey: Self.toldKey) as? [String: Double] ?? [:])
            .filter { $0.value > now.timeIntervalSince1970 }
        let notices = Self.due(in: services, told: told, now: now,
                               hideEmail: defaults.bool(forKey: AccountEmailPrivacy.defaultsKey))
        guard !notices.isEmpty else { return }
        sending = true
        Task {
            defer { sending = false }
            var told = told
            for notice in notices {
                let content = UNMutableNotificationContent()
                content.title = notice.title
                let date = notice.expiresAt.formatted(date: .abbreviated, time: .shortened)
                content.body = L("Unused reset credits: \(notice.count). Expires \(date).")
                content.sound = .default
                // One that couldn't be delivered isn't marked, so the next minute tries again.
                guard (try? await UNUserNotificationCenter.current()
                    .add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))) != nil else { continue }
                told[notice.id] = notice.expiresAt.timeIntervalSince1970
            }
            defaults.set(told, forKey: Self.toldKey)
        }
    }

    /// Asks macOS for permission the first time. False when the user (or macOS) says no.
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
}
