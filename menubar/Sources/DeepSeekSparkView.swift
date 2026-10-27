import AppKit

/// DeepSeek API peak/off-peak pricing schedule.
///
/// Peak (full price) is Mon–Fri 01:00–04:00 UTC and 06:00–10:00 UTC.
/// Every other hour — including all of Saturday and Sunday — is off-peak
/// (50% off). Boundaries are evaluated on UTC calendar days.
enum DeepSeekPricing {
    static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    static func isOffPeak(epoch: Double) -> Bool {
        let components = utcCalendar.dateComponents([.weekday, .hour], from: Date(timeIntervalSince1970: epoch))
        let weekday = components.weekday ?? 1
        let hour = components.hour ?? 0
        if weekday == 1 || weekday == 7 { return true } // Sun, Sat
        return !((hour >= 1 && hour < 4) || (hour >= 6 && hour < 10))
    }

    static func headline(nowEpoch: Double) -> (text: String, color: NSColor) {
        let offPeak = isOffPeak(epoch: nowEpoch)
        if let next = nextTransition(nowEpoch: nowEpoch) {
            let time = pacificTime(epoch: next)
            if offPeak {
                return ("Off-peak now · 50% off · peak at \(time) PT", .systemGreen)
            }
            return ("Peak now · full price · off-peak at \(time) PT", .systemOrange)
        }
        return offPeak
            ? ("Off-peak now · 50% off", .systemGreen)
            : ("Peak now · full price", .systemOrange)
    }

    static func nextTransition(nowEpoch: Double) -> Double? {
        let hourStart = floor(nowEpoch / 3600) * 3600
        let current = isOffPeak(epoch: nowEpoch)
        for index in 1...168 {
            let epoch = hourStart + Double(index) * 3600
            if isOffPeak(epoch: epoch) != current { return epoch }
        }
        return nil
    }

    static func pacificTime(epoch: Double) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: epoch))
    }

    /// The peak windows converted to Pacific time (America/Los_Angeles).
    /// Rendered dynamically so the HH:mm values follow Pacific DST.
    static func peakWindowCaption(nowEpoch: Double) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"

        // Anchor on today's UTC midnight; formatting those UTC instants in
        // Pacific time yields the right local clock times for the current DST
        // offset (e.g. 18:00–21:00 & 23:00–03:00 during PDT).
        let now = Date(timeIntervalSince1970: nowEpoch)
        let midnightUTC = utcCalendar.startOfDay(for: now)
        let t0100 = midnightUTC.addingTimeInterval(1 * 3600)
        let t0400 = midnightUTC.addingTimeInterval(4 * 3600)
        let t0600 = midnightUTC.addingTimeInterval(6 * 3600)
        let t1000 = midnightUTC.addingTimeInterval(10 * 3600)
        return "Peak: \(formatter.string(from: t0100))–\(formatter.string(from: t0400)) & \(formatter.string(from: t0600))–\(formatter.string(from: t1000)) PT · all other hours off-peak"
    }

    static let peakColor = NSColor.systemOrange
    static let offPeakColor = NSColor.systemGreen
}

/// Precomputed inputs for DeepSeekSparkView — an hour-by-hour token chart
/// spanning today ± 3 days (the last 3 days, today, and the next 3 days).
/// Unlike Claude/Codex weekly sparks there is no usage ceiling to project
/// against, so the view draws raw hourly volume colored by whether each hour
/// was peak or off-peak, with future hours showing the peak/off-peak
/// schedule only.
struct DeepSeekSparkModel {
    struct HourBucket { let epoch: Double; let tokens: Double }

    let windowStartEpoch: Double
    let windowEndEpoch: Double
    let hourly: [HourBucket]
    let nowEpoch: Double
    let tint: NSColor
    /// Used-fraction (0...1) of Claude's/Codex's current 5h window, so the
    /// spark can nudge back to whichever still has headroom instead of
    /// spending DeepSeek credit. Nil when that provider's data isn't loaded.
    let claudeUsedPct: Double?
    let codexUsedPct: Double?

