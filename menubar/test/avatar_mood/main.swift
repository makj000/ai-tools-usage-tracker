import Foundation

var failed = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "  PASS  \(name)" : "  FAIL  \(name)")
    if !ok { failed += 1 }
}

let now: Double = 1_800_000_000
func input(window: Double? = 0.2, weekly: Double? = 0.2, start: Double? = nil,
           lastActive: Double? = now - 3600, updated: Double? = now - 30) -> AgentMoodInput {
    AgentMoodInput(windowUsedPct: window, weeklyUsedPct: weekly, windowStartEpoch: start,
                   lastActiveHourEpoch: lastActive, dataUpdatedEpoch: updated, now: now)
}
func mood(_ i: AgentMoodInput) -> AgentMood { AgentMoodClassifier.classify(i).mood }

print("\navatar mood")
check("activity in the previous hour bucket is busy", mood(input()) == .busy)
check("last activity 2.5h ago is energetic", mood(input(lastActive: now - 9000)) == .energetic)
check("no activity for 3h is sleepy", mood(input(lastActive: now - 3 * 3600)) == .sleepy)
check("no activity at all is sleepy", mood(input(lastActive: nil)) == .sleepy)
check("70% of the 5h window is coffee", mood(input(window: 0.7)) == .coffee)
check("90% of the 5h window is exhausted", mood(input(window: 0.9)) == .exhausted)
check("99% of the 5h window is still exhausted", mood(input(window: 0.99)) == .exhausted)
check("a full 5h window is depleted", mood(input(window: 1.0)) == .depleted)
check("a full weekly quota is depleted", mood(input(window: 0.1, weekly: 1.0)) == .depleted)
check("depleted outranks an idle agent", mood(input(window: 1.0, lastActive: now - 5 * 3600)) == .depleted)
check("fresh window under 10% is recharged", mood(input(window: 0.05, start: now - 600)) == .recharged)
check("window older than 20 min is not recharged", mood(input(window: 0.05, start: now - 1800)) == .busy)
check("data older than 2h is a ghost", mood(input(updated: now - 2 * 3600 - 1)) == .ghost)
check("missing data is a ghost", mood(input(updated: nil)) == .ghost)
check("weekly at 85% adds a bandage", AgentMoodClassifier.classify(input(weekly: 0.85)).bandage)
check("weekly at 84% has no bandage", !AgentMoodClassifier.classify(input(weekly: 0.84)).bandage)
check("working past a full window is overtime", AgentMoodClassifier.classify(input(window: 1.0)).overtime)
check("idle past a full window is not overtime",
      !AgentMoodClassifier.classify(input(window: 1.0, lastActive: now - 5 * 3600)).overtime)
check("DeepSeek balance under $1 maps to exhausted", AgentMoodClassifier.deepSeekWindowEquivalent(balanceUSD: 0.5) >= 0.9)
check("DeepSeek balance of $0 maps to depleted", AgentMoodClassifier.deepSeekWindowEquivalent(balanceUSD: 0) >= 1)
check("DeepSeek balance under $5 maps to coffee", AgentMoodClassifier.deepSeekWindowEquivalent(balanceUSD: 3) == 0.75)
check("DeepSeek balance of $9 maps to fresh", AgentMoodClassifier.deepSeekWindowEquivalent(balanceUSD: 9) == 0)
check("last active hour is the latest non-empty bucket",
      AgentMoodClassifier.lastActiveHourEpoch([(epoch: 100, amount: 1), (epoch: 200, amount: 2), (epoch: 300, amount: 0)]) == 200)
check("parses ISO timestamps with milliseconds",
      AgentMoodClassifier.parseISO("2026-12-03T02:48:42.420Z").map { abs($0 - 1796266122.42) < 0.01 } ?? false)

print("\n\(failed == 0 ? "all passed" : "\(failed) failed")")
exit(failed == 0 ? 0 : 1)
