import Foundation

enum AgentMood: String {
    case energetic, busy, sleepy, coffee, exhausted, recharged, ghost
}

struct AgentMoodState: Equatable {
    let mood: AgentMood
    let bandage: Bool
    let overtime: Bool
}

struct AgentMoodInput {
    var windowUsedPct: Double?
    var weeklyUsedPct: Double?
    var windowStartEpoch: Double?
    /// Start epoch of the most recent hourly bucket that had any usage.
    var lastActiveHourEpoch: Double?
    var dataUpdatedEpoch: Double?
    var now: Double
}

enum AgentMoodClassifier {
    static let staleAfterSeconds: Double = 2 * 3600
    static let sleepyAfterSeconds: Double = 3 * 3600
    static let rechargedForSeconds: Double = 20 * 60

    static func classify(_ input: AgentMoodInput) -> AgentMoodState {
        let window = input.windowUsedPct ?? 0
        let weekly = input.weeklyUsedPct ?? 0
        let bandage = weekly >= 0.85
        guard let updated = input.dataUpdatedEpoch, input.now - updated <= staleAfterSeconds else {
            return AgentMoodState(mood: .ghost, bandage: false, overtime: false)
        }
        // A bucket keyed at the start of the current or previous hour means work right now.
        let busy = input.lastActiveHourEpoch.map { input.now - $0 < 2 * 3600 } ?? false
        let overtime = busy && (window >= 1 || weekly >= 1)
        let mood: AgentMood
        if window >= 0.9 || weekly >= 1 {
            mood = .exhausted
        } else if window >= 0.7 {
            mood = .coffee
        } else if let start = input.windowStartEpoch, input.now - start < rechargedForSeconds, window < 0.1 {
            mood = .recharged
        } else if busy {
            mood = .busy
        } else if input.lastActiveHourEpoch.map({ input.now - $0 >= sleepyAfterSeconds }) ?? true {
            mood = .sleepy
        } else {
            mood = .energetic
        }
        return AgentMoodState(mood: mood, bandage: bandage, overtime: overtime)
    }

    /// DeepSeek is prepaid with no usage window, so its balance stands in for the window.
    static func deepSeekWindowEquivalent(balanceUSD: Double) -> Double {
        if balanceUSD < 1 { return 0.95 }
        if balanceUSD < 5 { return 0.75 }
        return 0
    }

    static func lastActiveHourEpoch(_ buckets: [(epoch: Double, amount: Double)]) -> Double? {
        buckets.filter { $0.amount > 0 }.map(\.epoch).max()
    }

    static func parseISO(_ value: String?) -> Double? {
        guard let value else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: value) { return date.timeIntervalSince1970 }
        return ISO8601DateFormatter().date(from: value)?.timeIntervalSince1970
    }
}
