import Foundation

var failures = 0
func check(_ name: String, _ condition: Bool) {
    print(condition ? "  PASS  \(name)" : "  FAIL  \(name)")
    if !condition { failures += 1 }
}

check("behind time is good", PaceBar.level(used: 0.30, time: 0.62) == .good)
check("equal to time is good", PaceBar.level(used: 0.50, time: 0.50) == .good)
check("slightly ahead is warn", PaceBar.level(used: 0.56, time: 0.48) == .warn)
check("15 points ahead is still warn", PaceBar.level(used: 0.65, time: 0.50) == .warn)
check("well ahead is bad", PaceBar.level(used: 0.85, time: 0.45) == .bad)
check("nearly exhausted is bad even late in the window", PaceBar.level(used: 0.96, time: 0.99) == .bad)
check("unknown time is good below 95%", PaceBar.level(used: 0.70, time: nil) == .good)

let buckets: [(epoch: Double, cost: Double)] = [(7200, 3), (0, 1), (3600, 2), (10800, 9)]
check("activity keeps overlapping buckets oldest first", PaceBar.activity(buckets: buckets, start: 1800, end: 7200) == [1, 2, 3])
check("activity is empty without a window start", PaceBar.activity(buckets: buckets, start: nil, end: 7200).isEmpty)
check("activity clamps negative costs", PaceBar.activity(buckets: [(0, -2)], start: 0, end: 10) == [0])

check("no activity gives full thickness", PaceBar.thickness([], at: 0.5) == 1)
check("all-zero activity gives full thickness", PaceBar.thickness([0, 0], at: 0.5) == 1)
check("peak bucket is full thickness", PaceBar.thickness([0, 4], at: 1) == 1)
check("idle bucket is minimum thickness", PaceBar.thickness([0, 4], at: 0) == PaceBar.minThickness)
check("interpolates between buckets", abs(PaceBar.thickness([0, 4], at: 0.5) - 0.65) < 1e-9)

exit(failures == 0 ? 0 : 1)
