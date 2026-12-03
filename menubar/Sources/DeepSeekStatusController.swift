import AppKit

struct DeepSeekMenubarData: Codable {
    let updatedAt: String?
    let title: String?
    let isAvailable: Bool?
    let error: String?
    let balances: [Balance]?
    let usagePageUrl: String?
    let usage: UsageData?

    struct Balance: Codable {
        let currency: String?
        let totalBalance: String?
        let grantedBalance: String?
        let toppedUpBalance: String?
    }

    struct UsageData: Codable {
        let today: Bucket?
        let week: Bucket?
        let total: Bucket?
        let inputTokens: Double?
        let outputTokens: Double?
        let cachedTokens: Double?
        let hourly: [HourlyBucket]?

        struct Bucket: Codable {
            let date: String?
            let tokens: Double
            let sessions: Int
            let requests: Int?
            let userTurns: Int?
        }

        struct HourlyBucket: Codable {
            let epoch: Double
            let tokens: Double
        }
    }
}

/// Menu-bar section for DeepSeek platform credit. Unlike the Claude/Codex
/// controllers it has no local-usage bars to draw — it only surfaces the
/// credit balance fetched by deepseek/scripts/build.js.
final class DeepSeekBalanceController {
    let dataURL: URL
    let usagePageURL: URL?
    let tint = NSColor(calibratedRed: 0.30, green: 0.42, blue: 0.996, alpha: 1)

    private var balanceMenuItem: NSMenuItem?
    private var currentData: DeepSeekMenubarData?
    private let claudeUsedPct: () -> Double?
    private let codexUsedPct: () -> Double?

    init(
        dataURL: URL,
        usagePageURL: URL? = URL(string: "https://platform.deepseek.com/usage"),
        claudeUsedPct: @escaping () -> Double? = { nil },
        codexUsedPct: @escaping () -> Double? = { nil }
    ) {
        self.dataURL = dataURL
        self.usagePageURL = usagePageURL
        self.claudeUsedPct = claudeUsedPct
        self.codexUsedPct = codexUsedPct
    }

    func install(into menu: NSMenu, target: AppDelegate) {
        menu.addItem(Self.makeSectionHeaderItem(title: "DeepSeek"))

        let balanceItem = NSMenuItem(
            title: "Credit balance: …",
            action: #selector(AppDelegate.openDeepSeekUsageFromMenuItem(_:)),
            keyEquivalent: ""
        )
        balanceItem.target = target
        balanceItem.representedObject = self
        balanceItem.toolTip = "Open the DeepSeek usage page"
        balanceMenuItem = balanceItem
        menu.addItem(balanceItem)

        let openItem = NSMenuItem(
            title: "Official usage page",
            action: #selector(AppDelegate.openDeepSeekUsageFromMenuItem(_:)),
            keyEquivalent: ""
        )
        openItem.target = target
        openItem.representedObject = self
        menu.addItem(openItem)

        menu.addItem(.separator())
    }

    @objc func openUsagePage() {
        guard let usagePageURL else { return }
        NSWorkspace.shared.open(usagePageURL)
    }

    func refresh() {
        guard let jsonData = try? Data(contentsOf: dataURL),
              let data = try? JSONDecoder().decode(DeepSeekMenubarData.self, from: jsonData) else {
            currentData = nil
            balanceMenuItem?.title = "Credit balance: no data yet"
            balanceMenuItem?.isEnabled = false
            return
        }
        currentData = data
        balanceMenuItem?.isEnabled = true
        balanceMenuItem?.title = menuTitle(data: data)
        balanceMenuItem?.toolTip = menuToolTip(data: data)
    }

