import AppKit
import Darwin

struct AppVersion {
    static let current = load()

    private static func load() -> String {
        let executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let repoRootURL = executableURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageURL = repoRootURL.appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: packageURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["version"] as? String,
              !version.isEmpty
        else {
            return "unknown"
        }
        return version
    }
}

struct CreditsStatus: Codable {
    let usage: Section?
    let api: Section?
    let resets: [String: Resets]?

    // "Usage limit resets" the official page lets the user spend, keyed by
    // provider ("claude" / "codex"). `expiries` are epoch seconds.
    struct Resets: Codable {
        let available: Int?
        let expiries: [Double]?
        let asOf: String?
        let status: String?
    }

    struct Section: Codable {
        let balance: Double?
        let spent: Double?
        let monthlyLimit: Double?
        let autoReload: String?
        let enabled: Bool?
        let asOf: String?
        let status: String?
    }
}

struct MenubarData: Codable {
    let updatedAt: String?
    let title: String?
    let reportPath: String?
    let primaryLabel: String?
    let secondaryLabel: String?
    let tertiaryLabel: String?
    let primary: MetricData?
    let secondary: MetricData?
    let tertiary: MetricData?
    let window: MetricData?
    let weekly: MetricData?
    let fableWeekly: MetricData?
    let weeklyCycle: WeeklyCycleData?
    let weeklySpark: WeeklySparkData?
    let extraSpent: Double?
    let extraPurchased: Double?
    let usageCreditsBalance: Double?
    let usageCreditsUrl: String?
    let reconciliationUrl: String?
    let modelAlert: ModelAlertData?

    struct MetricData: Codable {
        let usage: Double
        let ceiling: Double?
        let pct: Double?
        let usageDisplay: String?
        let ceilingDisplay: String?
        let detail: String?
        let startEpoch: Double?
        let endEpoch: Double?
        let isRemaining: Bool?
        let resetDetected: Bool?
    }

    struct WeeklyCycleData: Codable {
        let totalDots: Int
        let activeDots: Double
        let resetEpoch: Double?
    }

    struct WeeklySparkData: Codable {
        let windowStartEpoch: Double?
        let windowEndEpoch: Double?
        let hourly: [HourlyBucket]?
        let maxedHours: [Double]?

        struct HourlyBucket: Codable {
            let epoch: Double
            let cost: Double
        }
    }

    struct ModelAlertData: Codable {
        let active: Bool?
        let model: String?
        let project: String?
        let updatedAt: String?
        let detail: String?
    }

    var resolvedPrimaryLabel: String { primaryLabel ?? "Window" }
    var resolvedSecondaryLabel: String { secondaryLabel ?? "Week" }
    var resolvedTertiaryLabel: String { tertiaryLabel ?? "Fable 5 week" }
    var resolvedPrimary: MetricData? { primary ?? window }
    var resolvedSecondary: MetricData? { secondary ?? weekly }
    var resolvedTertiary: MetricData? { tertiary ?? fableWeekly }
}

struct DebugStatus: Codable {
    let checkedAt: String?
    let agent: String?             // claude | codex
    let status: String?            // fixed | needs_description | no_issue_found | error
    let summary: String?
    let filesChanged: [String]?
    let testsPassed: Bool?
    let notes: String?
    let diffPath: String?

    // Title for the always-visible "Debug Issue" action button when idle.
    func actionTitle() -> String {
        status == "needs_description" ? "Describe the bug…" : "Debug Issue"
    }

    // Compact one-line result, shown only once a check has actually run.
    func resultTitle() -> String? {
        guard let status else { return nil }
        let icon: String
        let word: String
        switch status {
        case "fixed":              icon = "✓"; word = "fixed"
        case "no_issue_found":     icon = "✓"; word = "nothing found"
        case "needs_description":  icon = "?"; word = "needs your description"
        case "error":               icon = "⚠"; word = "check failed"
        default:                    icon = "…"; word = status
        }
        var bits: [String] = []
        if let agent { bits.append(agent) }
        if let age = ageString() { bits.append(age) }
        let suffix = bits.isEmpty ? "" : " (\(bits.joined(separator: ", ")))"
        let label = summary?.isEmpty == false ? " — \(summary!)" : ""
        return "Debug: \(icon) \(word)\(label)\(suffix)"
    }

    private func ageString() -> String? {
        guard let checkedAt,
              let date = ISO8601DateFormatter().date(from: checkedAt) else { return nil }
        let secs = Date().timeIntervalSince(date)
        if secs < 90 { return "just now" }
        if secs < 3600 { return "\(Int(secs / 60))m ago" }
        if secs < 86400 { return "\(Int(secs / 3600))h ago" }
        return "\(Int(secs / 86400))d ago"
    }
}

struct StatuslineRateLimitCache: Codable {
    let rateLimits: RateLimitsData?

    struct RateLimitsData: Codable {
        let sevenDay: LimitData?

        enum CodingKeys: String, CodingKey {
            case sevenDay = "seven_day"
        }
    }

    struct LimitData: Codable {
        let resetsAt: Double?

        enum CodingKeys: String, CodingKey {
            case resetsAt = "resets_at"
        }
    }
}

struct ProviderTheme {
    let tint: NSColor
    let borderColors: [NSColor]?

    init(tint: NSColor, borderColors: [NSColor]? = nil) {
        self.tint = tint
        self.borderColors = borderColors
    }
}

private let weeklyCycleSeconds: Double = 7 * 24 * 60 * 60

struct MenuBarFitPlan: Equatable {
    let barWidth: CGFloat
    let avatarScale: CGFloat
}

enum MenuBarFitPlanner {
    static let maxShrinkStep = 5

    /// Steps down bar width first, then avatar scale, until macOS stops clipping the status item.
    static func plan(preferredBarWidth: CGFloat, avatarMode: Bool, shrinkStep: Int) -> MenuBarFitPlan {
        let clampedBar = max(10, min(120, preferredBarWidth))
        let step = max(0, min(maxShrinkStep, shrinkStep))
        switch step {
        case 0:
            return MenuBarFitPlan(barWidth: clampedBar, avatarScale: 1.0)
        case 1:
            return MenuBarFitPlan(barWidth: min(clampedBar, max(floor(clampedBar * 0.78), 48)), avatarScale: 1.0)
        case 2:
            return MenuBarFitPlan(barWidth: min(clampedBar, max(floor(clampedBar * 0.60), 40)), avatarScale: avatarMode ? 0.88 : 1.0)
        case 3:
            return MenuBarFitPlan(barWidth: min(clampedBar, max(floor(clampedBar * 0.48), 32)), avatarScale: avatarMode ? 0.78 : 1.0)
        case 4:
            return MenuBarFitPlan(barWidth: min(clampedBar, 28), avatarScale: avatarMode ? 0.68 : 1.0)
        default:
            return MenuBarFitPlan(barWidth: min(clampedBar, 24), avatarScale: avatarMode ? 0.58 : 1.0)
        }
    }
}

final class CombinedBarView: NSView {
    static let windowTimeSegments: Int = 15

    enum AlertLevel { case none, warning, critical }

    struct ProviderBars {
        let hasTopBar: Bool
        let topPct: CGFloat
        let bottomPct: CGFloat
        let topIsRemaining: Bool
        let windowTimePct: CGFloat?
        let weekTimePct: CGFloat?
        /// Hourly costs, oldest first, since the 5h window / week started: shape the avatar wave bars.
        let windowActivity: [Double]
        let weekActivity: [Double]
        let cycleActiveDots: Double
        let cycleTotalDots: Int
        let theme: ProviderTheme
        let topAlertLevel: AlertLevel
        let bottomAlertLevel: AlertLevel
        let modelAlertActive: Bool
    }

    var providers: [ProviderBars] = []
    /// Non-empty in avatars mode: one per column (providers, then the DeepSeek clock), drawn on a white tile right of it.
    var avatars: [AgentAvatar] = []
    var avatarFrame = 0
    var avatarScale: CGFloat = 1.0
    var showFaces = false
    var alertFlashOn: Bool = true

    static let sectionGap: CGFloat = 3
    static let maxAvatarHeight: CGFloat = 28

    /// Caps sprite height on tall notched displays while filling standard 24pt menu bars at full scale.
    static func effectiveAvatarHeight(barHeight: CGFloat, scale: CGFloat = 1.0) -> CGFloat {
        let clampedScale = max(0.5, min(1.0, scale))
        return max(12, floor(min(barHeight, maxAvatarHeight) * clampedScale))
    }

    static let avatarFaceScale: CGFloat = 0.78
    static let propWidthAspect: CGFloat = 0.85
    static let sideBarWidth: CGFloat = 4
    static let sideBarGap: CGFloat = 1
    static let avatarBorderWidth: CGFloat = 2
    /// Border width plus room for the time tick's overhang around the wave bars.
    static let avatarInsetY: CGFloat = 3
    static let avatarPadding: CGFloat = 3
    static let timeTickWidth: CGFloat = 1
    static let timeTickOverhang: CGFloat = 1

    /// Full interior height inside the card's rounded border so mood props span border-to-border.
    static func propInnerHeight(barHeight: CGFloat) -> CGFloat {
        max(8, barHeight - avatarBorderWidth * 2)
    }

    /// Horizontal width reserved for the mood prop: sized from full interior height so tall props
    /// (laptop, battery, coffee, Zz, ?) stay full height, narrowing gently only when auto-fit shrinks.
    static func propSlotWidth(barHeight: CGFloat, scale: CGFloat) -> CGFloat {
        let clampedScale = max(0.5, min(1.0, scale))
        return max(9, ceil(propInnerHeight(barHeight: barHeight) * propWidthAspect * clampedScale))
    }

    static func avatarFaceSide(barHeight: CGFloat, scale: CGFloat, showFaces: Bool) -> CGFloat {
        guard showFaces else { return 0 }
        let clampedScale = max(0.5, min(1.0, scale))
        return max(8, floor(propInnerHeight(barHeight: barHeight) * avatarFaceScale * clampedScale))
    }

    /// Vertical 5h wave bar, the (optional) face, the full-height mood prop, then the vertical weekly wave bar.
    static func avatarContentWidth(barHeight: CGFloat, scale: CGFloat, showFaces: Bool) -> CGFloat {
        let face = avatarFaceSide(barHeight: barHeight, scale: scale, showFaces: showFaces)
        let faceGap: CGFloat = showFaces ? 1 : 0
        return (sideBarWidth + sideBarGap) * 2 + face + faceGap + propSlotWidth(barHeight: barHeight, scale: scale)
    }

    static func avatarSlotWidth(height: CGFloat, scale: CGFloat = 1.0, showFaces: Bool) -> CGFloat {
        avatarContentWidth(barHeight: height, scale: scale, showFaces: showFaces) + avatarPadding * 2
    }

    /// DeepSeek keeps its 24h pricing clock beside its face/mood prop (no 5h/weekly wave bars).
    /// The clock takes the width the wave bars occupy on the other cards, so all four cards match.
    static func deepSeekAvatarCardWidth(height: CGFloat, scale: CGFloat = 1.0, showFaces: Bool) -> CGFloat {
        avatarSlotWidth(height: height, scale: scale, showFaces: showFaces)
    }

