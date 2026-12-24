import SwiftUI

enum APIKey {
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

    static var credentialsAllowed: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["TINY_USAGE_TEST_HOME"] == nil && KeychainAccess.newUserSessionID == nil
            && env["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
            && !CommandLine.arguments.contains(where: ["--demo", "--render-preview", "--smoke-test"].contains)
    }
}

enum APIKeyState: String, Codable {
    case checking, working, rejected, unreachable, unreadable

    /// Keys are checked every half hour; one that couldn't be reached is tried again after five
    /// minutes, so a dropped connection doesn't stay on the card for the rest of it.
    var recheckAfter: TimeInterval { self == .unreachable ? 300 : 1800 }
}

struct APIKeyHeader: View {
    let name: String
    let iconName: String
    let keyHint: String
    let state: APIKeyState
    let checking: Bool
    let copyLabelText: String
    let copyKey: () -> Bool
    @State private var copied: Bool?

    var body: some View {
        Button(action: copy) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    BrandIconView(iconName: iconName, size: 13)
                        .foregroundStyle(Color.primary.opacity(0.9))
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    badge.fixedSize()
                }
                HStack(spacing: 6) {
                    Text(keyHint)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    copyLabel
                        .font(.system(size: 10.5, weight: .medium))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .help(L("Click to copy the key"))
        .accessibilityLabel(copyLabelText)
    }

    private func copy() {
        let done = copyKey()
        copied = done
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if copied == done { copied = nil }
        }
    }

    @ViewBuilder
    private var copyLabel: some View {
        switch copied {
        case true?:
            Label(L("Copied"), systemImage: "checkmark")
                .foregroundStyle(Color.green)
        case false?:
            Label(L("Couldn't copy"), systemImage: "exclamationmark.circle")
                .foregroundStyle(Color.orange)
        case nil:
            Label(L("Copy"), systemImage: "doc.on.doc")
                .foregroundStyle(.secondary)
        }
    }

    private var badge: some View {
        HStack(spacing: 5) {
            if checking || state == .checking {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(stateColor).frame(width: 7, height: 7)
            }
            Text(stateText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(state == .working ? Color.primary.opacity(0.75) : stateColor)
        }
        .accessibilityElement(children: .combine)
    }

    private var stateText: String {
        switch state {
        case .checking: L("Checking")
        case .working: L("Working")
        case .rejected: L("Key rejected")
        case .unreachable: L("Can't connect")
        case .unreadable: L("Key unreadable")
        }
    }

    private var stateColor: Color {
        switch state {
        case .checking: .secondary
        case .working: .green
        case .rejected: .red
        case .unreachable, .unreadable: .orange
        }
    }
}
