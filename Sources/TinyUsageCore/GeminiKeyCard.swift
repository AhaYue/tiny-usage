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

    @State private var showingModels = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            APIKeyHeader(name: GeminiKeyConfiguration.name, iconName: GeminiKeyConfiguration.iconName,
                         keyHint: status.keyHint, state: status.state, checking: checking,
                         copyLabelText: L("Copy the Gemini API key"), copyKey: copyKey)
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