    static func avatarStripWidth(providerCount: Int, hasDeepSeekClock: Bool, height: CGFloat, scale: CGFloat = 1.0, showFaces: Bool) -> CGFloat {
        let clockColumns = hasDeepSeekClock ? 1 : 0
        let columnCount = providerCount + clockColumns
        guard columnCount > 0 else { return 0 }
        let totalGap = sectionGap * CGFloat(max(columnCount - 1, 0))
        let providersWidth = CGFloat(providerCount) * avatarSlotWidth(height: height, scale: scale, showFaces: showFaces)
        let deepSeekWidth = hasDeepSeekClock ? deepSeekAvatarCardWidth(height: height, scale: scale, showFaces: showFaces) : 0
        return providersWidth + deepSeekWidth + totalGap
    }
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        let trackingArea = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(trackingArea)
        trackingAreaRef = trackingArea
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }

    // DeepSeek has no usage window, so its segment of the strip is a 24h
    // wall clock instead of the Claude/Codex window/weekly bars.
    var drawsDeepSeekClock: Bool = true

    override func draw(_ dirtyRect: NSRect) {
        let clockColumns = drawsDeepSeekClock ? 1 : 0
        let columnCount = providers.count + clockColumns
        guard columnCount > 0 else { return }
        let totalGap = Self.sectionGap * CGFloat(max(columnCount - 1, 0))
        if !avatars.isEmpty {
            let deepSeekWidth = drawsDeepSeekClock
                ? Self.deepSeekAvatarCardWidth(height: bounds.height, scale: avatarScale, showFaces: showFaces)
                : 0
            let minProviderWidth = Self.avatarSlotWidth(height: bounds.height, scale: avatarScale, showFaces: showFaces)
            let providerWidth = providers.isEmpty
                ? 0
                : max(minProviderWidth, (bounds.width - totalGap - deepSeekWidth) / CGFloat(providers.count))
            var originX: CGFloat = 0
            for (idx, provider) in providers.enumerated() {
                let avatar = idx < avatars.count ? avatars[idx] : nil
                drawProvider(x: originX, width: providerWidth, provider: provider, avatar: avatar)
                originX += providerWidth + Self.sectionGap
            }
            if drawsDeepSeekClock {
                let avatar = providers.count < avatars.count ? avatars[providers.count] : nil
                drawDeepSeekClock(x: originX, width: deepSeekWidth, avatar: avatar)
            }
            return
        }
        let cardWidth = max((bounds.width - totalGap) / CGFloat(columnCount), 0)
        for (idx, provider) in providers.enumerated() {
            let originX = CGFloat(idx) * (cardWidth + Self.sectionGap)
            drawProvider(x: originX, width: cardWidth, provider: provider, avatar: nil)
        }
        if drawsDeepSeekClock {
            let originX = CGFloat(providers.count) * (cardWidth + Self.sectionGap)
            drawDeepSeekClock(x: originX, width: cardWidth, avatar: nil)
        }
    }

    private struct AvatarLayout {
        let area: NSRect
        let usageBar: NSRect
        let weeklyBar: NSRect
        let face: NSRect?
        let propRect: NSRect
    }

    /// Both wave bars run the full card height inside the border: 5h on the left, weekly on the
    /// right, with the (optional) face and full-height mood prop centered between them.
    private func avatarLayout(in bgRect: NSRect) -> AvatarLayout {
        let width = Self.avatarContentWidth(barHeight: bgRect.height, scale: avatarScale, showFaces: showFaces)
        let barHeight = bgRect.height - Self.avatarInsetY * 2
        let area = NSRect(x: bgRect.minX + (bgRect.width - width) / 2, y: bgRect.minY + Self.avatarInsetY, width: width, height: barHeight)
        let usageBar = NSRect(x: area.minX, y: area.minY, width: Self.sideBarWidth, height: barHeight)
        let weeklyBar = NSRect(x: area.maxX - Self.sideBarWidth, y: area.minY, width: Self.sideBarWidth, height: barHeight)
        let propHeight = Self.propInnerHeight(barHeight: bgRect.height)
        let faceSide = Self.avatarFaceSide(barHeight: bgRect.height, scale: avatarScale, showFaces: showFaces)
        let faceGap: CGFloat = showFaces ? 1 : 0
        let spriteMinX = usageBar.maxX + Self.sideBarGap
        let face: NSRect? = showFaces
            ? NSRect(x: spriteMinX, y: bgRect.midY - faceSide / 2, width: faceSide, height: faceSide)
            : nil
        let propMinX = spriteMinX + faceSide + faceGap
        let propWidth = max(Self.propSlotWidth(barHeight: bgRect.height, scale: avatarScale), weeklyBar.minX - Self.sideBarGap - propMinX)
        let propRect = NSRect(x: propMinX, y: bgRect.minY + Self.avatarBorderWidth, width: propWidth, height: propHeight)
        return AvatarLayout(area: area, usageBar: usageBar, weeklyBar: weeklyBar, face: face, propRect: propRect)
    }

    private func drawAgentSprite(_ avatar: AgentAvatar, layout: AvatarLayout) {
        AgentSprite.drawParts(avatar, frame: avatarFrame, faceRect: layout.face, propRect: layout.propRect, view: self)
    }

    private static let deepSeekBorderColor = NSColor(calibratedRed: 0.30, green: 0.42, blue: 0.996, alpha: 1)
    private static let cardBorderWidth: CGFloat = 2.5

    private func strokeSideBorders(in rect: NSRect, clipPath: NSBezierPath, color: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()
        let half = Self.cardBorderWidth / 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + half, y: rect.minY))
        path.line(to: NSPoint(x: rect.minX + half, y: rect.maxY))
        path.move(to: NSPoint(x: rect.maxX - half, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX - half, y: rect.maxY))
        path.lineWidth = Self.cardBorderWidth
        color.setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawProvider(x: CGFloat, width: CGFloat, provider: ProviderBars, avatar: AgentAvatar?) {
        let bgRect = NSRect(x: x, y: 0, width: width, height: bounds.height)
        let cardPath = NSBezierPath(roundedRect: bgRect, xRadius: 3.5, yRadius: 3.5)
        if provider.modelAlertActive && alertFlashOn {
            NSColor.systemRed.withAlphaComponent(1.0).setFill()
            cardPath.fill()
        } else {
            NSColor.white.setFill()
            cardPath.fill()
        }

        if let avatar {
            let layout = avatarLayout(in: bgRect)
            drawAgentSprite(avatar, layout: layout)
            drawAvatarBars(layout: layout, provider: provider)
        } else {
            let inset: CGFloat = 3.2
            let barH: CGFloat = 3.2
            let barGap: CGFloat = 1.8
            let cycleGap: CGFloat = 1.5
            let dotSize: CGFloat = 2.6
            let timeRowH: CGFloat = 3.0
            let timeRowGap: CGFloat = 1.0
            let hasCycle = provider.cycleTotalDots > 0
            let hasTimeRow = provider.hasTopBar && provider.windowTimePct != nil
            let reservesTimeRow = hasTimeRow || !provider.hasTopBar
            var totalH = barH * 2 + barGap
            if hasCycle { totalH += cycleGap + dotSize }
            if reservesTimeRow { totalH += timeRowGap + timeRowH }
            let baseY = (bounds.height - totalH) / 2
            let barWidth = max(width - inset * 2, 0)
            let bottomBarY = hasCycle ? (baseY + dotSize + cycleGap) : baseY
            let timeRowY = reservesTimeRow ? (bottomBarY + barH + barGap) : bottomBarY
            let topBarY = reservesTimeRow ? (timeRowY + timeRowH + timeRowGap) : (bottomBarY + barH + barGap)

            let trackColor = (provider.modelAlertActive && alertFlashOn)
                ? NSColor.white
                : NSColor(white: 0.85, alpha: 1.0)
            trackColor.setFill()
            if provider.hasTopBar {
                fill(x: x + inset, y: topBarY, w: barWidth, h: barH)
            }
            fill(x: x + inset, y: bottomBarY, w: barWidth, h: barH)

            if provider.hasTopBar {
                barFillColor(for: provider.topAlertLevel).setFill()
                fill(x: x + inset, y: topBarY, w: barWidth * min(provider.topPct, 1), h: barH)
            }

            barFillColor(for: provider.bottomAlertLevel).setFill()
            fill(x: x + inset, y: bottomBarY, w: barWidth * min(provider.bottomPct, 1), h: barH)

            if hasTimeRow, let pct = provider.windowTimePct {
                if provider.modelAlertActive && alertFlashOn {
                    NSColor.white.setFill()
                    fill(x: x + inset, y: timeRowY, w: barWidth, h: timeRowH)
                }
                drawTimeSquares(
                    x: x + inset,
                    y: timeRowY,
                    width: barWidth,
                    height: timeRowH,
                    pct: pct
                )
            }

            if hasCycle {
                if provider.modelAlertActive && alertFlashOn {
                    NSColor.white.setFill()
                    fill(x: x + inset, y: baseY, w: barWidth, h: dotSize)
                }
                drawCycleDots(
                    x: x + inset,
                    y: baseY,
                    width: barWidth,
                    provider: provider,
                    dotSize: dotSize
                )
            }
        }

        if provider.modelAlertActive && alertFlashOn {
            strokeSideBorders(in: bgRect, clipPath: cardPath, color: .white)
        } else if avatar != nil {
            drawAvatarBorder(in: bgRect, theme: provider.theme)
        } else if let colors = provider.theme.borderColors, colors.count == 4 {
            drawFourColorBorder(in: bgRect, colors: colors)
        } else {
            NSGraphicsContext.saveGraphicsState()
            cardPath.addClip()
            let half = Self.cardBorderWidth / 2
            let border = NSBezierPath()
            border.move(to: NSPoint(x: bgRect.minX + half, y: bgRect.minY))
            border.line(to: NSPoint(x: bgRect.minX + half, y: bgRect.maxY))
            border.move(to: NSPoint(x: bgRect.maxX - half, y: bgRect.minY))
            border.line(to: NSPoint(x: bgRect.maxX - half, y: bgRect.maxY))
            border.lineWidth = Self.cardBorderWidth
            provider.theme.tint.withAlphaComponent(1.0).setStroke()
            border.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// One vertical 5h wave bar and one horizontal weekly wave bar (under the face and mood prop).
    /// Length = % used; thickness follows hourly activity; color = pace vs time (green/yellow/red);
    /// a dark tick, 1pt wider than the bar on each side, marks time elapsed.
    private func drawAvatarBars(layout: AvatarLayout, provider: ProviderBars) {
        if provider.hasTopBar {
            drawWaveBar(layout.usageBar, vertical: true, used: provider.topPct, time: provider.windowTimePct, activity: provider.windowActivity)
        }
        drawWaveBar(layout.weeklyBar, vertical: true, used: provider.bottomPct, time: provider.weekTimePct, activity: provider.weekActivity)
    }

    private static let waveTrackColor = NSColor(white: 0.89, alpha: 1.0)
    private static let markerInk = NSColor(calibratedRed: 0.12, green: 0.16, blue: 0.22, alpha: 1.0)

    private func paceColor(_ level: PaceLevel) -> NSColor {
        switch level {
        case .good: return NSColor(calibratedRed: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
        case .warn: return NSColor(calibratedRed: 0.918, green: 0.702, blue: 0.031, alpha: 1.0)
        case .bad:  return NSColor(calibratedRed: 0.863, green: 0.149, blue: 0.149, alpha: 1.0)
        }
    }

    /// Area-chart wave anchored on the bar's bottom (horizontal) or left (vertical) edge.
    private func drawWaveBar(_ rect: NSRect, vertical: Bool, used: CGFloat, time: CGFloat?, activity: [Double]) {
        Self.waveTrackColor.setFill()
        fill(x: rect.minX, y: rect.minY, w: rect.width, h: rect.height)
        let p = min(max(used, 0), 1)
        if p > 0 {
            let length = (vertical ? rect.height : rect.width) * p
            let depth = vertical ? rect.width : rect.height
            let steps = max(Int(length * 2), 1)
            let wave = NSBezierPath()
            wave.move(to: NSPoint(x: rect.minX, y: rect.minY))
            for k in 0...steps {
                let f = Double(k) / Double(steps)
                let along = length * CGFloat(f)
                let thick = depth * CGFloat(PaceBar.thickness(activity, at: f))
                wave.line(to: vertical
                    ? NSPoint(x: rect.minX + thick, y: rect.minY + along)
                    : NSPoint(x: rect.minX + along, y: rect.minY + thick))
            }
            wave.line(to: vertical
                ? NSPoint(x: rect.minX, y: rect.minY + length)
                : NSPoint(x: rect.minX + length, y: rect.minY))
            wave.close()
            paceColor(PaceBar.level(used: Double(p), time: time.map(Double.init))).setFill()
            wave.fill()
        }
        guard let time else { return }
        let t = min(max(time, 0), 1)
        let w = Self.timeTickWidth, o = Self.timeTickOverhang
        Self.markerInk.setFill()
        if vertical {
            let y = min(max(rect.minY + rect.height * t - w / 2, rect.minY), rect.maxY - w)
            fill(x: rect.minX - o, y: y, w: rect.width + o * 2, h: w)
        } else {
            let x = min(max(rect.minX + rect.width * t - w / 2, rect.minX), rect.maxX - w)
            fill(x: x, y: rect.minY - o, w: w, h: rect.height + o * 2)
        }
    }

    /// Full rounded border in the agent's color (Antigravity: four Google quadrant colors), so agents
    /// stay identifiable even when a fresh window has almost no fill.
    private func drawAvatarBorder(in rect: NSRect, theme: ProviderTheme) {
        let w = Self.avatarBorderWidth
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: w / 2, dy: w / 2), xRadius: 3.5 - w / 2, yRadius: 3.5 - w / 2)
        path.lineWidth = w
        guard let colors = theme.borderColors, colors.count == 4 else {
            theme.tint.withAlphaComponent(1.0).setStroke()
            path.stroke()
            return
        }
        let halfW = rect.width / 2, halfH = rect.height / 2
        let quadrants = [
            NSRect(x: rect.minX, y: rect.midY, width: halfW, height: halfH), // top-left
            NSRect(x: rect.midX, y: rect.midY, width: halfW, height: halfH), // top-right
            NSRect(x: rect.midX, y: rect.minY, width: halfW, height: halfH), // bottom-right
            NSRect(x: rect.minX, y: rect.minY, width: halfW, height: halfH), // bottom-left
        ]
        for (quadrant, color) in zip(quadrants, colors) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: quadrant).addClip()
            color.withAlphaComponent(1.0).setStroke()
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    // Strokes the left and right side borders in 4 quadrant colors (top-left,
    // top-right, bottom-right, bottom-left) with no top/bottom border so the
    // avatar fills the full menu bar height.
    private func drawFourColorBorder(in rect: NSRect, colors: [NSColor]) {
        let cardPath = NSBezierPath(roundedRect: rect, xRadius: 3.5, yRadius: 3.5)
        let half = Self.cardBorderWidth / 2
        let leftX = rect.minX + half
        let rightX = rect.maxX - half
        let segments: [(NSPoint, NSPoint, NSColor)] = [
            (NSPoint(x: leftX, y: rect.midY), NSPoint(x: leftX, y: rect.maxY), colors[0]),   // top-left
            (NSPoint(x: rightX, y: rect.midY), NSPoint(x: rightX, y: rect.maxY), colors[1]), // top-right
            (NSPoint(x: rightX, y: rect.minY), NSPoint(x: rightX, y: rect.midY), colors[2]), // bottom-right
            (NSPoint(x: leftX, y: rect.minY), NSPoint(x: leftX, y: rect.midY), colors[3]),   // bottom-left
        ]
        NSGraphicsContext.saveGraphicsState()
        cardPath.addClip()
        for (start, end, color) in segments {
            let line = NSBezierPath()
            line.move(to: start)
            line.line(to: end)
            line.lineWidth = Self.cardBorderWidth
            color.withAlphaComponent(1.0).setStroke()
            line.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func barFillColor(for level: AlertLevel) -> NSColor {
        switch level {
        case .critical: return NSColor.systemRed.withAlphaComponent(1.0)
        case .warning:  return NSColor.systemOrange.withAlphaComponent(1.0)
        case .none:     return NSColor(white: 0.10, alpha: 1.0)
        }
    }

    private func drawTimeSquares(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, pct: CGFloat) {
        let total = Self.windowTimeSegments
        guard total > 0, width > 0 else { return }
        let segWidth = max(width / CGFloat(total) - 0.3, 0.8)
        let spacing = total > 1 ? (width - segWidth) / CGFloat(total - 1) : 0
        let filledCount = max(0, min(total, Int((pct * CGFloat(total)).rounded(.toNearestOrEven))))
        for idx in 0..<total {
            let rect = NSRect(x: x + CGFloat(idx) * spacing, y: y, width: segWidth, height: height)
            let color = idx < filledCount
                ? NSColor(white: 0.12, alpha: 1.0)
                : NSColor(white: 0.76, alpha: 1.0)
            color.setFill()
            NSBezierPath(rect: rect).fill()
        }
    }

    private func fill(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) {
        guard w > 0 else { return }
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 1.5, yRadius: 1.5).fill()
    }

    private func drawCycleDots(x: CGFloat, y: CGFloat, width: CGFloat, provider: ProviderBars, dotSize: CGFloat) {
        let totalDots = max(provider.cycleTotalDots, 0)
        guard totalDots > 0 else { return }

        let activeDots = min(max(provider.cycleActiveDots, 0), Double(totalDots))
        // Each dot gets an equal segment; grow to ~75% of the segment so dots
        // become short bars at wider widths and circles at narrow widths.
        let segW = width / CGFloat(totalDots)
        let dotW = max(dotSize, segW * 0.75)
        // Corner radius: full half-height (pill) when wide, full half-width (circle) when small.
        let cornerR = min(dotW, dotSize) / 2
        let filledColor = NSColor(white: 0.12, alpha: 1.0)
        let fadedColor = NSColor(white: 0.78, alpha: 1.0)

        for idx in 0..<totalDots {
            let dotX = x + CGFloat(idx) * segW + (segW - dotW) / 2
            let dotRect = NSRect(x: dotX, y: y, width: dotW, height: dotSize)
            let path = NSBezierPath(roundedRect: dotRect, xRadius: cornerR, yRadius: cornerR)
            // Fraction of this dot that's "elapsed" — 1 for past days, 0 for
            // future days, and a growing sliver for today so the current
            // day's dot fills in gradually instead of snapping solid at
            // midnight.
            let fillFraction = min(max(activeDots - Double(idx), 0), 1)
            if fillFraction >= 1 {
                filledColor.setFill()
                path.fill()
            } else if fillFraction <= 0 {
                fadedColor.setFill()
                path.fill()
            } else {
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                fadedColor.setFill()
                NSBezierPath(rect: dotRect).fill()
                filledColor.setFill()
                let filledWidth = dotW * CGFloat(fillFraction)
                NSBezierPath(rect: NSRect(x: dotX, y: y, width: filledWidth, height: dotSize)).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }

    // DeepSeek segment: a 24-hour wall clock colored by the peak/off-peak
    // pricing schedule. Each ring cell is one Pacific-time hour of today,
    // classified with the same UTC-weekday rule the rest of the app uses, so
    // DST shifts and weekend off-peak blocks come out right automatically.
    // The hand points at the current time; the bright arc from the hand to
    // the next price change (or to midnight when the period continues into
    // tomorrow) is the time left in the current period.
    private func drawDeepSeekClock(x: CGFloat, width: CGFloat, avatar: AgentAvatar?) {
        let bgRect = NSRect(x: x, y: 0, width: width, height: bounds.height)
        let cardPath = NSBezierPath(roundedRect: bgRect, xRadius: 3.5, yRadius: 3.5)
        NSColor.white.setFill()
        cardPath.fill()
        if avatar != nil {
            drawAvatarBorder(in: bgRect, theme: ProviderTheme(tint: Self.deepSeekBorderColor))
        } else {
            NSGraphicsContext.saveGraphicsState()
            cardPath.addClip()
            let half = Self.cardBorderWidth / 2
            let border = NSBezierPath()
            border.move(to: NSPoint(x: bgRect.minX + half, y: bgRect.minY))
            border.line(to: NSPoint(x: bgRect.minX + half, y: bgRect.maxY))
            border.move(to: NSPoint(x: bgRect.maxX - half, y: bgRect.minY))
            border.line(to: NSPoint(x: bgRect.maxX - half, y: bgRect.maxY))
            border.lineWidth = Self.cardBorderWidth
            Self.deepSeekBorderColor.setStroke()
            border.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }

        let inset: CGFloat = avatar != nil ? Self.avatarPadding : 3.2
        let innerGap: CGFloat = 1.5
        let clockAreaX = x + inset
        let clockAreaWidth: CGFloat
        if let avatar {
            // DeepSeek has no 5h/weekly limits, so its avatar slot shows only the face and full-height mood prop.
            let propHeight = Self.propInnerHeight(barHeight: bgRect.height)
            let propWidth = Self.propSlotWidth(barHeight: bgRect.height, scale: avatarScale)
            let faceSide = Self.avatarFaceSide(barHeight: bgRect.height, scale: avatarScale, showFaces: showFaces)
            let faceGap: CGFloat = showFaces ? 1 : 0
            let spriteWidth = faceSide + faceGap + propWidth
            let spriteMinX = bgRect.maxX - Self.avatarPadding - spriteWidth
            let faceRect = showFaces ? NSRect(x: spriteMinX, y: bgRect.midY - faceSide / 2, width: faceSide, height: faceSide) : nil
            let propRect = NSRect(x: spriteMinX + faceSide + faceGap, y: bgRect.minY + Self.avatarBorderWidth, width: propWidth, height: propHeight)
            AgentSprite.drawParts(avatar, frame: avatarFrame, faceRect: faceRect, propRect: propRect, view: self)
            clockAreaWidth = max(spriteMinX - innerGap - clockAreaX, 0)
        } else {
            clockAreaWidth = max(width - inset * 2, 0)
        }

        let maxDiameter = avatar != nil ? (bounds.height - Self.avatarInsetY * 2) : (bounds.height - 2)
        let diameter = min(clockAreaWidth, maxDiameter)
        guard diameter >= 7 else { return }
        let cx = avatar != nil ? (clockAreaX + clockAreaWidth / 2) : (x + width / 2)
        let cy = bounds.height / 2
        let rOuter = diameter / 2
        let compact = diameter < 12
        let ringWidth = compact ? max(1.8, diameter * 0.22) : max(2.0, min(2.8, diameter * 0.2))
        let rCenter = rOuter - ringWidth / 2

        var laCalendar = Calendar(identifier: .gregorian)
        laCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let now = Date()
        let startOfToday = laCalendar.startOfDay(for: now)
        let endOfToday = startOfToday.addingTimeInterval(86400)

        func dayFraction(of date: Date) -> CGFloat {
            max(0, min(1, CGFloat(date.timeIntervalSince(startOfToday) / 86400)))
        }
        func angle(forFraction f: CGFloat) -> CGFloat {
            90 - f * 360
        }
        func strokeRingArc(startFraction: CGFloat, endFraction: CGFloat, color: NSColor) {
            let path = NSBezierPath()
            path.lineWidth = ringWidth
            path.lineCapStyle = .butt
            path.appendArc(
                withCenter: NSPoint(x: cx, y: cy),
                radius: rCenter,
                startAngle: angle(forFraction: startFraction),
                endAngle: angle(forFraction: endFraction),
                clockwise: true
            )
            color.setStroke()
            path.stroke()
        }

        // 1. The full 24h schedule ring, dimmed.
        for hour in 0..<24 {
            let epoch = pacificHourEpoch(hour: hour, calendar: laCalendar, dayStart: startOfToday)
            let color = DeepSeekPricing.isOffPeak(epoch: epoch)
                ? DeepSeekPricing.offPeakColor
                : DeepSeekPricing.peakColor
            strokeRingArc(
                startFraction: CGFloat(hour) / 24,
                endFraction: CGFloat(hour + 1) / 24,
                color: color.withAlphaComponent(0.5)
            )
        }

        // 2. Bright arc: from "now" to the next price change. When the next
        //    change falls after midnight the arc runs to the top of the dial
        //    (12 o'clock = next day), meaning "this period continues".
        let nowFraction = dayFraction(of: now)
        let nowIsOffPeak = DeepSeekPricing.isOffPeak(epoch: now.timeIntervalSince1970)
        let currentColor = nowIsOffPeak ? DeepSeekPricing.offPeakColor : DeepSeekPricing.peakColor
        let nextTransition = DeepSeekPricing.nextTransition(nowEpoch: now.timeIntervalSince1970)
        let periodEnd = nextTransition.map { min($0, endOfToday.timeIntervalSince1970) } ?? endOfToday.timeIntervalSince1970
        var periodEndFraction = max(nowFraction, dayFraction(of: Date(timeIntervalSince1970: periodEnd)))
        if periodEndFraction - nowFraction > 0.999 {
            periodEndFraction = nowFraction + 0.999 // guard against a full 360° arc at exactly midnight
        }
        if periodEndFraction - nowFraction > 0.0005 {
            strokeRingArc(
                startFraction: nowFraction,
                endFraction: periodEndFraction,
                color: currentColor.withAlphaComponent(0.95)
            )
        }

        // 3. Next-transition tick — drawn only when the change happens today.
        //    When the period runs past midnight, no tick is drawn; the bright
        //    arc simply running to 12 o'clock already says "continues".
        if let next = nextTransition, next < endOfToday.timeIntervalSince1970 {
            let tickFraction = dayFraction(of: Date(timeIntervalSince1970: next))
            let tickAngle = angle(forFraction: tickFraction)
            let tickPoint = NSPoint(
                x: cx + cos(tickAngle * .pi / 180) * rCenter,
                y: cy + sin(tickAngle * .pi / 180) * rCenter
            )
            NSColor(white: 0.10, alpha: 1.0).setFill()
            let tickR: CGFloat = compact ? 1.0 : 1.5
            NSBezierPath(ovalIn: NSRect(x: tickPoint.x - tickR, y: tickPoint.y - tickR, width: tickR * 2, height: tickR * 2)).fill()
        }

        // 4. The hand + center dot (dark ink on the opaque pure-white dial).
        let handLength = compact ? max(rCenter, 1) : max(rCenter - 1.0, 1)
        let handEnd = NSPoint(
            x: cx + cos(angle(forFraction: nowFraction) * .pi / 180) * handLength,
            y: cy + sin(angle(forFraction: nowFraction) * .pi / 180) * handLength
        )
        let hand = NSBezierPath()
        hand.move(to: NSPoint(x: cx, y: cy))
        hand.line(to: handEnd)
        hand.lineWidth = compact ? 1.0 : 1.2
        hand.lineCapStyle = .round
        NSColor(white: 0.10, alpha: 1.0).setStroke()
        hand.stroke()
        NSColor(white: 0.10, alpha: 1.0).setFill()
        let dotR: CGFloat = compact ? 0.7 : 1.4
        NSBezierPath(ovalIn: NSRect(x: cx - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2)).fill()
    }

    private func pacificHourEpoch(hour: Int, calendar: Calendar, dayStart: Date) -> Double {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: dayStart)?.timeIntervalSince1970
            ?? dayStart.addingTimeInterval(Double(hour) * 3600).timeIntervalSince1970
    }
}

final class ProviderStatusController {
    let dataURL: URL
    let weeklyResetCacheURL: URL?
    let fallbackBuildCommand: String
    let theme: ProviderTheme
    let usagePageURL: URL?
    let apiCreditURL: URL?
    let apiBillingURL: URL?
    let creditsURL: URL?

    private let openTitle: String
    private let sectionTitle: String
    private let primaryDisplayLabel: String?
    private let secondaryDisplayLabel: String
    private let usagePageNote: String?
    private var primaryMenuItem: NSMenuItem!
    private var secondaryMenuItem: NSMenuItem!
    private var tertiaryMenuItem: NSMenuItem!
    private var openUsageMenuItem: NSMenuItem!
    private var extraCreditMenuItem: NSMenuItem?
    private var usageCreditsMenuItem: NSMenuItem?
    private var modelAlertMenuItem: NSMenuItem?
    private var apiCreditMenuItem: NSMenuItem?
    private var apiBillingMenuItem: NSMenuItem?
    private var subscriptionSwitchMenuItem: NSMenuItem?
    private var usagePageNoteMenuItem: NSMenuItem?
    private var creditMenuItems: [NSMenuItem] = []
    private var currentCredits: CreditsStatus?
    private var resetsMenuItem: NSMenuItem?
    private let resetsKey: String?
    private let resetsURL: URL?
    private weak var target: AppDelegate?
    private var openMenuItem: NSMenuItem!
    private var lastReportPath: String?
    private var lastUsageCreditsURL: URL?
    private var currentData: MenubarData?

    init(dataURL: URL, weeklyResetCacheURL: URL? = nil, openTitle: String, sectionTitle: String, fallbackBuildCommand: String, theme: ProviderTheme, usagePageURL: URL? = nil, usagePageNote: String? = nil, apiCreditURL: URL? = nil, apiBillingURL: URL? = nil, creditsURL: URL? = nil, resetsKey: String? = nil, resetsURL: URL? = nil, primaryDisplayLabel: String? = "5 hour", secondaryDisplayLabel: String = "weekly") {
        self.dataURL = dataURL
        self.weeklyResetCacheURL = weeklyResetCacheURL
        self.openTitle = openTitle
        self.sectionTitle = sectionTitle
        self.primaryDisplayLabel = primaryDisplayLabel
        self.secondaryDisplayLabel = secondaryDisplayLabel
        self.fallbackBuildCommand = fallbackBuildCommand
        self.theme = theme
        self.usagePageURL = usagePageURL
        self.usagePageNote = usagePageNote
        self.apiCreditURL = apiCreditURL
        self.apiBillingURL = apiBillingURL
        self.creditsURL = creditsURL
        self.resetsKey = resetsKey
        self.resetsURL = resetsURL
    }

    func install(into menu: NSMenu, target: AppDelegate) {
        self.target = target
        menu.addItem(makeSectionHeaderItem(title: sectionTitle))

        // Metric lines are clickable — clicking a stat opens the provider's
        // report.html dashboard (same target as "Open … Dashboard").
        primaryMenuItem = NSMenuItem(title: "—", action: #selector(AppDelegate.openDashboardFromMenuItem(_:)), keyEquivalent: "")
        primaryMenuItem.target = target
        primaryMenuItem.representedObject = self
        primaryMenuItem.toolTip = "Open the usage dashboard (report.html)"
        primaryMenuItem.isHidden = primaryDisplayLabel == nil
        menu.addItem(primaryMenuItem)

        secondaryMenuItem = NSMenuItem(title: "—", action: #selector(AppDelegate.openDashboardFromMenuItem(_:)), keyEquivalent: "")
        secondaryMenuItem.target = target
        secondaryMenuItem.representedObject = self
        secondaryMenuItem.toolTip = "Open the usage dashboard (report.html)"
        menu.addItem(secondaryMenuItem)

        // Tertiary metric (e.g. the separate Fable 5 weekly limit) — hidden
        // until the data file actually carries one.
        tertiaryMenuItem = NSMenuItem(title: "—", action: #selector(AppDelegate.openDashboardFromMenuItem(_:)), keyEquivalent: "")
        tertiaryMenuItem.target = target
        tertiaryMenuItem.representedObject = self
        tertiaryMenuItem.toolTip = "Open the usage dashboard (report.html)"
        tertiaryMenuItem.isHidden = true
        menu.addItem(tertiaryMenuItem)

        openMenuItem = NSMenuItem(title: openTitle, action: #selector(AppDelegate.openDashboardFromMenuItem(_:)), keyEquivalent: "")
        openMenuItem.target = target
        openMenuItem.representedObject = self
        menu.addItem(openMenuItem)

        openUsageMenuItem = NSMenuItem(title: "Official usage page", action: #selector(AppDelegate.openUsagePageFromMenuItem(_:)), keyEquivalent: "")
        openUsageMenuItem.target = target
        openUsageMenuItem.representedObject = self
        openUsageMenuItem.isEnabled = usagePageURL != nil
        menu.addItem(openUsageMenuItem)

        if let usagePageNote, !usagePageNote.isEmpty {
            let item = NSMenuItem(title: usagePageNote, action: nil, keyEquivalent: "")
            item.isEnabled = false
            usagePageNoteMenuItem = item
            menu.addItem(item)
        }

        if resetsKey != nil {
            let item = NSMenuItem(title: "", action: #selector(AppDelegate.openUsagePageFromMenuItem(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = self
            item.isHidden = true
            resetsMenuItem = item
            menu.addItem(item)
        }

        if creditsURL != nil {
            for tag in 0..<Self.creditRows.count {
                let item = NSMenuItem(title: "", action: #selector(AppDelegate.openCreditLinkFromMenuItem(_:)), keyEquivalent: "")
                item.target = target
                item.representedObject = self
                item.tag = tag
                creditMenuItems.append(item)
                menu.addItem(item)
            }
        } else {
            let ecItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            ecItem.isEnabled = false
            ecItem.isHidden = true
            extraCreditMenuItem = ecItem
            menu.addItem(ecItem)

            let ucItem = NSMenuItem(title: "", action: #selector(AppDelegate.openUsageCreditsFromMenuItem(_:)), keyEquivalent: "")
            ucItem.target = target
            ucItem.representedObject = self
            ucItem.isHidden = true
            usageCreditsMenuItem = ucItem
            menu.addItem(ucItem)
        }

        if sectionTitle == "Claude" {
            let item = NSMenuItem(title: "    switch from api to subscription: rm ~/.config/anthropic/credentials/default.json then do claude logout", action: nil, keyEquivalent: "")
            item.isEnabled = false
            subscriptionSwitchMenuItem = item
            menu.addItem(item)
        }

        let maItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        maItem.isEnabled = false
        maItem.isHidden = true
        modelAlertMenuItem = maItem
        menu.addItem(maItem)

        if apiCreditURL != nil {
            let item = NSMenuItem(title: "API Credit", action: #selector(AppDelegate.openApiCreditFromMenuItem(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = self
            apiCreditMenuItem = item
            menu.addItem(item)
        }

        if apiBillingURL != nil {
            let item = NSMenuItem(title: "API Billing", action: #selector(AppDelegate.openApiBillingFromMenuItem(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = self
            apiBillingMenuItem = item
            menu.addItem(item)
        }

        menu.addItem(.separator())
    }

    private func makeSectionHeaderItem(title: String) -> NSMenuItem {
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

    func openDashboard() {
        guard let reportPath = lastReportPath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: reportPath))
    }

    func openUsagePage() {
        guard let usagePageURL else { return }
        NSWorkspace.shared.open(usagePageURL)
    }

    func openApiCredit() {
        guard let apiCreditURL else { return }
        NSWorkspace.shared.open(apiCreditURL)
    }

    func openApiBilling() {
        guard let apiBillingURL else { return }
        NSWorkspace.shared.open(apiBillingURL)
    }

    enum CreditRow {
        case link(String)
        case toggleUsageSwitch
        case setUsageCap
        case setApiCap
    }

    // One entry per credit row, in menu order; the rows' titles are built in refreshCredits().
    static let creditRows: [CreditRow] = [
        .link("https://claude.ai/settings/usage"),
        .toggleUsageSwitch,
        .setUsageCap,
        .link("https://claude.ai/settings/usage"),
        .link("https://platform.claude.com/settings/billing"),
        .link("https://platform.claude.com/settings/billing"),
        .setApiCap,
    ]

    func creditRowTapped(tag: Int) {
        guard tag >= 0, tag < Self.creditRows.count else { return }
        switch Self.creditRows[tag] {
        case .link(let urlString):
            if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
        case .toggleUsageSwitch:
            target?.changeCredits(.toggleUsageSwitch, credits: currentCredits)
        case .setUsageCap:
            target?.changeCredits(.setUsageCap, credits: currentCredits)
        case .setApiCap:
            target?.changeCredits(.setApiCap, credits: currentCredits)
        }
    }

    func openUsageCredits() {
        guard let lastUsageCreditsURL else { return }
        NSWorkspace.shared.open(lastUsageCreditsURL)
    }

    private static func creditsBalanceTitle(_ name: String, _ section: CreditsStatus.Section?) -> String {
        guard let section, let balance = section.balance else {
            let reason = section?.status == "login" ? "sign-in needed" : "not read yet"
            return "\(name): balance unavailable (\(reason))"
        }
        var title = "\(name): $\(String(format: "%.2f", balance)) left"
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let asOf = section.asOf, let date = iso.date(from: asOf) {
            let formatter = DateFormatter()
            formatter.dateFormat = "MMM d, h:mm a"
            title += " (as of \(formatter.string(from: date)))"
        }
        if section.status != nil, section.status != "ok" { title += " [stale]" }
        return title
    }

    func refreshCredits() {
        guard creditMenuItems.count == Self.creditRows.count else { return }
        let status = creditsURL
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(CreditsStatus.self, from: $0) }
        let usage = status?.usage
        currentCredits = status
        var cap = "    Monthly cap: click to change"
        if let limit = usage?.monthlyLimit {
            cap = "    Monthly cap $\(String(format: "%.0f", limit))"
            if let spent = usage?.spent {
                cap += ", $\(String(format: "%.2f", spent)) spent"
                if spent >= limit { cap += " (cap reached)" }
            }
            if let auto = usage?.autoReload { cap += ", auto-reload \(auto)" }
            cap += " - click to change"
        }
        var apiCap = "Monthly cap: click to change"
        if let limit = status?.api?.monthlyLimit {
            apiCap = "Monthly cap $\(String(format: "%.0f", limit))"
            if let spent = status?.api?.spent { apiCap += ", $\(String(format: "%.2f", spent)) spent" }
            apiCap += " - click to change"
        }
        let switchTitle: String
        switch usage?.enabled {
        case .some(true): switchTitle = "    Use past plan limit: ON - click to turn OFF"
        case .some(false): switchTitle = "    Use past plan limit: OFF - click to turn ON"
        case .none: switchTitle = "    Use past plan limit: unknown"
        }
        let titles = [
            Self.creditsBalanceTitle("Usage credits", usage),
            switchTitle,
            cap,
            "Top up",
            Self.creditsBalanceTitle("API credits", status?.api),
            "Top up",
            apiCap,
        ]
        for (item, title) in zip(creditMenuItems, titles) { item.title = title }
    }

    // Title for the "usage limit resets" row, or nil to hide it when the
    // scraper has not read the count yet. Expired entries are ignored so a
    // stale "next expires" date never shows.
    static func resetsTitle(_ resets: CreditsStatus.Resets?, now: Date = Date()) -> String? {
        guard let resets, let available = resets.available else { return nil }
        var title = available == 0 ? "Resets: none left" : "Resets: \(available) left"
        if available > 0,
           let next = (resets.expiries ?? []).filter({ $0 > now.timeIntervalSince1970 }).min() {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
            formatter.dateFormat = "MMM d"
            title += " (next expires \(formatter.string(from: Date(timeIntervalSince1970: next))))"
        }
        if let status = resets.status, status != "ok" { title += " [stale]" }
        return title
    }

    func refreshResets() {
        guard let item = resetsMenuItem, let key = resetsKey else { return }
        let status = resetsURL
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(CreditsStatus.self, from: $0) }
        if let title = Self.resetsTitle(status?.resets?[key]) {
            item.title = title
            item.isHidden = false
        } else {
            item.isHidden = true
        }
    }

    func refresh() {
        refreshCredits()
        refreshResets()
        guard let jsonData = try? Data(contentsOf: dataURL),
              let data = try? JSONDecoder().decode(MenubarData.self, from: jsonData) else {
            // Keep the last known good snapshot on a transient read/decode glitch
            // so a provider card never flashes empty or drops rows mid-write.
            if FileManager.default.fileExists(atPath: dataURL.path), let existing = currentData {
                updateDisplay(data: existing)
                return
            }
            currentData = nil
            if primaryDisplayLabel != nil {
                primaryMenuItem.title = "No data (run \(fallbackBuildCommand))"
            }
            secondaryMenuItem.title = "\(secondaryDisplayLabel) - no data yet"
            tertiaryMenuItem.isHidden = true
            openMenuItem.isEnabled = false
            return
        }
        currentData = data
        lastReportPath = data.reportPath
        openMenuItem.isEnabled = lastReportPath != nil
        updateDisplay(data: data)
    }

    func barState() -> CombinedBarView.ProviderBars {
        let primary = currentData?.resolvedPrimary
        let primaryBarPct = displayBarPct(for: primary)
        let primaryPct = CGFloat(primaryBarPct ?? 0)
        let secondaryPct = CGFloat(displayBarPct(for: currentData?.resolvedSecondary) ?? 0)
        let cycle = resolvedWeeklyCycle()
        let cycleTotalDots = cycle?.totalDots ?? 0
        let cycleActiveDots = cycle?.activeDots ?? 0
        let wTimePct = windowTimePct(for: primary)
        let weekProgress: Double? = cycleTotalDots > 0
            ? cycleActiveDots / Double(cycleTotalDots)
            : nil
        let topAlert = alertLevel(usedPct: Double(primaryPct), timePct: wTimePct.map(Double.init))
        let bottomAlert = alertLevel(usedPct: Double(secondaryPct), timePct: weekProgress)
        let now = Date().timeIntervalSince1970
        let buckets = (currentData?.weeklySpark?.hourly ?? []).map { (epoch: $0.epoch, cost: $0.cost) }
        return CombinedBarView.ProviderBars(
            hasTopBar: primaryBarPct != nil,
            topPct: primaryPct,
            bottomPct: secondaryPct,
            topIsRemaining: primary?.isRemaining ?? false,
            windowTimePct: wTimePct,
            weekTimePct: weekProgress.map { CGFloat($0) },
            windowActivity: PaceBar.activity(buckets: buckets, start: primary?.startEpoch, end: now),
            weekActivity: PaceBar.activity(buckets: buckets, start: currentData?.weeklySpark?.windowStartEpoch, end: now),
            cycleActiveDots: cycleActiveDots,
            cycleTotalDots: cycleTotalDots,
            theme: theme,
            topAlertLevel: topAlert,
            bottomAlertLevel: bottomAlert,
            modelAlertActive: currentData?.modelAlert?.active == true
        )
    }

    private func alertLevel(usedPct: Double, timePct: Double?) -> CombinedBarView.AlertLevel {
        if usedPct >= 0.95 { return .critical }
        if let t = timePct, usedPct > t { return .warning }
        return .none
    }

    private func windowTimePct(for metric: MenubarData.MetricData?) -> CGFloat? {
        guard let metric, let start = metric.startEpoch, let end = metric.endEpoch, end > start else {
            return nil
        }
        let now = Date().timeIntervalSince1970
        let pct = (now - start) / (end - start)
        return CGFloat(max(0, min(1, pct)))
    }

    private func displayBarPct(for metric: MenubarData.MetricData?) -> Double? {
        guard let metric, let pct = metric.pct else { return nil }
        if metric.isRemaining == true {
            return max(0, min(1, 1 - pct))
        }
        return pct
    }

    func avatarMoodInput(now: Double) -> AgentMoodInput {
        let primary = currentData?.resolvedPrimary
        let buckets = (currentData?.weeklySpark?.hourly ?? []).map { (epoch: $0.epoch, amount: $0.cost) }
        return AgentMoodInput(
            windowUsedPct: displayBarPct(for: primary),
            weeklyUsedPct: displayBarPct(for: currentData?.resolvedSecondary),
            windowStartEpoch: primary?.startEpoch,
            lastActiveHourEpoch: AgentMoodClassifier.lastActiveHourEpoch(buckets),
            dataUpdatedEpoch: AgentMoodClassifier.parseISO(currentData?.updatedAt),
            now: now
        )
    }

    /// Used-fraction (0...1) of this provider's current 5h window, the same
    /// value the top bar segment shows. Used by DeepSeekBalanceController to
    /// decide whether to nudge back to Claude/Codex when they still have headroom.
    func currentWindowUsedPct() -> Double? {
        displayBarPct(for: currentData?.resolvedPrimary)
    }

    private func updateDisplay(data: MenubarData) {
        if let primaryDisplayLabel {
            if let metric = data.resolvedPrimary, let pct = metric.pct {
                primaryMenuItem.title = formatMetric(label: primaryDisplayLabel, metric: metric, pct: pct)
            } else if let metric = data.resolvedPrimary {
                primaryMenuItem.title = formatRawMetric(label: data.resolvedPrimaryLabel, metric: metric)
            } else {
                primaryMenuItem.title = "\(primaryDisplayLabel) - no data yet"
            }
        }

        if let metric = data.resolvedSecondary, let pct = metric.pct {
            secondaryMenuItem.title = formatMetric(
                label: secondaryDisplayLabel,
                metric: metric,
                pct: pct,
                fallbackResetEpoch: resolvedWeeklyCycle()?.resetEpoch,
                includeResetDate: true
            )
        } else {
            secondaryMenuItem.title = "\(secondaryDisplayLabel) - no data yet"
        }

        if let metric = data.resolvedTertiary {
            if let pct = metric.pct {
                tertiaryMenuItem.title = formatMetric(label: data.resolvedTertiaryLabel, metric: metric, pct: pct, includeResetDate: true)
            } else if let usageDisplay = metric.usageDisplay {
                tertiaryMenuItem.title = "\(data.resolvedTertiaryLabel) - \(usageDisplay)"
            } else {
                tertiaryMenuItem.title = "\(data.resolvedTertiaryLabel) - no data yet"
            }
            tertiaryMenuItem.isHidden = false
        } else {
            tertiaryMenuItem.isHidden = true
        }

        if let spent = data.extraSpent {
            if let purchased = data.extraPurchased {
                let balance = max(0, purchased - spent)
                extraCreditMenuItem?.title = "    Extra credit: $\(String(format: "%.2f", balance)) left of $\(String(format: "%.2f", purchased))"
            } else {
                extraCreditMenuItem?.title = "    Extra credit: $\(String(format: "%.2f", spent)) spent"
            }
            extraCreditMenuItem?.isHidden = false
        } else {
            extraCreditMenuItem?.isHidden = true
        }

        lastUsageCreditsURL = (data.usageCreditsUrl ?? data.reconciliationUrl).flatMap { URL(string: $0) }
        if lastUsageCreditsURL != nil {
            usageCreditsMenuItem?.title = "    Usage Credits"
            usageCreditsMenuItem?.isHidden = false
            usageCreditsMenuItem?.isEnabled = true
        } else if let balance = data.usageCreditsBalance {
            usageCreditsMenuItem?.title = "    Usage Credits (manual): $\(String(format: "%.2f", balance))"
            usageCreditsMenuItem?.isHidden = false
            usageCreditsMenuItem?.isEnabled = false
        } else {
            usageCreditsMenuItem?.isHidden = true
        }

        if data.modelAlert?.active == true {
            modelAlertMenuItem?.title = "    Expensive model: \(data.modelAlert?.model ?? "unknown")"
            if let detail = data.modelAlert?.detail {
                modelAlertMenuItem?.toolTip = detail
            }
            modelAlertMenuItem?.isHidden = false
        } else {
            modelAlertMenuItem?.isHidden = true
        }
    }

    func hoverSummaryLines() -> [HoverMetricRow] {
        var lines: [HoverMetricRow] = []
        if let primaryDisplayLabel {
            if let metric = currentData?.resolvedPrimary, let pct = metric.pct {
                lines.append(formatHoverMetricLine(label: hoverProviderMetricLabel(primaryDisplayLabel), metric: metric, pct: pct))
            } else if let data = currentData, let metric = data.resolvedPrimary {
                lines.append(formatHoverRawLine(label: hoverProviderMetricLabel(data.resolvedPrimaryLabel), metric: metric))
            } else {
                lines.append(formatHoverStatusLine(label: hoverProviderMetricLabel(primaryDisplayLabel), status: "no data"))
            }
        }
        if let metric = currentData?.resolvedSecondary, let pct = metric.pct {
            lines.append(formatHoverMetricLine(label: hoverProviderMetricLabel(secondaryDisplayLabel), metric: metric, pct: pct))
        } else {
            lines.append(formatHoverStatusLine(label: hoverProviderMetricLabel(secondaryDisplayLabel), status: "no data"))
        }
        if let data = currentData, let metric = data.resolvedTertiary {
            let tertiaryLabel = hoverTertiaryLabel(data.resolvedTertiaryLabel)
            if let pct = metric.pct {
                lines.append(formatHoverMetricLine(label: tertiaryLabel, metric: metric, pct: pct))
            } else if let usageDisplay = metric.usageDisplay {
                // No ceiling known yet — show the raw usage figure instead of nothing.
                lines.append(formatHoverStatusLine(label: tertiaryLabel, status: usageDisplay))
            }
        }
        return lines
    }

    // Only meaningful when the live weekly reset epoch is known (same gate
    // build.js uses for weeklySpark itself) and the window hasn't already
    // rolled over since the last build — a stale snapshot falls back to the
    // plain secondary text row instead of showing a dead chart.
    private func weeklySparkModel() -> WeeklySparkModel? {
        guard let spark = currentData?.weeklySpark,
              let start = spark.windowStartEpoch,
              let end = spark.windowEndEpoch,
              end > start,
              let hourlyRaw = spark.hourly, !hourlyRaw.isEmpty,
              let pct = currentData?.resolvedSecondary?.pct
        else { return nil }
        let now = Date().timeIntervalSince1970
        guard now < end else { return nil }
        let buckets = hourlyRaw.map { WeeklySparkModel.HourBucket(epoch: $0.epoch, cost: max(0, $0.cost)) }
        return WeeklySparkModel(
            windowStartEpoch: start,
            windowEndEpoch: end,
            hourly: buckets,
            maxedEpochs: Set(spark.maxedHours ?? []),
            currentPct: max(0, min(1, pct)),
            nowEpoch: now,
            tint: theme.tint
        )
    }

    func hoverMenuRows(target: AppDelegate) -> [HoverRow] {
        var rows: [HoverRow] = [.header(sectionTitle, theme.tint)]
        appendMenuItem(primaryMenuItem, to: &rows, tint: theme.tint)

        // Everything that would otherwise stack below the chart — collected
        // separately so it can run down the chart's left side instead,
        // filling the space the chart itself doesn't need there.
        var sideRows: [HoverRow] = []
        appendMenuItem(tertiaryMenuItem, to: &sideRows, tint: theme.tint) { [weak self] in self?.openDashboard() }
        let linksStart = sideRows.count
        appendMenuItem(openMenuItem, to: &sideRows, tint: theme.tint) { [weak self] in self?.openDashboard() }
        appendMenuItem(openUsageMenuItem, to: &sideRows, tint: theme.tint) { [weak self] in self?.openUsagePage() }
        mergeIntoLine(&sideRows, from: linksStart)
        appendMenuItem(usagePageNoteMenuItem, to: &sideRows, tint: nil)
        appendMenuItem(resetsMenuItem, to: &sideRows, tint: theme.tint) { [weak self] in self?.openUsagePage() }
        appendMenuItem(extraCreditMenuItem, to: &sideRows, tint: theme.tint)
        appendMenuItem(usageCreditsMenuItem, to: &sideRows, tint: theme.tint) { [weak self] in self?.openUsageCredits() }
        appendMenuItem(subscriptionSwitchMenuItem, to: &sideRows, tint: theme.tint)
        appendMenuItem(modelAlertMenuItem, to: &sideRows, tint: NSColor.systemRed)
        appendMenuItem(apiCreditMenuItem, to: &sideRows, tint: theme.tint) { [weak self] in self?.openApiCredit() }
        appendMenuItem(apiBillingMenuItem, to: &sideRows, tint: theme.tint) { [weak self] in self?.openApiBilling() }
        var usageCreditHeaderRows: [HoverRow] = []
        var usageCreditDetailRows: [HoverRow] = []
        var apiCreditRows: [HoverRow] = []
        for item in creditMenuItems {
            let tag = item.tag
            if tag >= 4 {
                appendMenuItem(item, to: &apiCreditRows, tint: theme.tint) { [weak self] in self?.creditRowTapped(tag: tag) }
            } else if tag == 0 || tag == 3 {
                appendMenuItem(item, to: &usageCreditHeaderRows, tint: theme.tint) { [weak self] in self?.creditRowTapped(tag: tag) }
            } else {
                appendMenuItem(item, to: &usageCreditDetailRows, tint: theme.tint) { [weak self] in self?.creditRowTapped(tag: tag) }
            }
        }
        if !usageCreditHeaderRows.isEmpty {
            sideRows.append(usageCreditHeaderRows.count > 1 ? .line(usageCreditHeaderRows) : usageCreditHeaderRows[0])
        }
        sideRows.append(contentsOf: usageCreditDetailRows)

        // Left column: header + the menu-style rows. Right column: the
        // headline usage row above the chart (or the weekly row when there
        // is no chart data yet).
        var rightRows = Array(rows.dropFirst())
        if let sparkModel = weeklySparkModel() {
            rightRows.append(.weeklySpark(sparkModel))
        } else {
            appendMenuItem(secondaryMenuItem, to: &rightRows, tint: theme.tint) { [weak self] in self?.openDashboard() }
        }
        var sectionRows: [HoverRow] = [.columns(left: [rows[0]] + sideRows, right: rightRows)]
        if !apiCreditRows.isEmpty {
            // Place API credits + Top up + Monthly cap on one full-width line
            // below the two-column block so it uses the space beneath the
            // shorter right-hand graph without pushing the graph wider.
            sectionRows.append(apiCreditRows.count > 1 ? .line(apiCreditRows) : apiCreditRows[0])
        }
        return sectionRows
    }

    // Collapses the rows appended since `start` into one side-by-side line,
    // but only when both rows actually exist — a hidden menu item must not
    // leave a one-element line behind.
    private func mergeIntoLine(_ rows: inout [HoverRow], from start: Int) {
        guard rows.count - start == 2 else { return }
        let pair = Array(rows[start...])
        rows.removeSubrange(start...)
        rows.append(.line(pair))
    }

    func activeModelAlertNotification() -> (key: String, title: String, body: String)? {
        guard currentData?.modelAlert?.active == true else { return nil }
        let model = currentData?.modelAlert?.model ?? "unknown"
        let project = currentData?.modelAlert?.project ?? "unknown"
        let key = "\(sectionTitle)|\(model)|\(project)"
        return (
            key,
            "\(sectionTitle) expensive model active",
            "\(model) in \(project). Switch back when this work is done."
        )
    }

    private func appendMenuItem(_ item: NSMenuItem?, to rows: inout [HoverRow], tint: NSColor?, action: (() -> Void)? = nil) {
        guard let item, !item.isHidden, !item.title.isEmpty else { return }
        if item.isEnabled, let action {
            rows.append(.button(title: item.title, tint: tint, action: action))
        } else {
            rows.append(.text(item.title, tint))
        }
    }

    private func hoverProviderMetricLabel(_ metricLabel: String) -> String {
        let providerWidth = 8
        if sectionTitle.count >= providerWidth {
            return "\(sectionTitle) \(metricLabel)"
        }
        return sectionTitle + String(repeating: " ", count: providerWidth - sectionTitle.count) + metricLabel
    }

    private func hoverTertiaryLabel(_ label: String) -> String {
        if label.localizedCaseInsensitiveContains("fable") {
            return "Fable 5"
        }
        return label
    }

    private func formatHoverMetricLine(label: String, metric: MenubarData.MetricData, pct: Double) -> HoverMetricRow {
        if let estimate = metric.usageDisplay, estimate.localizedCaseInsensitiveContains("est") {
            let suffix = timeLeftString(epoch: metric.endEpoch).map {
                metric.resetDetected == true ? " (\($0) left, reset detected)" : " (\($0) left)"
            } ?? (metric.resetDetected == true ? " (reset detected)" : "")
            return HoverMetricRow(label: label, value: estimate, suffix: suffix)
        }
        let usedFraction = metric.isRemaining == true ? 1 - pct : pct
        let usedPct = Int((max(0, min(1, usedFraction)) * 100).rounded())
        let percent = "\(usedPct)%"
        let suffix = timeLeftString(epoch: metric.endEpoch).map {
            metric.resetDetected == true ? " used (\($0) left, reset detected)" : " used (\($0) left)"
        } ?? (metric.resetDetected == true ? " used (reset detected)" : " used")
        return HoverMetricRow(label: label, value: percent, suffix: suffix)
    }

    private func formatHoverRawLine(label: String, metric: MenubarData.MetricData) -> HoverMetricRow {
        let usage = metric.usageDisplay ?? String(format: "%.0f", metric.usage)
        if let detail = metric.detail, !detail.isEmpty {
            return HoverMetricRow(label: label, value: usage, suffix: "(\(detail))")
        }
        return HoverMetricRow(label: label, value: usage, suffix: "")
    }

    private func formatHoverStatusLine(label: String, status: String) -> HoverMetricRow {
        HoverMetricRow(label: label, value: status, suffix: "")
    }

    private func formatMetricPercent(metric: MenubarData.MetricData, pct: Double) -> String {
        if let estimate = metric.usageDisplay, estimate.localizedCaseInsensitiveContains("est") {
            if let timeLeft = timeLeftString(epoch: metric.endEpoch) {
                return "\(estimate) (\(timeLeft) left)"
            }
            return estimate
        }
        let usedFraction = metric.isRemaining == true ? 1 - pct : pct
        let usedPct = Int((max(0, min(1, usedFraction)) * 100).rounded())
        if let timeLeft = timeLeftString(epoch: metric.endEpoch) {
            return "\(usedPct)% used (\(timeLeft) left)"
        }
        return "\(usedPct)% used"
    }

    private func timeLeftString(epoch: Double?) -> String? {
        guard let epoch else { return nil }
        let secs = epoch - Date().timeIntervalSince1970
        guard secs > 0 else { return nil }
        let total = Int(secs)
        let days  = total / 86400
        let hours = (total % 86400) / 3600
        let mins  = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(mins)m"
    }

    private func formatResetTime(_ epoch: Double, includeDate: Bool) -> String {
        let date = Date(timeIntervalSince1970: epoch)
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = includeDate ? "MMM d, h:mm a" : "h:mm a"
        return formatter.string(from: date)
    }

    private func formatMetric(
        label: String,
        metric: MenubarData.MetricData,
        pct: Double,
        fallbackResetEpoch: Double? = nil,
        includeResetDate: Bool = false
    ) -> String {
        let usedFraction = metric.isRemaining == true ? 1 - pct : pct
        let usedPct = Int((max(0, min(1, usedFraction)) * 100).rounded())
        let leftPct = 100 - usedPct
        let now = Date().timeIntervalSince1970
        let resetEpoch = [metric.endEpoch, fallbackResetEpoch]
            .compactMap { $0 }
            .first { $0 > now }
        if let resetEpoch {
            let resetParts = [
                timeLeftString(epoch: resetEpoch).map { "in \($0)" },
                "at \(formatResetTime(resetEpoch, includeDate: includeResetDate))",
            ].compactMap { $0 }
            let resetNote = metric.resetDetected == true ? ", usage reset detected" : ""
            if let estimate = metric.usageDisplay, estimate.localizedCaseInsensitiveContains("est") {
                return "\(label) - \(estimate) (resets \(resetParts.joined(separator: " "))\(resetNote))"
            }
            return "\(label) - \(usedPct)% used (\(leftPct)% left, resets \(resetParts.joined(separator: " "))\(resetNote))"
        }
        if let detail = metric.detail, !detail.isEmpty {
            if let estimate = metric.usageDisplay, estimate.localizedCaseInsensitiveContains("est") {
                return "\(label) - \(estimate) (\(detail))"
            }
            return "\(label) - \(usedPct)% used (\(leftPct)% left, \(detail))"
        }
        if let estimate = metric.usageDisplay, estimate.localizedCaseInsensitiveContains("est") {
            return "\(label) - \(estimate)"
        }
        return "\(label) - \(usedPct)% used (\(leftPct)% left)"
    }

    private func formatRawMetric(label: String, metric: MenubarData.MetricData) -> String {
        let usage = metric.usageDisplay ?? String(format: "%.0f", metric.usage)
        if let detail = metric.detail, !detail.isEmpty {
            return "\(label) - \(usage) (\(detail))"
        }
        return "\(label) - \(usage)"
    }

    private func resolvedWeeklyCycle() -> MenubarData.WeeklyCycleData? {
        if let cycle = currentData?.weeklyCycle {
            return normalizedWeeklyCycle(cycle)
        }
        if let resetEpoch = currentData?.resolvedSecondary?.endEpoch {
            return buildWeeklyCycle(resetEpoch: resetEpoch)
        }
        guard let resetEpoch = readFallbackResetEpoch() else { return nil }
        return buildWeeklyCycle(resetEpoch: resetEpoch)
    }

    private func normalizedWeeklyCycle(_ cycle: MenubarData.WeeklyCycleData) -> MenubarData.WeeklyCycleData? {
        guard let resetEpoch = cycle.resetEpoch else { return cycle }
        let now = Date().timeIntervalSince1970
        if resetEpoch > now {
            return cycle
        }

        let windowsElapsed = floor((now - resetEpoch) / weeklyCycleSeconds) + 1
        let normalizedResetEpoch = resetEpoch + windowsElapsed * weeklyCycleSeconds
        return buildWeeklyCycle(resetEpoch: normalizedResetEpoch)
    }

    private func readFallbackResetEpoch() -> Double? {
        guard let url = weeklyResetCacheURL,
              let jsonData = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(StatuslineRateLimitCache.self, from: jsonData)
        else {
            return nil
        }
        return cache.rateLimits?.sevenDay?.resetsAt
    }

    private func buildWeeklyCycle(resetEpoch: Double) -> MenubarData.WeeklyCycleData? {
        let resetDate = Date(timeIntervalSince1970: resetEpoch)
        guard let timeZone = TimeZone(identifier: "America/Los_Angeles") else { return nil }
        let resetDateStr = laDateString(for: resetDate, timeZone: timeZone)
        let includesResetDate = !isMidnight(date: resetDate, timeZone: timeZone)
        let cycleEndDateStr = includesResetDate ? resetDateStr : shiftDateString(resetDateStr, by: -1)
        let cycleStartDateStr = shiftDateString(cycleEndDateStr, by: -6)
        let now = Date()
        let todayDateStr = laDateString(for: now, timeZone: timeZone)
        let daysElapsed = max(0, dayDiff(from: cycleStartDateStr, to: todayDateStr))
        let dayFraction = fractionOfDayElapsed(date: now, timeZone: timeZone)
        let activeDots = min(7.0, Double(daysElapsed) + dayFraction)
        return MenubarData.WeeklyCycleData(totalDots: 7, activeDots: activeDots, resetEpoch: resetEpoch)
    }

    private func laDateString(for date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func isMidnight(date: Date, timeZone: TimeZone) -> Bool {
        let calendar = Calendar(identifier: .gregorian)
        var localCalendar = calendar
        localCalendar.timeZone = timeZone
        let components = localCalendar.dateComponents([.hour, .minute, .second], from: date)
        return components.hour == 0 && components.minute == 0 && components.second == 0
    }

    private func fractionOfDayElapsed(date: Date, timeZone: TimeZone) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.hour, .minute, .second], from: date)
        let seconds = Double(components.hour ?? 0) * 3600 + Double(components.minute ?? 0) * 60 + Double(components.second ?? 0)
        return seconds / 86400
    }

    private func shiftDateString(_ dateStr: String, by days: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: dateStr),
              let shifted = Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: date)
        else {
            return dateStr
        }
        return formatter.string(from: shifted)
    }

    private func dayDiff(from start: String, to end: String) -> Int {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let startDate = formatter.date(from: start),
              let endDate = formatter.date(from: end)
        else {
            return 0
        }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: startDate, to: endDate).day ?? 0
    }
}

final class SingleInstanceGuard {
    private let fd: Int32

    init?(lockPath: String) {
        fd = open(lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        if fd == -1 { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return nil
        }
    }

    deinit {
        flock(fd, LOCK_UN)
        close(fd)
    }
}

struct HoverMetricRow {
    let label: String
    let value: String
    let suffix: String
    let tint: NSColor?

    init(label: String, value: String, suffix: String, tint: NSColor? = nil) {
        self.label = label
        self.value = value
        self.suffix = suffix
        self.tint = tint
    }
}

enum HoverRow {
    case header(String, NSColor)
    case text(String, NSColor?)
    case button(title: String, tint: NSColor?, action: () -> Void)
    case iconButton(title: String, symbolName: String, tint: NSColor?, toolTip: String?, action: () -> Void)
    case infoBadge(title: String, symbolName: String, toolTip: String)
    case metric(HoverMetricRow)
    case slider(label: String, value: Double, minValue: Double, maxValue: Double, onChange: (CGFloat) -> Void)
    case weeklySpark(WeeklySparkModel)
    case deepseekSpark(DeepSeekSparkModel)
    // Rows placed side by side on one line, each at its natural width.
    case line([HoverRow])
    // One provider section: a left and a right column, top-aligned, so the
    // chart sits beside the rows it belongs to.
    case columns(left: [HoverRow], right: [HoverRow])
    case separator
}

// Precomputed inputs for WeeklySparkView — all client-side math (cumulative
// sum, pace-color tiers, idle runs, exhaustion projection) lives in the view
// itself, not here, so a stale JSON snapshot never shows a wrong "now".
struct WeeklySparkModel {
    struct HourBucket { let epoch: Double; let cost: Double }

    let windowStartEpoch: Double
    let windowEndEpoch: Double
    let hourly: [HourBucket]   // elapsed hours only, oldest → newest
    let maxedEpochs: Set<Double>
    let currentPct: Double     // authoritative "now" position, 0...1
    let nowEpoch: Double
    let tint: NSColor
}

final class HoverSeparatorView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.separatorColor.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: frame.width, height: 1)
    }
}

final class HoverMetricLineView: NSView {
    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    init(row: HoverMetricRow) {
        super.init(frame: NSRect(x: 0, y: 0, width: 336, height: 20))

        let label = makeSelectableLabel(row.label)
        label.font = Self.font
        label.textColor = row.tint ?? .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 0, y: 1, width: 132, height: 18)
        addSubview(label)

        let value = makeSelectableLabel(row.value)
        value.font = Self.font
        value.textColor = row.tint ?? .labelColor
        value.alignment = .right
        value.lineBreakMode = .byClipping
        value.frame = NSRect(x: 138, y: 1, width: 70, height: 18)
        addSubview(value)

        let suffix = makeSelectableLabel(row.suffix)
        suffix.font = Self.font
        suffix.textColor = row.tint ?? .labelColor
        suffix.lineBreakMode = .byTruncatingTail
        suffix.frame = NSRect(x: 214, y: 1, width: 122, height: 18)
        addSubview(suffix)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 336, height: 20)
    }
}

