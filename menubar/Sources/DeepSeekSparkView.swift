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

/// Precomputed inputs for DeepSeekSparkView — a rolling 7-day, hour-by-hour
/// token chart. Unlike Claude/Codex weekly sparks there is no usage ceiling to
/// project against, so the view draws raw hourly volume colored by whether
/// each hour was peak or off-peak.
struct DeepSeekSparkModel {
    struct HourBucket { let epoch: Double; let tokens: Double }

    let windowStartEpoch: Double
    let windowEndEpoch: Double
    let hourly: [HourBucket]
    let nowEpoch: Double
    let tint: NSColor
}

final class DeepSeekSparkView: NSView {
    static let contentWidth: CGFloat = 380
    static let totalHeight: CGFloat = 176

    private let model: DeepSeekSparkModel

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

    override func draw(_ dirtyRect: NSRect) {
        let subColor = NSColor.secondaryLabelColor
        let tertColor = NSColor.tertiaryLabelColor
        let peakColor = DeepSeekPricing.peakColor

        // Headline + subline + legend.
        let headline = DeepSeekPricing.headline(nowEpoch: model.nowEpoch)
        drawText(headline.text, x: 0, y: 2, width: bounds.width, height: 16, font: .boldSystemFont(ofSize: 12), color: headline.color)
        drawText(
            "7-day hourly token usage · message-weighted estimate",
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

        // Hourly bars.
        let chartTop: CGFloat = 58
        let chartH: CGFloat = 54
        let chartW = bounds.width
        let count = model.hourly.count
        guard count > 1 else { return }
        let cellW = chartW / CGFloat(count)
        let maxTokens = max(model.hourly.map { $0.tokens }.max() ?? 0, 1)

        for (index, bucket) in model.hourly.enumerated() {
            let x = CGFloat(index) * cellW
            let intensity = CGFloat(min(max(bucket.tokens / maxTokens, 0), 1))
            let barH = max(1.5, intensity * chartH)
            let y = chartTop + (chartH - barH)
            let rect = NSRect(x: x, y: y, width: max(cellW - 0.4, 0.6), height: barH)

            let color: NSColor
            if bucket.tokens <= 0 {
                color = NSColor.quaternaryLabelColor.withAlphaComponent(0.35)
            } else if DeepSeekPricing.isOffPeak(epoch: bucket.epoch) {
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

        // Now marker.
        let nowX = xFor(epoch: model.nowEpoch)
        if nowX >= 0 && nowX <= chartW {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: nowX, y: chartTop))
            line.line(to: NSPoint(x: nowX, y: chartTop + chartH))
            line.lineWidth = 1.2
            model.tint.setStroke()
            line.stroke()
        }

        drawText(
            DeepSeekPricing.peakWindowCaption(nowEpoch: model.nowEpoch),
            x: 0, y: axisY + 16, width: chartW, height: 14,
            font: .systemFont(ofSize: 8.5), color: tertColor
        )
    }

    private func xFor(epoch: Double) -> CGFloat {
        let span = max(model.windowEndEpoch - model.windowStartEpoch, 1)
        return CGFloat((epoch - model.windowStartEpoch) / span) * bounds.width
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
