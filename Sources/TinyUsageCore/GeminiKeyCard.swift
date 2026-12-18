import SwiftUI

/// The Gemini API key: whether it works, which models it can call, and a click to copy it.
struct GeminiKeyCard: View {
    let status: GeminiKeyStatus
    /// Typed in by the user; Google has no balance API.
    var balance: GeminiKeyConfiguration.ManualBalance? = nil
    let checking: Bool
    let now: Date
    /// Puts the key on the clipboard; false when the keychain wouldn't hand it over.
    let copyKey: () -> Bool
    let configure: () -> Void

    @State private var copied: Bool?
    @State private var showingModels = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: copy) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        BrandIconView(iconName: GeminiKeyConfiguration.iconName, size: 13)
                            .foregroundStyle(Color.primary.opacity(0.9))
                        Text(GeminiKeyConfiguration.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.primary.opacity(0.9))
                        Spacer(minLength: 4)
                        badge
                    }
                    HStack(spacing: 6) {
                        Text(status.keyHint)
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
            .accessibilityLabel(L("Copy the Gemini API key"))

            if let balance { balanceRow(balance) }
            footer
            if showingModels {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(status.models, id: \.self) { model in
                        Text(model)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                .padding(.leading, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 11)
        .modifier(PopoverCardSurface())
    }

    /// The amount the user wrote down, with the day they wrote it. A click opens the dialog to change it.
    private func balanceRow(_ balance: GeminiKeyConfiguration.ManualBalance) -> some View {
        Button(action: configure) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(L("Balance"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(balance.amount)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text(L("Noted \(balance.notedAt.formatted(.dateTime.month(.abbreviated).day()))"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .help(L("Entered by you. Click to change."))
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
            if checking || status.state == .checking {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(stateColor).frame(width: 7, height: 7)
            }
            Text(stateText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(status.state == .working ? Color.primary.opacity(0.75) : stateColor)
        }
        .accessibilityElement(children: .combine)
    }

    private var stateText: String {
        switch status.state {
        case .checking: L("Checking")
        case .working: L("Working")
        case .rejected: L("Key rejected")
        case .unreachable: L("Can't connect")
        case .unreadable: L("Key unreadable")
        }
    }

    private var stateColor: Color {
        switch status.state {
        case .checking: .secondary
        case .working: .green
        case .rejected: .red
        case .unreachable, .unreadable: .orange
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch status.state {
        case .rejected, .unreadable:
            HStack(spacing: 8) {
                Text(status.state == .rejected ? L("Google rejected this key.") : L("Enter the key again once."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(L("Change key"), action: configure)
                    .controlSize(.small)
            }
        case .checking:
            EmptyView()
        case .working, .unreachable:
            HStack(spacing: 5) {
                if !status.models.isEmpty {
                    Button { showingModels.toggle() } label: {
                        HStack(spacing: 3) {
                            Text(L("\(status.models.count) models"))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .rotationEffect(.degrees(showingModels ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                    Text("·")
                }
                if let at = status.checkedAt {
                    Text(Calendar.current.isDate(at, inSameDayAs: now) ? BrandingHeader.updatedText(at, now: now)
                         : L("Updated \(at.formatted(date: .abbreviated, time: .shortened))"))
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
    }
}