final class HoverTextLineView: NSView {
    private static let normalFont = NSFont.systemFont(ofSize: 12)
    private static let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    private let label: NSTextField
    private let isHeader: Bool
    private var contentWidth: CGFloat = 420

    init(text: String, isHeader: Bool = false, tint: NSColor? = nil) {
        self.label = makeSelectableLabel(text)
        self.isHeader = isHeader
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 20))

        if isHeader, let tint {
            let stripe = NSView(frame: NSRect(x: 0, y: 4, width: 4, height: 12))
            stripe.wantsLayer = true
            stripe.layer?.backgroundColor = tint.cgColor
            stripe.layer?.cornerRadius = 2
            addSubview(stripe)
        }

        label.font = isHeader ? Self.headerFont : Self.normalFont
        label.textColor = isHeader ? (tint ?? .labelColor) : (tint ?? .secondaryLabelColor)
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: isHeader ? 10 : 0, y: 1, width: isHeader ? 410 : 420, height: 18)
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // Shrinks the row to its text so several rows can sit side by side.
    func fitToContent() {
        let textWidth = ceil(label.attributedStringValue.size().width) + 6
        contentWidth = textWidth + (isHeader ? 10 : 0)
        label.frame.size.width = textWidth
        frame.size.width = contentWidth
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: contentWidth, height: 20)
    }
}

