import SwiftUI

enum OpenAIAmountFormat {
    static func dollars(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(2)).rounded(rule: .toNearestOrAwayFromZero))
    }

    static func balance(_ amount: Decimal, currency: String?) -> String {
        let unit = currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        if unit == "USD" || unit == "$" { return dollars(amount) }
        let text = amount.formatted(.number.precision(.fractionLength(0...8)))
        return unit.range(of: "^[A-Z]{3}$", options: .regularExpression) == nil ? text : "\(text) \(unit)"
    }

    static func multiplier(_ value: Decimal) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0...4))))×"
    }
}

struct OpenAIKeyCard: View {
    let status: OpenAIStatus
    let checking: Bool
    let now: Date
    let copyKey: () -> Bool
    let configure: () -> Void
    /// Checks the key again now: balance, multiplier and models.
    var refresh: () -> Void = {}
    @State var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            APIKeyHeader(name: status.displayName, iconName: "codex", keyHint: status.keyHint,
                         state: status.state, checking: checking, copyLabelText: L("Copy the API key"), copyKey: copyKey)
            HStack(spacing: 5) {
                if !status.host.isEmpty { PrivateAccountText(value: status.host, isAddress: true) }
                Spacer(minLength: 4)
                Button(L("API settings"), action: configure)
                    .buttonStyle(.link).foregroundStyle(Color.accentColor)
                refreshButton
            }
            if status.state == .working {
                if !status.balances.isEmpty {
                    ForEach(status.balances.indices, id: \.self) { index in
                        if index == 0 {
                            withMultiplier(balanceRow(status.balances[index]))
                        } else {
                            balanceRow(status.balances[index])
                        }
                    }
                } else if status.official {
                    Link(L("View balance on OpenAI"), destination: URL(string: "https://platform.openai.com/settings/organization/billing/overview")!)
                        .foregroundStyle(Color.accentColor)
                } else {
                    withMultiplier(Text(L("Balance unavailable")))
                }
                // Half a row has no room for the time beside the models.
                ViewThatFits(in: .horizontal) {
                    modelsLine(updated: true)
                    modelsLine(updated: false)
                }
                if expanded && !status.models.isEmpty { modelList }
            } else if status.state == .rejected {
                HStack(spacing: 8) {
                    Text(L("The API rejected this key."))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(L("Change key"), action: configure).controlSize(.small)
                }
            } else if status.state == .unreadable {
                Text(L("Enter the key again once."))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .modifier(WidgetTileFrame())
        .padding(.horizontal, 12).padding(.vertical, 11)
        .modifier(PopoverCardSurface())
    }

    private var refreshButton: some View {
        let refreshing = checking || status.state == .checking
        return Button(action: refresh) {
            Image(systemName: refreshing ? "hourglass" : "arrow.clockwise")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .disabled(refreshing)
        .help(refreshing ? L("Refreshing") : L("Refresh"))
        .accessibilityLabel(L("Refresh"))
    }

    private func modelsLine(updated: Bool) -> some View {
        HStack(spacing: 5) {
            if !status.models.isEmpty {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 3) {
                        Text(L("\(status.models.count) models"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointingHandCursor()
            } else {
                Text(L("Models unavailable"))
            }
            Spacer(minLength: 3)
            if updated, let at = status.checkedAt { Text(BrandingHeader.updatedText(at, now: now)) }
        }
    }

    private func balanceRow(_ balance: OpenAIStatus.Balance) -> some View {
        let title: String
        let value: String
        switch balance {
        case let .amount(amount, currency):
            title = L("Balance")
            value = OpenAIAmountFormat.balance(amount, currency: currency)
        case let .accountQuota(amount, currency):
            title = L("Account quota")
            value = OpenAIAmountFormat.balance(amount, currency: currency)
        case let .keyQuota(amount, currency):
            title = L("Key quota")
            value = OpenAIAmountFormat.balance(amount, currency: currency)
        case .unlimitedKey:
            title = L("Key quota")
            value = L("Unlimited")
        }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
            Text(value)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.9))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    /// The multiplier at the end of the first balance's line, or under it when the two don't fit
    /// one line, as on half a row.
    @ViewBuilder
    private func withMultiplier(_ balance: some View) -> some View {
        if status.multiplier != nil {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    balance
                    Spacer(minLength: 4)
                    multiplierText.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    balance
                    multiplierText
                }
            }
        } else {
            balance
        }
    }

    @ViewBuilder
    private var multiplierText: some View {
        if let multiplier = status.multiplier {
            let help = switch multiplier.source {
            case .reported: L("Billing multiplier reported by the API.")
            case .today: L("Estimated from today’s charges.")
            case .latestDay: L("Estimated from the most recent day with usage.")
            }
            let prefix = multiplier.source == .reported ? "" : "≈"
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(L("Multiplier"))
                Text(verbatim: prefix + OpenAIAmountFormat.multiplier(multiplier.value))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.9))
            }
            .help(help)
        }
    }

    private var modelList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(status.models) { model in
                Text(model.id)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(model.id).textSelection(.enabled)
            }
        }
        .padding(.leading, 2)
    }
}
