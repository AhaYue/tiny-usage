import Foundation

/// Read-only metadata requests. No chat completions, browser cookies or redirects.
struct OpenAIProbe: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    typealias JSON = [String: Any]
    typealias Balance = OpenAIStatus.Balance
    typealias Multiplier = OpenAIStatus.Multiplier
    let configuration: OpenAIConfiguration
    var transport: Transport = { try await URLSession.shared.data(for: $0, delegate: NoRedirect()) }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private func get(_ url: URL, authenticated: Bool = true) async -> (status: Int, json: JSON?) {
        guard !Task.isCancelled else { return (0, nil) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated { request.setValue("Bearer \(configuration.key)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await transport(request), let http = response as? HTTPURLResponse else {
            return (0, nil)
        }
        guard (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? JSON,
              (json["error"] == nil || json["error"] is NSNull), json["success"] as? Bool != false else {
            return (http.statusCode, nil)
        }
        return (http.statusCode, json)
    }

    func check() async -> OpenAIStatus {
        let host = configuration.base.host?.lowercased() ?? ""
        var status = OpenAIStatus(id: configuration.id, name: configuration.label,
                                  state: .unreachable, host: host, keyHint: APIKey.hint(for: configuration.key),
                                  checkedAt: Date(), official: configuration.isOpenAI)
        let response = await get(configuration.base.appendingPathComponent("models"))
        if response.status == 401 { status.state = .rejected; return status }
        let rows = response.json?["data"] as? [JSON]
        var seen = Set<String>()
        status.models = (rows ?? []).compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty, id.count <= 256,
                  !id.contains(configuration.key), seen.insert(id).inserted else { return nil }
            return OpenAIStatus.Model(id: id)
        }
        if rows?.isEmpty == true || !status.models.isEmpty { status.state = .working }
        if response.status == 403 { status.state = .rejected }

        if host == "openrouter.ai", [200, 403, 404].contains(response.status) {
            let credits = await get(configuration.base.appendingPathComponent("credits"))
            if credits.status == 401 { status.state = .rejected }
            status.balances = Self.parseBalances(credits.json)
            if !status.balances.isEmpty { status.state = .working }
        } else if !configuration.isOpenAI, [200, 403, 404, 405].contains(response.status) {
            let billing = await billingInfo(host: host)
            status.balances = billing.balances
            status.multiplier = billing.multiplier
            if !status.balances.isEmpty || status.multiplier != nil { status.state = .working }
        }
        status.models.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return status
    }

    private func billingInfo(host: String) async -> (balances: [Balance], multiplier: Multiplier?) {
        let base = configuration.base, root = configuration.root
        if host == "api.deepseek.com" {
            return (Self.parseBalances(await get(root.appendingPathComponent("user/balance")).json), nil)
        }
        let usage = await get(base.appendingPathComponent("usage"))
        guard usage.status != 0, usage.status != 429 else { return ([], nil) }
        var multiplier = Self.currentMultiplier(usage.json)
        let amounts = Self.parseBalances(usage.json)
        if !amounts.isEmpty { return (amounts, multiplier) }

        let token = root.appendingPathComponent("api/usage/token", isDirectory: true)
        if let data = await get(token).json?["data"] as? JSON {
            if let direct = Self.currentMultiplier(data), direct.source == .reported { multiplier = direct }
            let site = await get(root.appendingPathComponent("api/status"), authenticated: false).json?["data"] as? JSON
            if let quota = Self.tokenQuota(data, site: site) {
                if quota == [.unlimitedKey], let balance = await dashboardBalance(at: root), balance != .unlimitedKey {
                    return ([balance, .unlimitedKey], multiplier)
                }
                return (quota, multiplier)
            }
        }
        for site in root == base ? [root] : [root, base] {
            if let balance = await dashboardBalance(at: site) { return ([balance], multiplier) }
        }
        // Custom OpenRouter-compatible endpoints can expose credits without listing prices.
        let credits = await get(base.appendingPathComponent("credits"))
        let remaining = Self.parseBalances(credits.json)
        if !remaining.isEmpty { return (remaining, multiplier) }
        let balance = await get(base.appendingPathComponent("balance"))
        return (Self.parseBalances(balance.json), Self.currentMultiplier(balance.json) ?? multiplier)
    }

    private func dashboardBalance(at site: URL) async -> Balance? {
        let dashboard = site.appendingPathComponent("dashboard/billing")
        let grants = await get(dashboard.appendingPathComponent("credit_grants"))
        if let amount = Self.parseBalances(grants.json).first { return amount }
        guard grants.status != 0, grants.status != 429 else { return nil }
        let subscription = await get(dashboard.appendingPathComponent("subscription"))
        guard let limit = Self.number(subscription.json?["hard_limit_usd"]) else { return nil }
        if limit == 100_000_000 { return .unlimitedKey }
        let usage = await get(dashboard.appendingPathComponent("usage"))
        guard let cents = Self.number(usage.json?["total_usage"]) else { return nil }
        return .amount(limit - cents / 100, currency: subscription.json?["currency"] as? String)
    }

    static func number(_ value: Any?) -> Decimal? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite {
            return Decimal(string: n.stringValue, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard let text = value as? String, let double = Double(text), double.isFinite else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func parseBalances(_ json: JSON?) -> [Balance] {
        guard let json else { return [] }
        let data = json["data"] as? JSON ?? json
        if let infos = data["balance_infos"] as? [JSON] {
            return infos.compactMap { entry in
                guard let value = number(entry["total_balance"]), let currency = entry["currency"] as? String else { return nil }
                return .amount(value, currency: currency)
            }
        }
        if let credits = number(data["total_credits"]), let usage = number(data["total_usage"]) {
            return [.amount(credits - usage, currency: "USD")]
        }
        if data["mode"] as? String == "quota_limited", let quota = data["quota"] as? JSON,
           let amount = number(quota["remaining"]) {
            return [.keyQuota(amount, currency: quota["unit"] as? String)]
        }
        guard let value = number(data["total_available"] ?? data["balance"] ?? data["total_balance"]) else { return [] }
        return [.amount(value, currency: (data["currency"] ?? data["unit"]) as? String)]
    }

    /// A lifetime or cross-model average can mix several historical billing groups.
    static func currentMultiplier(_ json: JSON?) -> Multiplier? {
        guard let json else { return nil }
        let data = json["data"] as? JSON ?? json
        let usage = data["usage"] as? JSON ?? [:]
        for fields in [data, usage] {
            for key in ["group_ratio", "groupRatio", "group_multiplier", "rate_multiplier", "price_multiplier", "multiplier"] {
                if let value = number(fields[key]), value >= 0 {
                    return Multiplier(value: value, source: .reported)
                }
            }
        }
        if let today = usage["today"] as? JSON, let value = costRatio(today) {
            return Multiplier(value: value, source: .today)
        }
        let days = data["daily_usage"] as? [JSON] ?? []
        let latest = days.compactMap { day -> (String, Decimal)? in
            guard let date = day["date"] as? String, !date.isEmpty, let value = costRatio(day) else { return nil }
            return (date, value)
        }.max { $0.0 < $1.0 }
        return latest.map { Multiplier(value: $0.1, source: .latestDay) }
    }

    private static func costRatio(_ json: JSON) -> Decimal? {
        guard let cost = number(json["cost"]), let actual = number(json["actual_cost"]), cost > 0,
              actual >= 0 else { return nil }
        return actual / cost
    }

    static func tokenQuota(_ data: JSON, site: JSON?) -> [Balance]? {
        func convert(_ raw: Decimal) -> (Decimal, String?) {
            guard let unit = number(site?["quota_per_unit"]), unit > 0 else { return (raw, nil) }
            switch site?["quota_display_type"] as? String {
            case "USD": return (raw / unit, "USD")
            case "CNY":
                guard let rate = number(site?["usd_exchange_rate"]), rate > 0 else { return (raw, nil) }
                return (raw * rate / unit, "CNY")
            default: return (raw, nil)
            }
        }
        var balances: [Balance] = []
        if let user = data["user_quota"] as? JSON, let amount = number(user["total_available"]) {
            let (value, currency) = convert(amount)
            balances.append(.accountQuota(value, currency: currency))
        }
        if data["unlimited_quota"] as? Bool == true { balances.append(.unlimitedKey) }
        else if let amount = number(data["total_available"]) {
            let (value, currency) = convert(amount)
            balances.append(.keyQuota(value, currency: currency))
        }
        return balances.isEmpty ? nil : balances
    }
}