private func makeSelectableLabel(_ text: String) -> NSTextField {
    let label = NSTextField(string: text)
    label.isEditable = false
    label.isSelectable = true
    label.isBordered = false
    label.drawsBackground = false
    label.focusRingType = .none
    return label
}

final class HoverSliderLineView: NSView {
    private let valueLabel: NSTextField
    private let onChange: (CGFloat) -> Void

    init(label: String, value: Double, minValue: Double, maxValue: Double, onChange: @escaping (CGFloat) -> Void) {
        self.onChange = onChange
        self.valueLabel = NSTextField(labelWithString: "\(Int(value))px")
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 20))

        let nameLabel = NSTextField(labelWithString: label)
        nameLabel.font = NSFont.systemFont(ofSize: 12)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.frame = NSRect(x: 0, y: 2, width: 40, height: 16)
        addSubview(nameLabel)

        let slider = NSSlider(value: value, minValue: minValue, maxValue: maxValue, target: self, action: #selector(sliderChanged(_:)))
        slider.isContinuous = true
        slider.frame = NSRect(x: 46, y: 2, width: 322, height: 16)
        addSubview(slider)

        valueLabel.font = NSFont.systemFont(ofSize: 12)
        valueLabel.frame = NSRect(x: 374, y: 2, width: 46, height: 16)
        addSubview(valueLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 420, height: 20)
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        let newValue = CGFloat(sender.doubleValue.rounded())
        valueLabel.stringValue = "\(Int(newValue))px"
        onChange(newValue)
    }
}