    func avatarMoodInput(now: Double) -> AgentMoodInput {
        let usd = currentData?.balances?
            .first { $0.currency == "USD" }?
            .totalBalance
            .flatMap(Double.init)
        let buckets = (currentData?.usage?.hourly ?? []).map { (epoch: $0.epoch, amount: $0.tokens) }
        return AgentMoodInput(
            windowUsedPct: usd.map(AgentMoodClassifier.deepSeekWindowEquivalent),
            weeklyUsedPct: nil,
            windowStartEpoch: nil,
            lastActiveHourEpoch: AgentMoodClassifier.lastActiveHourEpoch(buckets),
            dataUpdatedEpoch: AgentMoodClassifier.parseISO(currentData?.updatedAt),
            now: now
        )
    }

    func hoverMenuRows() -> [HoverRow] {
        let header: HoverRow = .header("DeepSeek", tint)

        guard let data = currentData else {
            return [
                header,
                .button(title: "Official usage page", tint: tint) { [weak self] in self?.openUsagePage() },
                .text("Credit balance: no data yet", nil),
            ]
        }

        var sideRows: [HoverRow] = [
            .button(title: "Official usage page", tint: tint) { [weak self] in self?.openUsagePage() },
        ]

        let balances = displayBalances(in: data.balances)
        if balances.isEmpty {
            if data.isAvailable == false, data.error != nil {
                sideRows.append(.text("Credit balance: unavailable", .systemRed))
            } else {
                sideRows.append(.text("Credit balance: no data", nil))
            }
        } else {
            let rowTint = data.isAvailable == false ? NSColor.systemOrange : tint
            for (index, balance) in balances.enumerated() {
                sideRows.append(.metric(HoverMetricRow(
                    label: index == 0 ? "Credit balance" : "",
                    value: formatAmount(balance),
                    suffix: balance.currency ?? "",
                    tint: rowTint
                )))
            }
            if data.isAvailable == false {
                sideRows.append(.text("Showing last known balance", .systemOrange))
            }
        }

        if let usage = data.usage {
            if let today = usage.today {
                sideRows.append(.metric(HoverMetricRow(
                    label: "Today",
                    value: compactTokens(today.tokens),
                    suffix: "\(today.sessions) session\(today.sessions == 1 ? "" : "s")",
                    tint: tint
                )))
            }
            if let week = usage.week {
                sideRows.append(.metric(HoverMetricRow(
                    label: "Week",
                    value: compactTokens(week.tokens),
                    suffix: "\(week.sessions) session\(week.sessions == 1 ? "" : "s")",
                    tint: tint
                )))
            }
        }

        let offPeak = DeepSeekPricing.headline(nowEpoch: Date().timeIntervalSince1970)
        sideRows.append(.text(offPeak.text, offPeak.color))

        if let age = lastUpdatedAge(data: data) {
            sideRows.append(.text(age, nil))
        }

        if let sparkModel = sparkModel(data: data) {
            return [.columns(left: [header] + sideRows, right: [.deepseekSpark(sparkModel)])]
        }
        var rows: [HoverRow] = [header]
        rows.append(contentsOf: sideRows)
        return rows
    }

    private func sparkModel(data: DeepSeekMenubarData) -> DeepSeekSparkModel? {
        guard let hourly = data.usage?.hourly, hourly.count > 1 else { return nil }
        let now = Date().timeIntervalSince1970
        let buckets = hourly.map { DeepSeekSparkModel.HourBucket(epoch: $0.epoch, tokens: max(0, $0.tokens)) }

        // Window = today ± 3 days in Pacific time: the 3 days before today,
        // today itself, and the next 3 days. Future hours have no usage yet;
        // the chart draws their peak/off-peak schedule instead.
        var laCalendar = Calendar(identifier: .gregorian)
        laCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let startOfToday = laCalendar.startOfDay(for: Date())
        let windowStart = laCalendar.date(byAdding: .day, value: -3, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-3 * 86400)
        let windowEnd = laCalendar.date(byAdding: .day, value: 4, to: startOfToday)
            ?? startOfToday.addingTimeInterval(4 * 86400)

        return DeepSeekSparkModel(
            windowStartEpoch: windowStart.timeIntervalSince1970,
            windowEndEpoch: windowEnd.timeIntervalSince1970,
            hourly: buckets,
            nowEpoch: now,
            tint: tint,
            claudeUsedPct: claudeUsedPct(),
            codexUsedPct: codexUsedPct()
        )
    }

