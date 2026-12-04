import Foundation

/// Usage versus time elapsed in a window: drives the traffic-light color of the avatar wave bars.
enum PaceLevel: Equatable {
    case good   // usage at or behind time
    case warn   // up to 15 points ahead of time
    case bad    // more than 15 points ahead, or nearly exhausted
}

/// Pure helpers for the avatar-slot wave bars, kept AppKit-free so they compile into the test driver.
enum PaceBar {
    static let warnMargin = 0.15
    static let minThickness = 0.3

    static func level(used: Double, time: Double?) -> PaceLevel {
        if used >= 0.95 { return .bad }
        guard let time else { return .good }
        let ahead = used - time
        if ahead <= 0 { return .good }
        // Tolerance: 0.65 - 0.50 is 0.15000000000000002 in floating point.
        return ahead <= warnMargin + 1e-9 ? .warn : .bad
    }

    /// Hourly costs, oldest first, for buckets that overlap [start, end].
    static func activity(buckets: [(epoch: Double, cost: Double)], start: Double?, end: Double) -> [Double] {
        guard let start, end > start else { return [] }
        return buckets
            .filter { $0.epoch + 3600 > start && $0.epoch <= end }
            .sorted { $0.epoch < $1.epoch }
            .map { max(0, $0.cost) }
    }

    /// Wave thickness (minThickness...1) at a fraction (0...1) along the filled part of the bar.
    /// Linear interpolation between buckets; flat full thickness when there is no activity data.
    static func thickness(_ activity: [Double], at fraction: Double) -> Double {
        guard let peak = activity.max(), peak > 0 else { return 1 }
        let f = max(0, min(1, fraction))
        let value: Double
        if activity.count == 1 {
            value = activity[0]
        } else {
            let pos = f * Double(activity.count - 1)
            let i = Int(pos.rounded(.down))
            let j = min(i + 1, activity.count - 1)
            value = activity[i] + (activity[j] - activity[i]) * (pos - Double(i))
        }
        return minThickness + (1 - minThickness) * value / peak
    }
}