final class HoverTooltipPanel {
    static let shared = HoverTooltipPanel()
    private var panel: NSPanel?

    func show(text: String, near view: NSView) {
        guard let hostWindow = view.window else { return }
        hide()
        let content = (text == AgentMood.legendTooltip)
            ? makeMoodLegendView()
            : makePlainTextView(text)
        let size = content.frame.size
        let anchorInWindow = view.convert(view.bounds, to: nil)
        let anchorOnScreen = hostWindow.convertToScreen(anchorInWindow)
        let screenFrame = hostWindow.screen?.visibleFrame
            ?? NSScreen.screens.first(where: { $0.frame.contains(anchorOnScreen.origin) })?.visibleFrame
            ?? NSRect(x: anchorOnScreen.minX - 8, y: anchorOnScreen.minY - 8, width: size.width + 16, height: size.height + 16)
        let minX = screenFrame.minX + 8
        let maxX = max(minX, screenFrame.maxX - size.width - 8)
        let x = max(minX, min(anchorOnScreen.minX, maxX))
        let preferredY = anchorOnScreen.maxY + 6
        let y = max(screenFrame.minY + 8, min(preferredY, screenFrame.maxY - size.height - 8))
        let origin = NSPoint(x: x, y: y)
        let p = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        content.layer?.cornerRadius = 8
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor.separatorColor.cgColor
        p.contentView = content
        p.orderFrontRegardless()
        panel = p
    }

    private func makePlainTextView(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11.5)
        label.textColor = .labelColor
        label.preferredMaxLayoutWidth = 540
        let fitting = label.fittingSize
        let padX: CGFloat = 10
        let padY: CGFloat = 8
        let size = NSSize(width: ceil(fitting.width) + padX * 2, height: ceil(fitting.height) + padY * 2)
        let bg = NSView(frame: NSRect(origin: .zero, size: size))
        label.frame = NSRect(x: padX, y: padY, width: ceil(fitting.width), height: ceil(fitting.height))
        bg.addSubview(label)
        return bg
    }

    private func makeMoodLegendView() -> NSView {
        let padX: CGFloat = 12
        let padY: CGFloat = 10
        let rowGap: CGFloat = 4
        let iconGap: CGFloat = 8
        let spriteH: CGFloat = 20
        let rowH: CGFloat = spriteH + 4
        let moods = AgentMood.legendEntries.filter { !$0.isOverlay }
        let overlays = AgentMood.legendEntries.filter { $0.isOverlay }

        let header = NSTextField(labelWithString: "小人心情说明 / Avatar moods (8 states)")
        header.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        header.textColor = .labelColor
        header.sizeToFit()

        let overlayHeader = NSTextField(labelWithString: "叠加标记 / Overlays")
        overlayHeader.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        overlayHeader.textColor = .secondaryLabelColor
        overlayHeader.sizeToFit()

        let samplePreview = AgentSpritePreviewView(state: moods[0].state, spriteHeight: spriteH)
        let iconW = samplePreview.frame.width

        func makeTextLabel(_ text: String) -> NSTextField {
            let l = NSTextField(labelWithString: text)
            l.font = NSFont.systemFont(ofSize: 11.5)
            l.textColor = .labelColor
            l.sizeToFit()
            return l
        }

        let moodRows: [(AgentSpritePreviewView, NSTextField)] = moods.map { entry in
            (AgentSpritePreviewView(state: entry.state, spriteHeight: spriteH), makeTextLabel(entry.text))
        }
        let overlayRows: [(AgentSpritePreviewView, NSTextField)] = overlays.map { entry in
            (AgentSpritePreviewView(state: entry.state, spriteHeight: spriteH), makeTextLabel(entry.text))
        }

        let maxRowTextW = (moodRows + overlayRows).map { ceil($0.1.frame.width) }.max() ?? 0
        let contentW = max(ceil(header.frame.width), ceil(overlayHeader.frame.width), iconW + iconGap + maxRowTextW)
        let headerH = ceil(header.frame.height)
        let overlayHeaderH = ceil(overlayHeader.frame.height)
        let sepGap: CGFloat = 10
        let totalH = padY * 2
            + headerH + 6
            + CGFloat(moodRows.count) * rowH + CGFloat(max(moodRows.count - 1, 0)) * rowGap
            + sepGap + overlayHeaderH + 4
            + CGFloat(overlayRows.count) * rowH + CGFloat(max(overlayRows.count - 1, 0)) * rowGap

        let bg = NSView(frame: NSRect(x: 0, y: 0, width: contentW + padX * 2, height: totalH))
        var cursorY = totalH - padY - headerH
        header.frame.origin = NSPoint(x: padX, y: cursorY)
        bg.addSubview(header)
        cursorY -= 6

        for (idx, (icon, label)) in moodRows.enumerated() {
            cursorY -= rowH
            icon.frame.origin = NSPoint(x: padX, y: cursorY)
            label.frame.origin = NSPoint(x: padX + iconW + iconGap, y: cursorY + floor((rowH - label.frame.height) / 2))
            bg.addSubview(icon)
            bg.addSubview(label)
            if idx + 1 < moodRows.count { cursorY -= rowGap }
        }

        let sepY = cursorY - 5
        let sep = NSView(frame: NSRect(x: padX, y: sepY, width: contentW, height: 1))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
        bg.addSubview(sep)

        cursorY -= sepGap + overlayHeaderH
        overlayHeader.frame.origin = NSPoint(x: padX, y: cursorY)
        bg.addSubview(overlayHeader)
        cursorY -= 4

        for (idx, (icon, label)) in overlayRows.enumerated() {
            cursorY -= rowH
            icon.frame.origin = NSPoint(x: padX, y: cursorY)
            label.frame.origin = NSPoint(x: padX + iconW + iconGap, y: cursorY + floor((rowH - label.frame.height) / 2))
            bg.addSubview(icon)
            bg.addSubview(label)
            if idx + 1 < overlayRows.count { cursorY -= rowGap }
        }

        return bg
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

final class HoverButtonLineView: NSView {
    private let handler: () -> Void
    private let label: NSTextField
    private let textOffsetX: CGFloat
    private let hoverTipText: String?
    private var trackingAreaRef: NSTrackingArea?
    private var contentWidth: CGFloat = 420

    // Underlined so clickable rows read as links at a glance — color alone
    // doesn't distinguish them once a provider tint is applied to both
    // buttons and plain text rows.
    init(title: String, tint: NSColor? = nil, symbolName: String? = nil, toolTip: String? = nil, action handler: @escaping () -> Void) {
        self.handler = handler
        self.hoverTipText = toolTip
        let color = tint ?? .labelColor
        self.label = NSTextField(labelWithString: "")
        let hasSymbol = symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: title) } != nil
        self.textOffsetX = hasSymbol ? 18 : 0
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 20))
        if let symbolName,
           let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: title) {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            let imageView = NSImageView(frame: NSRect(x: 0, y: 3, width: 14, height: 14))
            imageView.image = baseImage.withSymbolConfiguration(config) ?? baseImage
            imageView.contentTintColor = color
            addSubview(imageView)
        }
        label.attributedStringValue = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: color,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: color.withAlphaComponent(0.55),
        ])
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: textOffsetX, y: 1, width: 420 - textOffsetX, height: 18)
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        if hoverTipText != nil {
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(area)
            trackingAreaRef = area
        }
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        if let hoverTipText { HoverTooltipPanel.shared.show(text: hoverTipText, near: self) }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverTipText != nil { HoverTooltipPanel.shared.hide() }
    }

    // Shrinks the row to its text so several rows can sit side by side.
    func fitToContent() {
        let textWidth = ceil(label.attributedStringValue.size().width) + 6
        contentWidth = textOffsetX + textWidth
        label.frame.size.width = textWidth
        frame.size.width = contentWidth
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: contentWidth, height: 20)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        HoverTooltipPanel.shared.hide()
        handler()
    }
}

final class HoverInfoBadgeView: NSView {
    private let contentWidth: CGFloat
    private let hoverTipText: String
    private var trackingAreaRef: NSTrackingArea?

    init(title: String, symbolName: String, toolTip: String) {
        self.hoverTipText = toolTip
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        let textWidth = ceil(label.attributedStringValue.size().width) + 4
        let offsetX: CGFloat = 17
        self.contentWidth = offsetX + textWidth
        super.init(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 20))
        if let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: title) {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
            let imageView = NSImageView(frame: NSRect(x: 0, y: 3, width: 14, height: 14))
            imageView.image = baseImage.withSymbolConfiguration(config) ?? baseImage
            imageView.contentTintColor = .secondaryLabelColor
            addSubview(imageView)
        }
        label.frame = NSRect(x: offsetX, y: 1, width: textWidth, height: 18)
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        HoverTooltipPanel.shared.show(text: hoverTipText, near: self)
    }

    override func mouseExited(with event: NSEvent) {
        HoverTooltipPanel.shared.hide()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: contentWidth, height: 20)
    }
}

// Weekly usage sparkline for the hover panel: a monotonic cumulative line
// (pace-colored, gray when idle), a headline exhaustion/reset countdown,
// idle "rest" bands, and red rings on hours a 5h window actually maxed out.
// All numeric derivation (cumulative sum, pace tiers, idle runs, exhaustion
// projection) happens here from raw hourly costs, not in build.js, so a
// stale JSON snapshot never freezes a stale "now" position on screen.
final class WeeklySparkView: NSView {
    // Just the chart + its caption now — the menu-style rows that used to
    // stack below it live in a sibling view to the left instead (see
    // .columns in UsageHoverViewController), so there's no
    // internal left/right split here anymore.
    static let contentWidth: CGFloat = 420
    // The weekly headline + sub-line sit above the chart (under the 5 hour
    // row), so everything below captionHeight is the chart and its legend.
    static let captionHeight: CGFloat = 38
    static let totalHeight: CGFloat = 142

    private let model: WeeklySparkModel
    private let headlineLabel = makeSelectableLabel("")
    private let subLabel = makeSelectableLabel("")