    static let preferThreshold: Double = 0.5

    /// Only nudge when *both* providers still have headroom — if either one
    /// is already busy, DeepSeek may be the better choice anyway.
    var shouldShowPreferBanner: Bool {
        guard let claudeUsedPct, let codexUsedPct else { return false }
        return claudeUsedPct < Self.preferThreshold && codexUsedPct < Self.preferThreshold
    }
}

final class DeepSeekSparkView: NSView {
    static let contentWidth: CGFloat = 380
    static let totalHeight: CGFloat = 176

    private let model: DeepSeekSparkModel
    private var hoverEpoch: Double?
    private var trackingAreaRef: NSTrackingArea?

    init(model: DeepSeekSparkModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: Self.contentWidth, height: Self.totalHeight))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.contentWidth, height: Self.totalHeight)
    }

    override func updateTrackingAreas() {
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect]
        let trackingArea = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(trackingArea)
        trackingAreaRef = trackingArea
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), bounds.width > 0 else {
            if hoverEpoch != nil {
                hoverEpoch = nil
                needsDisplay = true
            }
            return
        }
        let span = max(model.windowEndEpoch - model.windowStartEpoch, 1)
        let clampedX = max(0, min(point.x, bounds.width))
        hoverEpoch = model.windowStartEpoch + Double(clampedX / bounds.width) * span
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoverEpoch = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let subColor = NSColor.secondaryLabelColor
        let tertColor = NSColor.tertiaryLabelColor
        let peakColor = DeepSeekPricing.peakColor

        // Headline + subline + legend.
        let headline = DeepSeekPricing.headline(nowEpoch: model.nowEpoch)
        drawText(headline.text, x: 0, y: 2, width: bounds.width, height: 16, font: .boldSystemFont(ofSize: 12), color: headline.color)
        drawText(
            "Hourly token usage · today ±3 days · message-weighted estimate",
            x: 0, y: 20, width: bounds.width, height: 14,
            font: .systemFont(ofSize: 9.5), color: subColor
        )

        // Legend swatches.
        let legendY: CGFloat = 38
        model.tint.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: legendY, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
        drawText("off-peak 50% off", x: 12, y: legendY - 1, width: 118, height: 12, font: .systemFont(ofSize: 8.5), color: subColor)

        peakColor.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: NSRect(x: 128, y: legendY, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
        drawText("peak full price", x: 140, y: legendY - 1, width: 118, height: 12, font: .systemFont(ofSize: 8.5), color: subColor)

        // Hourly bars: every hour of the today-±3-days window gets a
        // peak/off-peak schedule cell; hours that have already elapsed also
        // show their usage bar on top of it.
        let chartTop: CGFloat = 58
        let chartH: CGFloat = 54
        let chartW = bounds.width
        let totalHours = max(Int((model.windowEndEpoch - model.windowStartEpoch) / 3600), 1)
        guard totalHours > 1 else { return }
        let cellW = chartW / CGFloat(totalHours)
        let cellWidth = max(cellW - 0.4, 0.6)
        let maxTokens = max(model.hourly.map { $0.tokens }.max() ?? 0, 1)

        var tokensByHour: [Double: Double] = [:]
        for bucket in model.hourly where bucket.tokens > 0 {
            tokensByHour[bucket.epoch] = bucket.tokens
        }

        // 1. Peak/off-peak schedule band behind the whole window.
        for hourIndex in 0..<totalHours {
            let epoch = model.windowStartEpoch + Double(hourIndex) * 3600
            let color = DeepSeekPricing.isOffPeak(epoch: epoch)
                ? DeepSeekPricing.offPeakColor
                : peakColor
            color.withAlphaComponent(0.14).setFill()
            NSBezierPath(rect: NSRect(x: CGFloat(hourIndex) * cellW, y: chartTop, width: cellWidth, height: chartH)).fill()
        }

        // 2. Usage bars for hours that have already elapsed.
        for hourIndex in 0..<totalHours {
            let epoch = model.windowStartEpoch + Double(hourIndex) * 3600
            guard epoch < model.nowEpoch else { break }
            let tokens = tokensByHour[epoch] ?? 0
            let intensity = CGFloat(min(max(tokens / maxTokens, 0), 1))
            let barH = max(1.5, intensity * chartH)
            let y = chartTop + (chartH - barH)
            let rect = NSRect(x: CGFloat(hourIndex) * cellW, y: y, width: cellWidth, height: barH)

            let color: NSColor
            if tokens <= 0 {
                color = NSColor.quaternaryLabelColor.withAlphaComponent(0.35)
            } else if DeepSeekPricing.isOffPeak(epoch: epoch) {
                color = model.tint.withAlphaComponent(0.30 + 0.65 * intensity)
            } else {
                color = peakColor.withAlphaComponent(0.35 + 0.60 * intensity)
            }
            color.setFill()
            NSBezierPath(rect: rect).fill()
        }

        // LA day gridlines + weekday labels.
        var laCalendar = Calendar(identifier: .gregorian)
        laCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.timeZone = laCalendar.timeZone
        dayFmt.dateFormat = "EEE"

        let startDate = Date(timeIntervalSince1970: model.windowStartEpoch)
        let endDate = Date(timeIntervalSince1970: model.windowEndEpoch)
        var tick = laCalendar.startOfDay(for: startDate)
        if tick < startDate { tick = laCalendar.date(byAdding: .day, value: 1, to: tick) ?? tick }
        let axisY = chartTop + chartH + 4
        while tick <= endDate {
            let x = xFor(epoch: tick.timeIntervalSince1970)
            if x >= 0 && x <= chartW {
                let line = NSBezierPath()
                line.move(to: NSPoint(x: x, y: chartTop))
                line.line(to: NSPoint(x: x, y: chartTop + chartH))
                line.lineWidth = 0.8
                NSColor.separatorColor.withAlphaComponent(0.5).setStroke()
                line.stroke()
                drawText(dayFmt.string(from: tick), x: x + 2, y: axisY, width: 40, height: 12, font: .systemFont(ofSize: 8.5), color: tertColor)
            }
            guard let next = laCalendar.date(byAdding: .day, value: 1, to: tick) else { break }
            tick = next
        }

        // Now marker: bright line + top dot + "now" badge so the current
        // moment is unmistakable.
        let nowX = xFor(epoch: model.nowEpoch)
        if nowX >= 0 && nowX <= chartW {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: nowX, y: chartTop))
            line.line(to: NSPoint(x: nowX, y: chartTop + chartH))
            line.lineWidth = 1.6
            model.tint.withAlphaComponent(0.95).setStroke()
            line.stroke()
            model.tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: nowX - 3, y: chartTop - 3, width: 6, height: 6)).fill()
            drawBadge("now", centerX: nowX, topY: chartTop + 2, background: model.tint, textColor: .white)
        }

        // Hover marker: when the mouse is over the chart, a dashed line marks
        // the hovered hour and a badge shows its date and time.
        if let hoverEpoch {
            let hoverX = xFor(epoch: hoverEpoch)
            if hoverX >= 0 && hoverX <= chartW {
                let line = NSBezierPath()
                line.move(to: NSPoint(x: hoverX, y: chartTop))
                line.line(to: NSPoint(x: hoverX, y: chartTop + chartH))
                line.lineWidth = 1.0
                line.setLineDash([2, 2], count: 2, phase: 0)
                NSColor.labelColor.withAlphaComponent(0.85).setStroke()
                line.stroke()
                drawBadge(
                    hoverTimeLabel(epoch: hoverEpoch),
                    centerX: hoverX,
                    topY: chartTop + chartH - 16,
                    background: NSColor.black.withAlphaComponent(0.78),
                    textColor: .white
                )
            }
        }

        // Prefer-Claude/Codex banner: drawn last so it sits on top of the
        // bars, gridlines, and now/hover markers for the current window.
        if model.shouldShowPreferBanner {
            drawPreferBanner(chartTop: chartTop, chartH: chartH, chartW: chartW)
        }

        drawText(
            DeepSeekPricing.peakWindowCaption(nowEpoch: model.nowEpoch),
            x: 0, y: axisY + 16, width: chartW, height: 14,
            font: .systemFont(ofSize: 8.5), color: tertColor
        )
    }

    private func drawPreferBanner(chartTop: CGFloat, chartH: CGFloat, chartW: CGFloat) {
        let claudePct = Int(((model.claudeUsedPct ?? 0) * 100).rounded())
        let codexPct = Int(((model.codexUsedPct ?? 0) * 100).rounded())
        let mainText = "优先用 Claude / Codex"
        let subText = "Claude \(claudePct)% · Codex \(codexPct)% 已用"

        let mainAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 12.5), .foregroundColor: NSColor.white]
        let subAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5), .foregroundColor: NSColor.white.withAlphaComponent(0.82)]
        let mainString = NSAttributedString(string: mainText, attributes: mainAttrs)
        let subString = NSAttributedString(string: subText, attributes: subAttrs)
        let mainSize = mainString.size()
        let subSize = subString.size()

        let padX: CGFloat = 16
        let padY: CGFloat = 7
        let lineGap: CGFloat = 1
        let boxW = max(mainSize.width, subSize.width) + padX * 2
        let boxH = mainSize.height + subSize.height + lineGap + padY * 2
        let boxX = (chartW - boxW) / 2
        let boxY = chartTop + (chartH - boxH) / 2

        model.tint.setFill()
        NSBezierPath(roundedRect: NSRect(x: boxX, y: boxY, width: boxW, height: boxH), xRadius: 7, yRadius: 7).fill()
        mainString.draw(at: NSPoint(x: boxX + (boxW - mainSize.width) / 2, y: boxY + padY))
        subString.draw(at: NSPoint(x: boxX + (boxW - subSize.width) / 2, y: boxY + padY + mainSize.height + lineGap))
    }

    private func xFor(epoch: Double) -> CGFloat {
        let span = max(model.windowEndEpoch - model.windowStartEpoch, 1)
        return CGFloat((epoch - model.windowStartEpoch) / span) * bounds.width
    }

    private func hoverTimeLabel(epoch: Double) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d, HH:mm"
        return "\(formatter.string(from: Date(timeIntervalSince1970: epoch))) PT"
    }

    private func drawBadge(_ text: String, centerX: CGFloat, topY: CGFloat, background: NSColor, textColor: NSColor) {
        let font = NSFont.boldSystemFont(ofSize: 8.5)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let textSize = NSAttributedString(string: text, attributes: attrs).size()
        let padX: CGFloat = 4
        let padY: CGFloat = 2
        let badgeW = textSize.width + padX * 2
        let badgeH = textSize.height + padY * 2
        var x = centerX - badgeW / 2
        x = max(0, min(x, bounds.width - badgeW))
        let badgeRect = NSRect(x: x, y: topY, width: badgeW, height: badgeH)
        background.setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 3, yRadius: 3).fill()
        NSAttributedString(string: text, attributes: attrs).draw(
            in: NSRect(x: x + padX, y: topY + padY, width: textSize.width, height: textSize.height)
        )
    }

    private func drawText(
        _ text: String,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        font: NSFont,
        color: NSColor
    ) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        NSAttributedString(string: text, attributes: attrs).draw(in: NSRect(x: x, y: y, width: width, height: height))
    }
}