    // MARK: - Formatting

    private func menuTitle(data: DeepSeekMenubarData) -> String {
        let balances = displayBalances(in: data.balances)
        guard !balances.isEmpty else {
            return data.isAvailable == false ? "Credit balance: unavailable" : "Credit balance: no data"
        }
        let list = balances.map { formatBalanceWithCode($0) }.joined(separator: " · ")
        let suffix = data.isAvailable == false ? " (last known)" : ""
        return "Credit balance: \(list)\(suffix)"
    }

    private func menuToolTip(data: DeepSeekMenubarData) -> String {
        var parts: [String] = []
        let balances = displayBalances(in: data.balances)
        if !balances.isEmpty {
            parts.append(balances.map { "\($0.currency ?? "?"): \(formatAmount($0))" }.joined(separator: " · "))
        }
        if let age = lastUpdatedAge(data: data) {
            parts.append(age)
        }
        if let error = data.error, !error.isEmpty {
            parts.append(error)
        }
        let toolTip = parts.joined(separator: " · ")
        return toolTip.isEmpty ? "Open the DeepSeek usage page" : toolTip
    }

    private func displayBalances(in balances: [DeepSeekMenubarData.Balance]?) -> [DeepSeekMenubarData.Balance] {
        guard var balances, !balances.isEmpty else { return [] }
        var ordered: [DeepSeekMenubarData.Balance] = []
        for currency in ["USD", "CNY"] {
            if let index = balances.firstIndex(where: { $0.currency == currency }) {
                ordered.append(balances.remove(at: index))
            }
        }
        ordered.append(contentsOf: balances)
        return ordered
    }

    private func formatBalanceWithCode(_ balance: DeepSeekMenubarData.Balance) -> String {
        if let currency = balance.currency, !currency.isEmpty {
            return "\(formatAmount(balance)) \(currency)"
        }
        return formatAmount(balance)
    }

    private func formatAmount(_ balance: DeepSeekMenubarData.Balance) -> String {
        let symbol = currencySymbol(balance.currency)
        if let raw = balance.totalBalance, let amount = Double(raw) {
            return "\(symbol)\(String(format: "%.2f", amount))"
        }
        if let raw = balance.totalBalance {
            return "\(symbol)\(raw)"
        }
        return "\(symbol)0.00"
    }

    private func currencySymbol(_ currency: String?) -> String {
        switch currency {
        case "USD": return "$"
        case "CNY": return "¥"
        case "EUR": return "€"
        case "GBP": return "£"
        case "JPY": return "¥"
        default: return currency.map { "\($0) " } ?? ""
        }
    }

    private func compactTokens(_ tokens: Double) -> String {
        if tokens >= 1_000_000_000 { return String(format: "%.2fB", tokens / 1_000_000_000) }
        if tokens >= 1_000_000 { return String(format: "%.2fM", tokens / 1_000_000) }
        if tokens >= 1_000 { return String(format: "%.1fK", tokens / 1_000) }
        return String(Int(tokens))
    }

    private func lastUpdatedAge(data: DeepSeekMenubarData) -> String? {
        guard let updatedAt = data.updatedAt,
              let date = ISO8601DateFormatter().date(from: updatedAt) else { return nil }
        let secs = Date().timeIntervalSince(date)
        if secs < 90 { return "Updated just now" }
        if secs < 3600 { return "Updated \(Int(secs / 60))m ago" }
        if secs < 86400 { return "Updated \(Int(secs / 3600))h ago" }
        return "Updated \(Int(secs / 86400))d ago"
    }

    private static func makeSectionHeaderItem(title: String) -> NSMenuItem {
        let item = NSMenuItem()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 20))
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        label.textColor = NSColor.labelColor
        label.frame = NSRect(x: 14, y: 4, width: 230, height: 14)
        container.addSubview(label)
        item.view = container
        return item
    }
}