    init(model: WeeklySparkModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: Self.contentWidth, height: Self.totalHeight))
        installCaptionLabels()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    // Explicit, like HoverSeparatorView — a bare custom NSView with no
    // subviews has no natural size for NSStackView to infer, and relying on
    // the frame-translated-into-constraints behavior alone let the stack
    // size this row far too short, overlapping the rows that followed it.
    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.contentWidth, height: Self.totalHeight)
    }

    private struct CaptionText {
        let headline: String
        let headlineColor: NSColor
        let sub: String
    }

    private func installCaptionLabels() {
        let caption = makeCaptionText()

        headlineLabel.stringValue = caption.headline
        headlineLabel.font = NSFont.systemFont(ofSize: 12)
        headlineLabel.textColor = caption.headlineColor
        headlineLabel.lineBreakMode = .byTruncatingTail
        headlineLabel.frame = NSRect(x: 0, y: 0, width: Self.contentWidth, height: 20)
        addSubview(headlineLabel)

        subLabel.stringValue = caption.sub
        subLabel.font = .systemFont(ofSize: 9.5)
        subLabel.textColor = .secondaryLabelColor
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.frame = NSRect(x: 0, y: 20, width: Self.contentWidth, height: 16)
        addSubview(subLabel)
    }

    private func makeCaptionText() -> CaptionText {
        let flat = model.hourly.map { max(0, $0.cost) }
        let nowIdx = flat.count
        guard nowIdx > 0 else {
            return CaptionText(
                headline: "weekly - no usage recorded yet",
                headlineColor: model.tint,
                sub: ""
            )
        }

        let totalWeekHours = max((model.windowEndEpoch - model.windowStartEpoch) / 3600.0, 1)
        func hourOffset(_ epoch: Double) -> CGFloat { CGFloat((epoch - model.windowStartEpoch) / 3600.0) }
        var laCalendar = Calendar(identifier: .gregorian)
        laCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let observedTotal = flat.reduce(0, +)
        let nowHourOffset = min(CGFloat(totalWeekHours), hourOffset(model.nowEpoch))
        let hoursToReset = max(0, CGFloat(totalWeekHours) - nowHourOffset)

        let nightStartHour = 0
        let nightEndHour = 8
        func isNightHour(_ epoch: Double) -> Bool {
            let hod = laCalendar.component(.hour, from: Date(timeIntervalSince1970: epoch))
            return hod >= nightStartHour && hod < nightEndHour
        }

        var cum = [CGFloat](repeating: 0, count: nowIdx)
        if observedTotal > 0 {
            var running: Double = 0
            for i in 0..<nowIdx {
                running += flat[i]
                cum[i] = CGFloat(running / observedTotal * model.currentPct)
            }
        }

        var daytimeSum = 0.0
        var daytimeCount = 0
        for i in 0..<nowIdx where !isNightHour(model.hourly[i].epoch) {
            daytimeSum += flat[i]
            daytimeCount += 1
        }
        let overallAvgRate = observedTotal / Double(nowIdx)
        let daytimeRate = daytimeCount > 0 ? daytimeSum / Double(daytimeCount) : overallAvgRate
        let pctScale = observedTotal > 0 ? model.currentPct / observedTotal : 0

        var hoursToExhaustion: CGFloat = .infinity
        if pctScale > 0 {
            let remainingCapacity = Double(max(0, 1 - cum[nowIdx - 1]))
            var consumed = 0.0
            var step = 0
            let maxSteps = Int(ceil(totalWeekHours - Double(nowHourOffset))) + 1
            while consumed < remainingCapacity, step < maxSteps {
                let stepEpoch = model.nowEpoch + Double(step) * 3600
                let stepRate = isNightHour(stepEpoch) ? 0 : daytimeRate * pctScale
                if stepRate > 0, consumed + stepRate >= remainingCapacity {
                    let frac = (remainingCapacity - consumed) / stepRate
                    hoursToExhaustion = CGFloat(step) + CGFloat(frac)
                    break
                }
                consumed += stepRate
                step += 1
            }
        }

        func fmtDHM(_ hours: CGFloat) -> String {
            guard hours.isFinite, hours >= 0 else { return "—" }
            let totalMin = Int((hours * 60).rounded())
            let days = totalMin / (24 * 60)
            let remHours = (totalMin % (24 * 60)) / 60
            let mins = totalMin % 60
            if days > 0 { return "\(days)d \(remHours)h \(mins)m" }
            if remHours > 0 { return "\(remHours)h \(mins)m" }
            return "\(mins)m"
        }
        func fmtClock(_ epoch: Double) -> String {
            let formatter = DateFormatter()
            formatter.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MMM d, h:mm a"
            return formatter.string(from: Date(timeIntervalSince1970: epoch))
        }

        let exhaustsFirst = hoursToExhaustion < hoursToReset
        let usedPct = Int((model.currentPct * 100).rounded())
        let headline = exhaustsFirst
            ? "weekly - \(usedPct)% used — ⚠ exhausts in \(fmtDHM(hoursToExhaustion)) · reset in \(fmtDHM(hoursToReset))"
            : "weekly - \(usedPct)% used — ✓ reset in \(fmtDHM(hoursToReset))"
        let exhaustEpoch = model.nowEpoch + Double(hoursToExhaustion) * 3600
        let sub = exhaustsFirst
            ? "Projected limit reached: \(fmtClock(exhaustEpoch)) · Reset: \(fmtClock(model.windowEndEpoch))"
            : "Reset: \(fmtClock(model.windowEndEpoch)) · Projected to stay under the limit"
        return CaptionText(
            headline: headline,
            headlineColor: model.tint,
            sub: sub
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: Self.captionHeight)
        // Dynamic system colors throughout (not fixed dark/light values) — the
        // popover follows the OS appearance, so a hardcoded dark-chrome
        // palette would wash out under a light appearance.
        let idleColor = NSColor.secondaryLabelColor
        // Pace tiers are shades of the provider's own tint (Claude's orange,
        // Codex's blue) rather than a fixed orange ramp, so the curve reads
        // as "this provider's usage" instead of always looking like Claude.
        func shade(_ color: NSColor, by amount: CGFloat) -> NSColor {
            let rgb = color.usingColorSpace(.deviceRGB) ?? color
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            rgb.getRed(&r, green: &g, blue: &b, alpha: &a)
            if amount >= 0 {
                r += (1 - r) * amount; g += (1 - g) * amount; b += (1 - b) * amount
            } else {
                let d = 1 + amount
                r *= d; g *= d; b *= d
            }
            return NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
        }
        let rateStops: [NSColor] = [0.55, 0.25, -0.05, -0.35].map { shade(model.tint, by: $0) }
        let maxedColor = NSColor(calibratedRed: 0.878, green: 0.365, blue: 0.290, alpha: 1)
        let resetColor = NSColor(calibratedRed: 0.290, green: 0.616, blue: 1.0, alpha: 1)
        let restFill = NSColor(calibratedRed: 0.47, green: 0.55, blue: 0.667, alpha: 0.10)
        let restStroke = NSColor(calibratedRed: 0.47, green: 0.55, blue: 0.667, alpha: 0.4)

        let chartX0: CGFloat = 0
        let chartW = bounds.width

        let totalWeekHours = max((model.windowEndEpoch - model.windowStartEpoch) / 3600.0, 1)
        func hourOffset(_ epoch: Double) -> CGFloat { CGFloat((epoch - model.windowStartEpoch) / 3600.0) }
        func x(_ hours: CGFloat) -> CGFloat { chartX0 + max(0, min(chartW, (hours / CGFloat(totalWeekHours)) * chartW)) }
        var laCalendar = Calendar(identifier: .gregorian)
        laCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let weekdayFmt = DateFormatter()
        weekdayFmt.locale = Locale(identifier: "en_US_POSIX")
        weekdayFmt.timeZone = laCalendar.timeZone
        weekdayFmt.dateFormat = "EEE"
        let windowStartDate = Date(timeIntervalSince1970: model.windowStartEpoch)
        let windowEndDate = Date(timeIntervalSince1970: model.windowEndEpoch)
        let startOfWindowDay = laCalendar.startOfDay(for: windowStartDate)
        let nextMidnightAfterStart = laCalendar.date(byAdding: .day, value: 1, to: startOfWindowDay) ?? windowStartDate
        var calendarDayTicks: [(epoch: Double, labelDate: Date)] = [(model.windowStartEpoch, windowStartDate)]
        var tickDate = nextMidnightAfterStart
        while tickDate < windowEndDate {
            calendarDayTicks.append((tickDate.timeIntervalSince1970, tickDate))
            guard let next = laCalendar.date(byAdding: .day, value: 1, to: tickDate) else { break }
            tickDate = next
        }

        // ---- Layout ----
        let chartPadTop: CGFloat = 3
        let chartH: CGFloat = 52
        let lineTopY = chartPadTop
        let lineBottomY = lineTopY + chartH
        func y(_ pct: CGFloat) -> CGFloat { lineTopY + (1 - max(0, min(1, pct))) * chartH }
        let stripY = lineBottomY + 4
        let stripH: CGFloat = 9
        let axisBaselineY = stripY + stripH + 4 + 8

        // ---- Headline: whichever finishes first, exhaustion or reset ----
        let flat = model.hourly.map { max(0, $0.cost) }
        let hourOffsets = model.hourly.map { hourOffset($0.epoch) }
        let nowIdx = flat.count
        let observedTotal = flat.reduce(0, +)

        var cum = [CGFloat](repeating: 0, count: nowIdx)
        if nowIdx > 0 {
            var running: Double = 0
            for i in 0..<nowIdx {
                running += flat[i]
                cum[i] = observedTotal > 0 ? CGFloat(running / observedTotal * model.currentPct) : 0
            }
        }

        let nowHourOffset = min(CGFloat(totalWeekHours), hourOffset(model.nowEpoch))

        // ---- Night-hours assumption: 12am–8am LA is always treated as no
        // usage, rather than inferred from the window's own history — a
        // fixed, predictable rule beats trying to detect a day/night rhythm
        // from a partial week of data (which is noisy right after a reset).
        let nightStartHour = 0
        let nightEndHour = 8 // exclusive
        func isNightHour(_ epoch: Double) -> Bool {
            let hod = laCalendar.component(.hour, from: Date(timeIntervalSince1970: epoch))
            return hod >= nightStartHour && hod < nightEndHour
        }
        let overallAvgRate = nowIdx > 0 ? observedTotal / Double(nowIdx) : 0
        // Daytime pace comes only from observed daytime hours, so real
        // overnight zeros don't drag the rate down and get double-counted
        // once the projection already zeroes out every future night on its
        // own.
        var daytimeSum = 0.0
        var daytimeCount = 0
        for i in 0..<nowIdx where !isNightHour(model.hourly[i].epoch) {
            daytimeSum += flat[i]
            daytimeCount += 1
        }
        let daytimeRate = daytimeCount > 0 ? daytimeSum / Double(daytimeCount) : overallAvgRate
        let pctScale = observedTotal > 0 ? model.currentPct / observedTotal : 0

        // Traced alongside hoursToExhaustion so the projection line drawn
        // later can follow the same night-flat / day-sloped shape instead
        // of a single straight line to the ceiling — (hours from now,
        // cumulative pct consumed since now) at every hour boundary.
        var projectionSteps: [(hours: Double, consumed: Double)] = [(0, 0)]
        if nowIdx > 0, pctScale > 0 {
            let remainingCapacity = Double(max(0, 1 - cum[nowIdx - 1]))
            var consumed = 0.0
            var step = 0
            let maxSteps = Int(ceil(totalWeekHours - Double(nowHourOffset))) + 1
            while consumed < remainingCapacity, step < maxSteps {
                let stepEpoch = model.nowEpoch + Double(step) * 3600
                let stepRate = isNightHour(stepEpoch) ? 0 : daytimeRate * pctScale
                if stepRate > 0, consumed + stepRate >= remainingCapacity {
                    let frac = (remainingCapacity - consumed) / stepRate
                    projectionSteps.append((Double(step) + frac, remainingCapacity))
                    break
                }
                consumed += stepRate
                step += 1
                projectionSteps.append((Double(step), consumed))
            }
        }

        // The caption lives above the chart (see installCaptionLabels); only
        // the legend sits below the axis labels.
        let legendY = axisBaselineY + 8

        guard nowIdx > 0 else {
            return
        }

        // ---- Day gridlines (orientation only — never the source of the countdown) ----
        let gridColor = NSColor.separatorColor.withAlphaComponent(0.6)
        for tick in calendarDayTicks {
            let gx = x(hourOffset(tick.epoch))
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: gx, y: lineTopY))
            grid.line(to: NSPoint(x: gx, y: stripY + stripH))
            grid.lineWidth = 1
            gridColor.setStroke()
            grid.stroke()
        }
        let ceilingLine = NSBezierPath()
        ceilingLine.move(to: NSPoint(x: chartX0, y: y(1)))
        ceilingLine.line(to: NSPoint(x: chartX0 + chartW, y: y(1)))
        ceilingLine.lineWidth = 1
        setDashed(ceilingLine, [2, 2])
        NSColor.separatorColor.setStroke()
        ceilingLine.stroke()

        // ---- Idle-run rest bands (>=4 consecutive zero-cost hours) ----
        var runStart: Int? = nil
        var restRuns: [(Int, Int)] = []
        for i in 0..<nowIdx {
            if flat[i] <= 0 {
                if runStart == nil { runStart = i }
            } else if let s = runStart {
                if i - s >= 4 { restRuns.append((s, i)) }
                runStart = nil
            }
        }
        if let s = runStart, nowIdx - s >= 4 { restRuns.append((s, nowIdx)) }
        for (s, e) in restRuns {
            let bx = x(hourOffsets[s])
            let bw = x(e < nowIdx ? hourOffsets[e] : CGFloat(totalWeekHours)) - bx
            let band = NSBezierPath(roundedRect: NSRect(x: bx, y: stripY - 0.5, width: bw, height: stripH + 1), xRadius: 2.5, yRadius: 2.5)
            restFill.setFill()
            NSBezierPath(rect: NSRect(x: bx, y: lineTopY, width: bw, height: stripY + stripH - lineTopY)).fill()
            restStroke.setStroke()
            band.lineWidth = 0.8
            band.stroke()
        }

        // ---- Future night bands: same visualization as the observed
        // idle-run bands above, drawn for every 12am–8am LA stretch in the
        // projection region — the fixed night-hours assumption above,
        // rather than anything inferred from data. Dashed stroke marks
        // these as projected rather than observed.
        var futureRestRuns: [(CGFloat, CGFloat)] = []
        var runStartOffset: CGFloat? = nil
        let totalFutureHours = max(Int(ceil(totalWeekHours - Double(nowHourOffset))), 0)
        for step in 0...totalFutureHours {
            let stepEpoch = model.nowEpoch + Double(step) * 3600
            let offset = min(CGFloat(totalWeekHours), hourOffset(stepEpoch))
            if isNightHour(stepEpoch) {
                if runStartOffset == nil { runStartOffset = offset }
            } else if let s = runStartOffset {
                futureRestRuns.append((s, offset))
                runStartOffset = nil
            }
            if offset >= CGFloat(totalWeekHours) { break }
        }
        if let s = runStartOffset {
            futureRestRuns.append((s, CGFloat(totalWeekHours)))
        }
        for (s, e) in futureRestRuns {
            let bx = x(s)
            let bw = x(e) - bx
            let band = NSBezierPath(roundedRect: NSRect(x: bx, y: stripY - 0.5, width: bw, height: stripH + 1), xRadius: 2.5, yRadius: 2.5)
            restFill.setFill()
            NSBezierPath(rect: NSRect(x: bx, y: lineTopY, width: bw, height: stripY + stripH - lineTopY)).fill()
            restStroke.setStroke()
            band.lineWidth = 0.8
            setDashed(band, [3, 2])
            band.stroke()
        }

        // ---- Cumulative line: colored runs by pace, gray when idle ----
        var points: [NSPoint] = [NSPoint(x: chartX0, y: y(0))]
        for i in 0..<nowIdx { points.append(NSPoint(x: x(hourOffsets[i]), y: y(cum[i]))) }
        let maxRate = max(flat.max() ?? 0, 0.0001)
        func rateColor(_ v: Double) -> NSColor {
            if v <= 0 { return idleColor }
            let r = v / maxRate
            let idx = min(rateStops.count - 1, Int(r * Double(rateStops.count)))
            return rateStops[idx]
        }

        // Area fill under the full cumulative shape.
        let area = NSBezierPath()
        area.move(to: NSPoint(x: chartX0, y: y(0)))
        for p in points.dropFirst() { area.line(to: p) }
        area.line(to: NSPoint(x: points.last!.x, y: y(0)))
        area.close()
        model.tint.withAlphaComponent(0.14).setFill()
        area.fill()

        var runD = NSBezierPath()
        runD.move(to: points[0])
        var runColor = rateColor(flat[0])
        func flushRun() {
            runD.lineWidth = 1.7
            runD.lineCapStyle = .round
            runD.lineJoinStyle = .round
            runColor.setStroke()
            runD.stroke()
        }
        for k in 1..<points.count {
            let color = rateColor(flat[k - 1])
            if !color.isEqual(runColor) {
                runD.line(to: points[k - 1])
                flushRun()
                runD = NSBezierPath()
                runD.move(to: points[k - 1])
                runColor = color
            }
            runD.line(to: points[k])
        }
        flushRun()

        // ---- Maxed-window markers: red ring on the line + red tick on the strip ----
        for (i, offset) in hourOffsets.enumerated() where model.maxedEpochs.contains(model.hourly[i].epoch) {
            let mx = x(offset), my = y(cum[i])
            let ring = NSBezierPath(ovalIn: NSRect(x: mx - 4, y: my - 4, width: 8, height: 8))
            ring.lineWidth = 1.3
            maxedColor.setStroke()
            ring.stroke()
            maxedColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: mx - 1.6, y: my - 1.6, width: 3.2, height: 3.2)).fill()
            NSBezierPath(rect: NSRect(x: mx - 0.6, y: stripY - 1, width: 1.2, height: stripH + 2)).fill()
        }

        // ---- Activity strip: one cell per elapsed hour, lit when active ----
        NSColor.separatorColor.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: NSRect(x: chartX0, y: stripY, width: x(hourOffsets.last ?? 0) - chartX0, height: stripH), xRadius: 2, yRadius: 2).fill()
        let cellW = max(chartW / CGFloat(totalWeekHours) - 0.4, 0.6)
        for i in 0..<nowIdx where flat[i] > 0 {
            let cx = x(hourOffsets[i])
            model.tint.withAlphaComponent(min(0.4 + CGFloat(flat[i]) / 20, 1)).setFill()
            NSBezierPath(rect: NSRect(x: cx, y: stripY + 1.5, width: cellW, height: stripH - 3)).fill()
        }

        // ---- Projection: night-flat / day-sloped staircase, to the ceiling
        // if exhaustion is projected before reset, otherwise out to reset
        // itself — projectionSteps already traces that far either way, so
        // this only needs to gate on there being a trace at all (not on
        // hoursToExhaustion specifically, which stays infinite whenever the
        // pace wouldn't exhaust the window before it resets).
        let nowX = x(nowHourOffset)
        let nowY = y(cum[nowIdx - 1])
        if projectionSteps.count > 1 {
            let proj = NSBezierPath()
            for (i, step) in projectionSteps.enumerated() {
                let px = min(x(nowHourOffset + CGFloat(step.hours)), chartX0 + chartW - 1)
                let py = y(cum[nowIdx - 1] + CGFloat(step.consumed))
                if i == 0 { proj.move(to: NSPoint(x: px, y: py)) } else { proj.line(to: NSPoint(x: px, y: py)) }
            }
            proj.lineWidth = 1.3
            proj.lineCapStyle = .round
            proj.lineJoinStyle = .round
            setDashed(proj, [2.5, 2.5])
            rateStops[2].withAlphaComponent(0.6).setStroke()
            proj.stroke()
        }

        model.tint.setFill()
        NSBezierPath(ovalIn: NSRect(x: nowX - 2.6, y: nowY - 2.6, width: 5.2, height: 5.2)).fill()

        // ---- Reset marker: real epoch, independent of the day gridlines ----
        let resetLine = NSBezierPath()
        resetLine.move(to: NSPoint(x: chartX0 + chartW - 0.5, y: lineTopY))
        resetLine.line(to: NSPoint(x: chartX0 + chartW - 0.5, y: stripY + stripH))
        resetLine.lineWidth = 1.5
        resetColor.setStroke()
        resetLine.stroke()

        // ---- Day-of-week labels along the axis ----
        let nowDate = Date(timeIntervalSince1970: model.nowEpoch)
        for tick in calendarDayTicks {
            let label = weekdayFmt.string(from: tick.labelDate)
            let isToday = laCalendar.isDate(tick.labelDate, inSameDayAs: nowDate)
            drawText(label, x: x(hourOffset(tick.epoch)) + 2, y: axisBaselineY - 8, width: 40, font: .systemFont(ofSize: 8.5), color: isToday ? model.tint : .tertiaryLabelColor)
        }

        // ---- Mini legend: last line of the caption block under the graph ----
        drawText(
            "● pace    ● no usage    ○ 5h maxed    ▮ reset",
            x: chartX0, y: legendY, width: chartW,
            font: .systemFont(ofSize: 8.5), color: .tertiaryLabelColor
        )
    }

    private func setDashed(_ path: NSBezierPath, _ pattern: [CGFloat]) {
        path.setLineDash(pattern, count: pattern.count, phase: 0)
    }

    private func drawText(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat? = nil, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        NSAttributedString(string: text, attributes: attrs).draw(in: NSRect(x: x, y: y, width: width, height: height ?? (font.pointSize + 4)))
    }
}

final class HoverTrackingView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    // The popover's own material is translucent, so text washes out over a
    // dark window behind it. An opaque fill (white in light appearance,
    // dark gray in dark appearance) keeps the dynamic text colors readable.
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        let trackingArea = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(trackingArea)
        trackingAreaRef = trackingArea
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }
}

final class UsageHoverViewController: NSViewController {
    private static let popoverWidth: CGFloat = 900
    private static let edgeInset: CGFloat = 12

