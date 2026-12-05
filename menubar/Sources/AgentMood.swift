import Foundation

struct AgentMoodLegendEntry {
    let state: AgentMoodState
    let text: String
    let isOverlay: Bool
}

enum AgentMood: String {
    case energetic, busy, sleepy, coffee, exhausted, depleted, recharged, ghost

    static let legendEntries: [AgentMoodLegendEntry] = [
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .energetic, bandage: false, overtime: false),
            text: "活力 Energetic — 空闲 <3h，额度 <70% (idle <3h, quota <70%)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .recharged, bandage: false, overtime: false),
            text: "满血 Recharged — 刚重置 <20m 且已用 <10% (fresh reset <20m, <10% used)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .busy, bandage: false, overtime: false),
            text: "忙碌 Busy — 最近 2h 有活动，额度 <70% (active in last 2h, quota <70%)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .sleepy, bandage: false, overtime: false),
            text: "犯困 Sleepy — 空闲 ≥3h (idle ≥3h)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .coffee, bandage: false, overtime: false),
            text: "喝咖啡 Coffee — 5h 额度 ≥70% 或 DeepSeek <$5 (5h ≥70% or DeepSeek <$5)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .exhausted, bandage: false, overtime: false),
            text: "精疲力竭 Exhausted — 5h 90–99% 或 DeepSeek <$1 (5h 90–99% or DeepSeek <$1)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .depleted, bandage: false, overtime: false),
            text: "用完了 Depleted — 5h 或周额度 100%，等重置 (5h or weekly at 100%, waiting for reset)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .ghost, bandage: false, overtime: false),
            text: "幽灵 Ghost — 数据过期 >2h (data stale >2h)",
            isOverlay: false
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .energetic, bandage: true, overtime: false),
            text: "创可贴 Bandage — 周额度 ≥85% (weekly ≥85%)",
            isOverlay: true
        ),
        AgentMoodLegendEntry(
            state: AgentMoodState(mood: .depleted, bandage: false, overtime: true),
            text: "加班警告 Overtime — 满额仍在工作 (100% + active)",
            isOverlay: true
        ),
    ]

    static let legendTooltip = """
    小人心情说明 / Avatar moods (8 states):
    • 活力 Energetic (笑眼+金星) — 空闲 <3h，额度 <70% (idle <3h, quota <70%)
    • 满血 Recharged (满格绿电池) — 刚重置 <20m 且已用 <10% (fresh reset <20m, <10% used)
    • 忙碌 Busy (戴眼镜+写代码) — 最近 2h 有活动，额度 <70% (active in last 2h, quota <70%)
    • 犯困 Sleepy (闭眼+Zzz) — 空闲 ≥3h (idle ≥3h)
    • 喝咖啡 Coffee (端热咖啡) — 5h 额度 ≥70% 或 DeepSeek <$5 (5h ≥70% or DeepSeek <$5)
    • 精疲力竭 Exhausted (X眼+红电池) — 5h 90–99% 或 DeepSeek <$1 (5h 90–99% or DeepSeek <$1)
    • 用完了 Depleted (趴睡+拔掉插头的空电池) — 5h 或周额度 100%，等重置 (5h or weekly at 100%, waiting for reset)
    • 幽灵 Ghost (灰淡+问号) — 数据过期 >2h (data stale >2h)
    叠加标记 Overlays: 粉红创可贴 bandage = 周额度 ≥85% · 黄色警告 overtime = 满额仍在工作 (100%)
    """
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
        if window >= 1 || weekly >= 1 {
            mood = .depleted
        } else if window >= 0.9 {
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
        if balanceUSD <= 0 { return 1 }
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