    private static func verticalStack(_ rows: [HoverRow], fitToContent: Bool) -> NSStackView {
        let views = rows.map { makeRowView($0) }
        if fitToContent {
            for view in views {
                (view as? HoverTextLineView)?.fitToContent()
                (view as? HoverButtonLineView)?.fitToContent()
            }
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    private static func makeRowView(_ row: HoverRow) -> NSView {
        switch row {
        case .header(let text, let tint):
            return HoverTextLineView(text: text, isHeader: true, tint: tint)
        case .text(let text, let tint):
            return HoverTextLineView(text: text, tint: tint)
        case .button(let title, let tint, let action):
            return HoverButtonLineView(title: title, tint: tint, action: action)
        case .iconButton(let title, let symbolName, let tint, let toolTip, let action):
            return HoverButtonLineView(title: title, tint: tint, symbolName: symbolName, toolTip: toolTip, action: action)
        case .infoBadge(let title, let symbolName, let toolTip):
            return HoverInfoBadgeView(title: title, symbolName: symbolName, toolTip: toolTip)
        case .metric(let row):
            return HoverMetricLineView(row: row)
        case .slider(let label, let value, let minValue, let maxValue, let onChange):
            return HoverSliderLineView(label: label, value: value, minValue: minValue, maxValue: maxValue, onChange: onChange)
        case .weeklySpark(let model):
            return WeeklySparkView(model: model)
        case .deepseekSpark(let model):
            return DeepSeekSparkView(model: model)
        case .line(let items):
            let views = items.map { makeRowView($0) }
            for view in views {
                (view as? HoverTextLineView)?.fitToContent()
                (view as? HoverButtonLineView)?.fitToContent()
            }
            let line = NSStackView(views: views)
            line.orientation = .horizontal
            line.alignment = .centerY
            line.spacing = 18
            return line
        case .columns(let left, let right):
            // The right column is fit to its content so the headline row
            // above the chart never forces the column wider than the chart.
            let columns = NSStackView(views: [
                verticalStack(left, fitToContent: false),
                verticalStack(right, fitToContent: true),
            ])
            columns.orientation = .horizontal
            columns.alignment = .top
            columns.spacing = 24
            return columns
        case .separator:
            return HoverSeparatorView(frame: NSRect(x: 0, y: 0, width: popoverWidth - 2 * edgeInset, height: 1))
        }
    }

    init(rows: [HoverRow], onMouseEntered: @escaping () -> Void, onMouseExited: @escaping () -> Void) {
        super.init(nibName: nil, bundle: nil)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: Self.edgeInset, bottom: 10, right: Self.edgeInset)

        for row in rows {
            stack.addArrangedSubview(Self.makeRowView(row))
        }

        // A flat per-row height estimate was fine while every row was a
        // plain ~24pt text/metric line, but it silently mis-sizes the moment
        // one row (like weeklySpark) has a real, very different height —
        // NSStackView then redistributes the gap unevenly across rows
        // (empty space in one, clipped overlap in another). Ask the stack
        // for its own true fitting size instead of estimating.
        stack.layoutSubtreeIfNeeded()
        let fittingHeight = stack.fittingSize.height
        let height = max(38, Int(fittingHeight.rounded(.up)))
        let popoverWidth = Self.popoverWidth
        let container = HoverTrackingView(frame: NSRect(x: 0, y: 0, width: popoverWidth, height: CGFloat(height)))
        container.wantsLayer = true
        container.onMouseEntered = onMouseEntered
        container.onMouseExited = onMouseExited
        stack.frame = NSRect(x: 0, y: 0, width: popoverWidth, height: CGFloat(height))
        container.addSubview(stack)
        view = container
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var barView: CombinedBarView!
    private var avatarAnimTimer: Timer?
    private var controllers: [ProviderStatusController] = []
    private var menuModel: NSMenu?
    private var refreshTimer: Timer?
    private var barRedrawTimer: Timer?
    private var alertFlashTimer: Timer?
    private var hoverPopover: NSPopover?
    private var hoverHideWorkItem: DispatchWorkItem?
    private var hoverMousePollTimer: Timer?
    private var hoverKeyMonitor: Any?
    private let buildQueue = DispatchQueue(label: "agentic-tool-usage-tracker.menubar-build")
    private let antigravityBuildQueue = DispatchQueue(label: "agentic-tool-usage-tracker.menubar-antigravity-build")
    private var claudeBuildInFlight = false
    private var codexBuildInFlight = false
    private var antigravityBuildInFlight = false
    private var deepseekBuildInFlight = false
    private var deepseekController: DeepSeekBalanceController?
    // Drives the hover panel's "Refresh" row label/tint. Separate from
    // claudeBuildInFlight/codexBuildInFlight because those only flip true
    // once a background build actually starts — a click needs to read back
    // instantly, before that.
    private var hoverRefreshInFlight = false
    private var hoverRefreshResetWorkItem: DispatchWorkItem?
    private var activeModelNotificationKeys = Set<String>()
    private var autoFitShrinkStep = 0
    private var lastAutoFitRestoreAttempt: Date = .distantPast
    private var hasResetStatusPositionForLayout = false
    private var autoFitWorkItem: DispatchWorkItem?
    private var statusWindowOcclusionObserver: NSObjectProtocol?
    private var screenParamsObserver: NSObjectProtocol?

    private var avatarMode: Bool {
        get { UserDefaults.standard.object(forKey: "avatarMode") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "avatarMode") }
    }

    private var showFaces: Bool {
        get { UserDefaults.standard.object(forKey: "showFaces") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "showFaces") }
    }

    private static let avatarKinds: [AgentKind] = [.claude, .codex, .antigravity, .deepseek]

    private var barItemWidth: CGFloat {
        get {
            let stored = UserDefaults.standard.double(forKey: "barItemWidth")
            return stored > 0 ? CGFloat(stored) : 60
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: "barItemWidth") }
    }

    private static let repoRootURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let claudeDataURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".claude/claude-tracker-menubar.json")
    private static let claudeRateLimitCacheURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".claude/statusline-rate-limits.json")
    private static let codexDataURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".codex/codex-tracker-menubar.json")
    private static let antigravityDataURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".gemini/antigravity-cli/antigravity-tracker-menubar.json")
    private static let claudeBuildScriptURL = repoRootURL.appendingPathComponent("claude/scripts/build.js")
    private static let codexBuildScriptURL = repoRootURL.appendingPathComponent("codex/scripts/build.js")
    private static let antigravityBuildScriptURL = repoRootURL.appendingPathComponent("antigravity/scripts/build.js")
    private static let claudeCreditsURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".claude/claude-credits.json")
    private static let deepseekDataURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".deepseek/deepseek-tracker-menubar.json")
    private static let deepseekBuildScriptURL = repoRootURL.appendingPathComponent("deepseek/scripts/build.js")
    private static let debugScriptURL = repoRootURL.appendingPathComponent("debug/run_debug.sh")
    private static let debugStatusURL = repoRootURL.appendingPathComponent("debug/status.json")
    private var debugInFlight = false
    private var lastDebugStatus: DebugStatus?
    private static let nodePathCandidates = [
        "/opt/homebrew/bin/node",
        "/usr/local/bin/node",
    ]

    func applicationWillTerminate(_ notification: Notification) {
        stopHoverMousePolling()
        autoFitWorkItem?.cancel()
        if let obs = statusWindowOcclusionObserver {
            NotificationCenter.default.removeObserver(obs)
            statusWindowOcclusionObserver = nil
        }
        if let obs = screenParamsObserver {
            NotificationCenter.default.removeObserver(obs)
            screenParamsObserver = nil
        }
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controllers = [
            ProviderStatusController(
                dataURL: Self.claudeDataURL,
                weeklyResetCacheURL: Self.claudeRateLimitCacheURL,
                openTitle: "Dashboard",
                sectionTitle: "Claude",
                fallbackBuildCommand: "npm run build:claude",
                theme: ProviderTheme(
                    tint: NSColor(calibratedRed: 0.78, green: 0.32, blue: 0.08, alpha: 0.82)
                ),
                usagePageURL: URL(string: "https://claude.ai/settings/usage"),
                creditsURL: Self.claudeCreditsURL,
                resetsKey: "claude",
                resetsURL: Self.claudeCreditsURL
            ),
            ProviderStatusController(
                dataURL: Self.codexDataURL,
                openTitle: "Dashboard",
                sectionTitle: "Codex",
                fallbackBuildCommand: "npm run build:codex",
                theme: ProviderTheme(
                    tint: NSColor.systemBlue.withAlphaComponent(0.72)
                ),
                usagePageURL: URL(string: "https://chatgpt.com/settings/usage?tab=overview"),
                apiCreditURL: URL(string: "https://platform.openai.com/home"),
                resetsKey: "codex",
                resetsURL: Self.claudeCreditsURL
            ),
            ProviderStatusController(
                dataURL: Self.antigravityDataURL,
                openTitle: "Dashboard",
                sectionTitle: "Antigravity",
                fallbackBuildCommand: "npm run build:antigravity",
                theme: ProviderTheme(
                    tint: NSColor(calibratedRed: 0.486, green: 0.302, blue: 0.980, alpha: 0.90),
                    borderColors: [
                        NSColor(calibratedRed: 0.259, green: 0.522, blue: 0.957, alpha: 1.0), // Google Blue (top-left)
                        NSColor(calibratedRed: 0.204, green: 0.659, blue: 0.325, alpha: 1.0), // Google Green (top-right)
                        NSColor(calibratedRed: 0.984, green: 0.737, blue: 0.020, alpha: 1.0), // Google Yellow (bottom-right)
                        NSColor(calibratedRed: 0.918, green: 0.263, blue: 0.208, alpha: 1.0), // Google Red (bottom-left)
                    ]
                ),
                usagePageURL: URL(string: "https://antigravity.google.com/remote?settingsOpen=true&settingsScreen=General"),
                usagePageNote: "Usage page: open link, then click Models in the menu"
            )
        ]

        deepseekController = DeepSeekBalanceController(
            dataURL: Self.deepseekDataURL,
            claudeUsedPct: { [weak self] in self?.controllers.first?.currentWindowUsedPct() },
            codexUsedPct: { [weak self] in self?.controllers.dropFirst().first?.currentWindowUsedPct() }
        )

        buildMenu()
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleScreenParametersChanged()
        }
        refreshAll()
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refreshAll()
        }
        barRedrawTimer?.invalidate()
        barRedrawTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.barView.needsDisplay = true
        }
        alertFlashTimer?.invalidate()
        alertFlashTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
            self?.tickAlertFlash()
        }
        avatarAnimTimer?.invalidate()
        avatarAnimTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.avatarMode else { return }
            self.barView.avatarFrame += 1
            self.barView.needsDisplay = true
        }
    }

    private func buildMenu() {
        if let existingStatusItem = statusItem {
            NSStatusBar.system.removeStatusItem(existingStatusItem)
            statusItem = nil
        }

        let barW: CGFloat = barItemWidth
        statusItem = NSStatusBar.system.statusItem(withLength: barW + 4)

        if let btn = statusItem.button {
            btn.title = ""
            let barH = max(btn.bounds.height, NSStatusBar.system.thickness)
            barView = CombinedBarView(frame: NSRect(x: 2, y: 0, width: barW, height: barH))
            barView.autoresizingMask = .height
            barView.drawsDeepSeekClock = true
            barView.onMouseEntered = { [weak self] in self?.showUsageHover() }
            barView.onMouseExited = { [weak self] in self?.scheduleHideUsageHover() }
            btn.addSubview(barView)
        }
        applyDisplayMode()
        observeStatusWindowOcclusion()
        scheduleAutoFitCheck(delay: 0.6)

        let menu = NSMenu()
        for controller in controllers {
            controller.install(into: menu, target: self)
        }
        deepseekController?.install(into: menu, target: self)

        let versionItem = NSMenuItem(title: "Version: \(AppVersion.current)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)

        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "Refresh", action: #selector(refreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let restartItem = NSMenuItem(title: "Restart", action: #selector(restartApp), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        menu.addItem(makeWidthSliderItem())

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        // Keep the NSMenu only as a state model for the hover panel; the click dropdown is replaced by mouseover.
        menuModel = menu
    }

    private func makeWidthSliderItem() -> NSMenuItem {
        let item = NSMenuItem()
        item.isEnabled = true
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        let label = NSTextField(labelWithString: "Width")
        label.frame = NSRect(x: 14, y: 7, width: 40, height: 16)
        label.font = NSFont.systemFont(ofSize: 12)
        container.addSubview(label)
        let slider = NSSlider(value: Double(barItemWidth), minValue: 10, maxValue: 120, target: self, action: #selector(widthSliderChanged(_:)))
        slider.frame = NSRect(x: 58, y: 7, width: 126, height: 16)
        slider.isContinuous = true
        container.addSubview(slider)
        let valueLabel = NSTextField(labelWithString: "\(Int(barItemWidth))px")
        valueLabel.frame = NSRect(x: 188, y: 7, width: 38, height: 16)
        valueLabel.font = NSFont.systemFont(ofSize: 12)
        valueLabel.tag = 1001
        container.addSubview(valueLabel)
        item.view = container
        return item
    }

    @objc private func widthSliderChanged(_ sender: NSSlider) {
        let newWidth = CGFloat(sender.doubleValue.rounded())
        if let valueLabel = sender.superview?.viewWithTag(1001) as? NSTextField {
            valueLabel.stringValue = "\(Int(newWidth))px"
        }
        applyBarWidth(newWidth)
    }

    private func applyBarWidth(_ newWidth: CGFloat) {
        barItemWidth = newWidth
        autoFitShrinkStep = 0
        hasResetStatusPositionForLayout = false
        applyDisplayMode()
        scheduleAutoFitCheck(delay: 0.6)
    }

    /// Avatar cards have a fixed width; the Width slider (shown only in bars-only mode) sizes the strip there.
    private func applyDisplayMode() {
        let effectiveStep = hasWideExternalDisplay() ? 0 : autoFitShrinkStep
        let plan = MenuBarFitPlanner.plan(
            preferredBarWidth: barItemWidth,
            avatarMode: avatarMode,
            shrinkStep: effectiveStep
        )
        let barH = max(statusItem.button?.bounds.height ?? 0, NSStatusBar.system.thickness)
        let width: CGFloat = avatarMode
            ? CombinedBarView.avatarStripWidth(
                providerCount: controllers.count,
                hasDeepSeekClock: barView.drawsDeepSeekClock,
                height: barH,
                scale: plan.avatarScale,
                showFaces: showFaces
            )
            : plan.barWidth
        barView.avatarScale = plan.avatarScale
        barView.showFaces = showFaces
        barView.frame = NSRect(x: 2, y: 0, width: width, height: barH)
        barView.avatars = avatarMode ? avatarAgents() : []
        barView.needsDisplay = true
        statusItem.length = width + 4
    }

    private func toggleFaces() {
        showFaces.toggle()
        autoFitShrinkStep = 0
        hasResetStatusPositionForLayout = false
        applyDisplayMode()
        scheduleAutoFitCheck(delay: 0.6)
    }

    private func toggleDisplayMode() {
        avatarMode.toggle()
        autoFitShrinkStep = 0
        hasResetStatusPositionForLayout = false
        applyDisplayMode()
        refreshFromDataFiles()
        scheduleAutoFitCheck(delay: 0.6)
    }

    private func handleScreenParametersChanged() {
        autoFitShrinkStep = 0
        hasResetStatusPositionForLayout = false
        applyDisplayMode()
        scheduleAutoFitCheck(delay: 0.6)
    }

    private func observeStatusWindowOcclusion() {
        if let obs = statusWindowOcclusionObserver {
            NotificationCenter.default.removeObserver(obs)
            statusWindowOcclusionObserver = nil
        }
        guard let window = statusItem?.button?.window else { return }
        statusWindowOcclusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if !self.hasWideExternalDisplay(), self.isStatusItemClipped() {
                if self.hasVisibleMenuBar() {
                    self.scheduleAutoFitCheck(delay: 0.7)
                }
            } else {
                self.autoFitWorkItem?.cancel()
                self.restoreAutoFitIfRoom()
            }
        }
    }

    private func restoreAutoFitIfRoom() {
        guard autoFitShrinkStep > 0, !hasWideExternalDisplay() else { return }
        guard Date().timeIntervalSince(lastAutoFitRestoreAttempt) >= 15 else { return }
        guard hasVisibleMenuBar(), !isStatusItemClipped() else { return }
        guard let window = statusItem?.button?.window, let screen = window.screen else { return }
        let barH = max(statusItem.button?.bounds.height ?? 0, NSStatusBar.system.thickness)
        let fullPlan = MenuBarFitPlanner.plan(preferredBarWidth: barItemWidth, avatarMode: avatarMode, shrinkStep: 0)
        let fullWidth: CGFloat = avatarMode
            ? CombinedBarView.avatarStripWidth(
                providerCount: controllers.count,
                hasDeepSeekClock: barView.drawsDeepSeekClock,
                height: barH,
                scale: fullPlan.avatarScale,
                showFaces: showFaces
            )
            : fullPlan.barWidth
        let extraNeeded = max(0, (fullWidth + 4) - window.frame.width)
        let leftLimit = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
        guard window.frame.minX - leftLimit >= extraNeeded + 20 else { return }
        lastAutoFitRestoreAttempt = Date()
        autoFitShrinkStep = 0
        applyDisplayMode()
        scheduleAutoFitCheck(delay: 0.6)
    }

    private func hasWideExternalDisplay() -> Bool {
        NSScreen.screens.contains { screen in
            let hasNotch = screen.safeAreaInsets.top > 0 || (screen.auxiliaryTopRightArea?.width ?? 0) > 0
            guard !hasNotch, screen.frame.width >= 1280 else { return false }
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                if CGDisplayIsBuiltin(CGDirectDisplayID(num.uint32Value)) != 0 { return false }
            }
            return true
        }
    }

    private func hasVisibleMenuBar() -> Bool {
        NSScreen.screens.contains { $0.frame.maxY - $0.visibleFrame.maxY >= 18 }
    }

    private func isStatusItemClipped() -> Bool {
        guard let button = statusItem?.button, let window = button.window else { return true }
        if !window.isVisible { return true }
        if !window.occlusionState.contains(.visible) { return true }
        if window.frame.width <= 1 { return true }
        guard let screen = window.screen else { return true }
        if let rightArea = screen.auxiliaryTopRightArea, rightArea.width > 0, window.frame.minX < rightArea.minX - 1 {
            return true
        }
        if window.frame.minX < screen.frame.minX - 1 || window.frame.maxX > screen.frame.maxX + 1 {
            return true
        }
        return false
    }

    private func scheduleAutoFitCheck(delay: TimeInterval) {
        autoFitWorkItem?.cancel()
        guard !hasWideExternalDisplay() else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.runAutoFitCheck()
        }
        autoFitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func clearSavedStatusItemPositions() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("NSStatusItem Preferred Position") {
            defaults.removeObject(forKey: key)
        }
    }

    private func runAutoFitCheck() {
        if hasWideExternalDisplay() {
            if autoFitShrinkStep != 0 {
                autoFitShrinkStep = 0
                applyDisplayMode()
            }
            return
        }
        guard hasVisibleMenuBar() else { return }
        guard isStatusItemClipped() else { return }
        if autoFitShrinkStep < MenuBarFitPlanner.maxShrinkStep {
            autoFitShrinkStep += 1
            let plan = MenuBarFitPlanner.plan(
                preferredBarWidth: barItemWidth,
                avatarMode: avatarMode,
                shrinkStep: autoFitShrinkStep
            )
            fputs("[menubar] auto-fit step \(autoFitShrinkStep): barWidth=\(Int(plan.barWidth)) avatarScale=\(String(format: "%.2f", plan.avatarScale))\n", stderr)
            applyDisplayMode()
            scheduleAutoFitCheck(delay: 0.45)
        } else if !hasResetStatusPositionForLayout {
            fputs("[menubar] auto-fit resetting stale NSStatusItem preferred position\n", stderr)
            clearSavedStatusItemPositions()
            hasResetStatusPositionForLayout = true
            autoFitShrinkStep = 0
            buildMenu()
            refreshFromDataFiles()
        }
    }

    private func avatarAgents() -> [AgentAvatar] {
        let now = Date().timeIntervalSince1970
        var inputs = controllers.map { $0.avatarMoodInput(now: now) }
        if let deepseekController { inputs.append(deepseekController.avatarMoodInput(now: now)) }
        return zip(Self.avatarKinds, inputs).map { kind, input in
            AgentAvatar(kind: kind, state: AgentMoodClassifier.classify(input))
        }
    }

    private func refreshAll(forceAntigravityUsage: Bool = false) {
        refreshFromDataFiles()
        refreshClaudeMenubarData()
        refreshCodexMenubarData()
        refreshAntigravityMenubarData(forceUsage: forceAntigravityUsage)
        refreshDeepseekMenubarData()
    }

    private func refreshDebugStatus() {
        guard let data = try? Data(contentsOf: Self.debugStatusURL),
              let status = try? JSONDecoder().decode(DebugStatus.self, from: data) else {
            lastDebugStatus = nil
            return
        }
        lastDebugStatus = status
    }

    private func refreshFromDataFiles() {
        refreshDebugStatus()
        controllers.forEach { $0.refresh() }
        deepseekController?.refresh()
        barView.providers = controllers.map { $0.barState() }
        barView.avatars = avatarMode ? avatarAgents() : []
        if !hasActiveModelAlert() {
            barView.alertFlashOn = true
        }
        notifyActiveModelAlerts()
        barView.needsDisplay = true
        if hoverPopover?.isShown == true {
            showUsageHover()
        }
    }

    private func hasActiveModelAlert() -> Bool {
        controllers.contains { $0.barState().modelAlertActive }
    }

    private func tickAlertFlash() {
        guard hasActiveModelAlert() else { return }
        barView.alertFlashOn.toggle()
        barView.needsDisplay = true
    }

    private func notifyActiveModelAlerts() {
        let alerts = controllers.compactMap { $0.activeModelAlertNotification() }
        let currentKeys = Set(alerts.map { $0.key })
        activeModelNotificationKeys = activeModelNotificationKeys.intersection(currentKeys)
        for alert in alerts where !activeModelNotificationKeys.contains(alert.key) {
            deliverNotification(title: alert.title, body: alert.body)
            activeModelNotificationKeys.insert(alert.key)
        }
    }

    private func deliverNotification(title: String, body: String) {
        let notification = NSUserNotification()
        notification.title = title
        notification.informativeText = body
        notification.soundName = NSUserNotificationDefaultSoundName
        NSUserNotificationCenter.default.deliver(notification)
    }

    private func showUsageHover() {
        cancelHideUsageHover()
        guard let button = statusItem.button else { return }
        var rows: [HoverRow] = [
            .line([.button(title: "Open all 3 official usage pages", tint: nil) { [weak self] in
                self?.controllers.forEach { $0.openUsagePage() }
            }, .button(title: "Restart", tint: .systemRed) { [weak self] in self?.runHoverRestartApp() }]),
        ]
        for controller in controllers {
            let group = controller.hoverMenuRows(target: self)
            if group.isEmpty { continue }
            if !rows.isEmpty { rows.append(.separator) }
            rows.append(contentsOf: group)
        }
        if let deepseekController {
            let group = deepseekController.hoverMenuRows()
            if !group.isEmpty {
                if !rows.isEmpty { rows.append(.separator) }
                rows.append(contentsOf: group)
            }
        }
        if !rows.isEmpty { rows.append(.separator) }
        rows.append(.text("Version: \(AppVersion.current)", nil))
        rows.append(.line([
            .button(
                title: hoverRefreshInFlight ? "Refreshing…" : "Refresh",
                tint: hoverRefreshInFlight ? .secondaryLabelColor : nil
            ) { [weak self] in self?.runHoverRefreshNow() },
            .button(title: "Restart", tint: nil) { [weak self] in self?.runHoverRestartApp() },
            .button(title: "Quit", tint: nil) { NSApp.terminate(nil) },
            .iconButton(
                title: avatarMode ? "Show Bars" : "Show Avatars",
                symbolName: avatarMode ? "chart.bar.fill" : "face.smiling",
                tint: nil,
                toolTip: AgentMood.legendTooltip
            ) { [weak self] in
                self?.toggleDisplayMode()
                self?.showUsageHover()
            },
            .button(title: showFaces ? "Hide Faces" : "Show Faces", tint: avatarMode ? nil : .secondaryLabelColor) { [weak self] in
                self?.toggleFaces()
                self?.showUsageHover()
            },
            .infoBadge(title: "Moods", symbolName: "info.circle", toolTip: AgentMood.legendTooltip),
        ] + (avatarMode ? [] : [
            .slider(label: "Width", value: Double(barItemWidth), minValue: 10, maxValue: 120) { [weak self] newWidth in
                self?.applyBarWidth(newWidth)
            },
        ])))
        var debugLine: [HoverRow] = []
        if let resultTitle = lastDebugStatus?.resultTitle() {
            let tint: NSColor? = switch lastDebugStatus?.status {
            case "fixed", "no_issue_found": .systemGreen
            case "needs_description": .systemOrange
            case "error": .systemRed
            default: nil
            }
            debugLine.append(.button(title: resultTitle, tint: tint) { [weak self] in self?.debugResultTapped() })
        }
        let debugActionTitle = debugInFlight
            ? "Investigating…"
            : (lastDebugStatus?.actionTitle() ?? "Debug Issue")
        debugLine.append(.button(
            title: debugActionTitle,
            tint: debugInFlight ? .secondaryLabelColor : nil
        ) { [weak self] in self?.debugActionTapped() })
        rows.append(debugLine.count > 1 ? .line(debugLine) : debugLine[0])
        guard !rows.isEmpty else { return }

        let popover = hoverPopover ?? NSPopover()
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.animates = false
        popover.contentViewController = UsageHoverViewController(
            rows: rows,
            onMouseEntered: { [weak self] in self?.cancelHideUsageHover() },
            onMouseExited: { [weak self] in self?.scheduleHideUsageHover() }
        )
        hoverPopover = popover

        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.allowsToolTipsWhenApplicationIsInactive = true
        startHoverMousePolling()
        installHoverKeyMonitor()
    }

    private func cancelHideUsageHover() {
        hoverHideWorkItem?.cancel()
        hoverHideWorkItem = nil
    }

    private func scheduleHideUsageHover() {
        guard hoverHideWorkItem == nil else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverHideWorkItem = nil
            guard !self.isMouseInsideUsageHover() else { return }
            self.closeUsageHover()
        }
        hoverHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    private func closeUsageHover() {
        HoverTooltipPanel.shared.hide()
        cancelHideUsageHover()
        stopHoverMousePolling()
        hoverPopover?.performClose(nil)
        removeHoverKeyMonitor()
    }

    private func startHoverMousePolling() {
        guard hoverMousePollTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.hoverPopover?.isShown == true else {
                self.stopHoverMousePolling()
                return
            }
            if self.isMouseInsideUsageHover() {
                self.cancelHideUsageHover()
            } else {
                self.scheduleHideUsageHover()
            }
        }
        hoverMousePollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopHoverMousePolling() {
        hoverMousePollTimer?.invalidate()
        hoverMousePollTimer = nil
    }

    private func isMouseInsideUsageHover() -> Bool {
        let mouseLocation = NSEvent.mouseLocation
        if let button = statusItem.button, let window = button.window {
            let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
            if buttonFrame.contains(mouseLocation) { return true }
        }
        if let popoverWindow = hoverPopover?.contentViewController?.view.window,
           popoverWindow.frame.contains(mouseLocation) {
            return true
        }
        return false
    }

    private func installHoverKeyMonitor() {
        guard hoverKeyMonitor == nil else { return }
        hoverKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard self?.hoverPopover?.isShown == true else { return event }
            if event.keyCode == 53 || event.charactersIgnoringModifiers == "\u{1b}" {
                self?.closeUsageHover()
                return nil
            }
            return event
        }
    }

    private func removeHoverKeyMonitor() {
        if let hoverKeyMonitor {
            NSEvent.removeMonitor(hoverKeyMonitor)
            self.hoverKeyMonitor = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        HoverTooltipPanel.shared.hide()
        cancelHideUsageHover()
        stopHoverMousePolling()
        removeHoverKeyMonitor()
    }

    private func refreshClaudeMenubarData() {
        guard !claudeBuildInFlight else { return }
        guard FileManager.default.fileExists(atPath: Self.claudeBuildScriptURL.path) else { return }
        claudeBuildInFlight = true
        buildQueue.async { [weak self] in
            self?.runMenubarBuild(scriptURL: Self.claudeBuildScriptURL)
            DispatchQueue.main.async { [weak self] in
                self?.claudeBuildInFlight = false
                self?.clearHoverRefreshFlagIfIdle()
                self?.refreshFromDataFiles()
            }
        }
    }

    private func refreshCodexMenubarData() {
        guard !codexBuildInFlight else { return }
        guard FileManager.default.fileExists(atPath: Self.codexBuildScriptURL.path) else { return }
        codexBuildInFlight = true
        buildQueue.async { [weak self] in
            self?.runMenubarBuild(scriptURL: Self.codexBuildScriptURL)
            DispatchQueue.main.async { [weak self] in
                self?.codexBuildInFlight = false
                self?.clearHoverRefreshFlagIfIdle()
                self?.refreshFromDataFiles()
            }
        }
    }

    private func refreshAntigravityMenubarData(forceUsage: Bool = false) {
        guard !antigravityBuildInFlight else { return }
        guard FileManager.default.fileExists(atPath: Self.antigravityBuildScriptURL.path) else { return }
        antigravityBuildInFlight = true
        let extraArgs = forceUsage ? ["--force-usage"] : []
        antigravityBuildQueue.async { [weak self] in
            self?.runMenubarBuild(scriptURL: Self.antigravityBuildScriptURL, extraArgs: extraArgs)
            DispatchQueue.main.async { [weak self] in
                self?.antigravityBuildInFlight = false
                self?.clearHoverRefreshFlagIfIdle()
                self?.refreshFromDataFiles()
            }
        }
    }

    private func refreshDeepseekMenubarData() {
        guard !deepseekBuildInFlight else { return }
        guard FileManager.default.fileExists(atPath: Self.deepseekBuildScriptURL.path) else { return }
        deepseekBuildInFlight = true
        buildQueue.async { [weak self] in
            self?.runMenubarBuild(scriptURL: Self.deepseekBuildScriptURL)
            DispatchQueue.main.async { [weak self] in
                self?.deepseekBuildInFlight = false
                self?.clearHoverRefreshFlagIfIdle()
                self?.refreshFromDataFiles()
            }
        }
    }

    private func clearHoverRefreshFlagIfIdle() {
        guard !claudeBuildInFlight, !codexBuildInFlight, !antigravityBuildInFlight, !deepseekBuildInFlight else { return }
        hoverRefreshResetWorkItem?.cancel()
        hoverRefreshResetWorkItem = nil
        hoverRefreshInFlight = false
    }

    private func runMenubarBuild(scriptURL: URL, extraArgs: [String] = []) {
        let invocation = nodeInvocation(scriptURL: scriptURL, extraArgs: extraArgs)
        let task = Process()
        task.executableURL = invocation.executableURL
        task.arguments = invocation.arguments
        task.currentDirectoryURL = Self.repoRootURL
        if let output = FileHandle(forWritingAtPath: "/dev/null") {
            task.standardOutput = output
        }
        if let error = FileHandle(forWritingAtPath: "/dev/null") {
            task.standardError = error
        }
        do {
            try task.run()
            task.waitUntilExit()
        } catch {}
    }

    private func nodeInvocation(scriptURL: URL, extraArgs: [String] = []) -> (executableURL: URL, arguments: [String]) {
        let args = [scriptURL.path, "--menubar-only"] + extraArgs
        for path in Self.nodePathCandidates where FileManager.default.isExecutableFile(atPath: path) {
            return (URL(fileURLWithPath: path), args)
        }
        return (URL(fileURLWithPath: "/usr/bin/env"), ["node"] + args)
    }

    @objc private func refreshNow() {
        refreshAll(forceAntigravityUsage: true)
    }

    private func runHoverRefreshNow() {
        guard !hoverRefreshInFlight else { return }
        hoverRefreshInFlight = true
        refreshFromDataFiles() // repaints the hover row immediately with "Refreshing…"
        refreshAll(forceAntigravityUsage: true)

        // Safety net: if neither build ever actually starts (e.g. build
        // scripts missing), nothing else would clear the flag and the
        // button would say "Refreshing…" forever.
        let resetItem = DispatchWorkItem { [weak self] in
            self?.clearHoverRefreshFlagIfIdle()
            self?.refreshFromDataFiles()
        }
        hoverRefreshResetWorkItem?.cancel()
        hoverRefreshResetWorkItem = resetItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: resetItem)
    }

    @objc private func restartApp() {
        // launchd (KeepAlive: true) restarts the process automatically after termination
        NSApp.terminate(nil)
    }

    private func runHoverRestartApp() {
        restartApp()
    }

    @objc func openDashboardFromMenuItem(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? ProviderStatusController else { return }
        controller.openDashboard()
    }

    @objc func openUsagePageFromMenuItem(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? ProviderStatusController else { return }
        controller.openUsagePage()
    }

    @objc func openApiBillingFromMenuItem(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? ProviderStatusController else { return }
        controller.openApiBilling()
    }

    @objc func openApiCreditFromMenuItem(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? ProviderStatusController else { return }
        controller.openApiCredit()
    }

    @objc func openCreditLinkFromMenuItem(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? ProviderStatusController else { return }
        controller.creditRowTapped(tag: sender.tag)
    }

    // MARK: - Credit controls

    private static let creditsControlScriptURL = repoRootURL.appendingPathComponent("accuracy/run_credits_control.sh")
    private var creditsControlInFlight = false

    func changeCredits(_ row: ProviderStatusController.CreditRow, credits: CreditsStatus?) {
        guard !creditsControlInFlight else { return }
        switch row {
        case .toggleUsageSwitch:
            let turnOn = !(credits?.usage?.enabled ?? false)
            let balance = credits?.usage?.balance.map { String(format: "$%.2f", $0) } ?? "your usage credits"
            let message = turnOn
                ? "Claude will keep working past a plan limit and spend \(balance), up to the monthly cap. Applies immediately on claude.ai."
                : "Claude will stop at a plan limit instead of spending usage credits. Applies immediately on claude.ai."
            guard confirmCreditsChange(title: turnOn ? "Turn ON usage credits?" : "Turn OFF usage credits?", message: message, button: turnOn ? "Turn ON" : "Turn OFF") else { return }
            runCreditsControl(["usage-switch", turnOn ? "on" : "off"])
        case .setUsageCap:
            guard let amount = promptForDollars(title: "Usage credits monthly cap", message: "Maximum usage credits spent per month past plan limits. Applies immediately on claude.ai.", current: credits?.usage?.monthlyLimit) else { return }
            runCreditsControl(["usage-cap", amount])
        case .setApiCap:
            guard let amount = promptForDollars(title: "API monthly spend cap", message: "Organization-wide monthly API spend limit in the Claude Console.", current: credits?.api?.monthlyLimit) else { return }
            runCreditsControl(["api-cap", amount])
        case .link:
            break
        }
    }

    private func confirmCreditsChange(title: String, message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func promptForDollars(title: String, message: String, current: Double?) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Change")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
        field.placeholderString = "dollars, e.g. 25"
        if let current { field.stringValue = String(format: "%.0f", current) }
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: CharacterSet(charactersIn: "$ ").union(.whitespacesAndNewlines))
        guard let value = Double(text), value > 0 else {
            showCreditsError("Enter a positive dollar amount.")
            return nil
        }
        return text
    }

    private func showCreditsError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could not change credit settings"
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func runCreditsControl(_ arguments: [String]) {
        guard FileManager.default.fileExists(atPath: Self.creditsControlScriptURL.path) else { return }
        creditsControlInFlight = true
        buildQueue.async { [weak self] in
            guard let self else { return }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/zsh")
            task.arguments = [Self.creditsControlScriptURL.path] + arguments
            task.currentDirectoryURL = Self.repoRootURL
            let errorPipe = Pipe()
            task.standardOutput = FileHandle.nullDevice
            task.standardError = errorPipe
            var failure: String?
            do {
                try task.run()
                task.waitUntilExit()
                if task.terminationStatus != 0 {
                    let output = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    failure = String(output.suffix(400))
                }
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async { [weak self] in
                self?.creditsControlInFlight = false
                self?.refreshFromDataFiles()
                if let failure { self?.showCreditsError(failure) }
            }
        }
    }

    @objc func openUsageCreditsFromMenuItem(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? ProviderStatusController else { return }
        controller.openUsageCredits()
    }

    @objc func openDeepSeekUsageFromMenuItem(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? DeepSeekBalanceController else { return }
        controller.openUsagePage()
    }

    // MARK: - Debug Issue

    func debugActionTapped() {
        guard !debugInFlight else { return }
        if lastDebugStatus?.status == "needs_description" {
            promptForBugDescription()
        } else {
            runDebugCheck(description: nil)
        }
    }

    func debugResultTapped() {
        guard let status = lastDebugStatus else { return }
        if status.status == "no_issue_found" {
            promptNoIssueFound(status)
            return
        }
        guard let path = status.diffPath, !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            showDebugOpenFailure("The debug diff file no longer exists.")
            return
        }
        if !NSWorkspace.shared.open(url) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func showDebugOpenFailure(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't open debug result"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func promptNoIssueFound(_ status: DebugStatus) {
        let found = status.summary ?? "The automated check investigated and didn't find anything wrong."
        promptForBugDescription(
            title: "No issue found",
            message: "\(found) If you're still seeing something off, describe it and it'll try again."
        )
    }

    private func promptForBugDescription(
        title: String = "What's broken?",
        message: String = "A quick automated pass couldn't tell what's wrong. Describe what you're seeing and it'll try again."
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Debug")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "e.g. the weekly bar shows 0% but I used credits today"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        runDebugCheck(description: text.isEmpty ? nil : text)
    }

    private func runDebugCheck(description: String?) {
        guard !debugInFlight else { return }
        guard FileManager.default.fileExists(atPath: Self.debugScriptURL.path) else { return }
        debugInFlight = true
        refreshFromDataFiles() // repaints the hover row immediately with "Investigating…"
        buildQueue.async { [weak self] in
            guard let self else { return }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/zsh")
            var arguments = [Self.debugScriptURL.path]
            if let description { arguments += ["--description", description] }
            task.arguments = arguments
            task.currentDirectoryURL = Self.repoRootURL
            if let devnull = FileHandle(forWritingAtPath: "/dev/null") {
                task.standardOutput = devnull
                task.standardError = devnull
            }
            do { try task.run(); task.waitUntilExit() } catch {}
            DispatchQueue.main.async { [weak self] in
                self?.debugInFlight = false
                self?.refreshFromDataFiles()
                guard let status = self?.lastDebugStatus else { return }
                if let title = status.resultTitle() {
                    self?.deliverNotification(title: "Claude Tracker", body: title)
                }
                if status.status == "no_issue_found" {
                    self?.promptNoIssueFound(status)
                }
            }
        }
    }
}

let lockPath = (NSHomeDirectory() as NSString).appendingPathComponent(".agentic-tool-usage-tracker-menubar.lock")
guard let _ = SingleInstanceGuard(lockPath: lockPath) else {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
