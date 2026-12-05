# 2026-12-04 — Wave pace bars, agent borders, compact avatar cards

## Requests and decisions
- Merged each avatar slot's 5h and weekly bar pairs into a single vertical 5h wave bar and a single horizontal weekly wave bar whose thickness follows hourly activity from `weeklySpark.hourly`, colored with a uniform traffic-light pace scheme across all agents (green when usage ≤ time, yellow up to 15 pts ahead, red beyond that or at ≥ 95% used).
- Added a full 2pt rounded agent-color border around every card in avatar mode (Antigravity uses 4 Google quadrants; DeepSeek uses indigo) so agents remain identifiable even on fresh windows.
- Tried per-agent time markers (clock / hourglass / pie) in v3.132.0; too small to read at menu bar size, so replaced them with a unified 1pt dark-gray time tick overhanging the bar by 1pt on each side.
- Hid the 4 legacy horizontal bars in avatar mode so cards wrap around their wave bars and mood props (DeepSeek keeps its 24h pricing clock + mood prop), while keeping "Show Bars" mode intact.
- Reconnected the popover `Width` slider (`10`–`120`) in avatar mode so dragging it stretches each provider card and its horizontal weekly wave bar (`+0` to `+110pt` across the provider cards) while centering the face/mood prop above it.
- Tried 6pt wave bars and then trimmed them back to 4pt (`sideBarWidth = 4`, `weeklyBarHeight = 4`) to leave more room for the mood prop icons.

## Result
- Added `menubar/Sources/PaceBar.swift` (pure helpers for pace level, activity bucket extraction, and wave thickness) plus `menubar/test/pace-bar.test.js` and `menubar/test/pace_bar/main.swift` (fixed floating-point boundary tolerance at exactly 15 pts ahead).
- Updated `menubar/Sources/main.swift`, `menubar/test/hover-layout.test.js`, and `CLAUDE.md` (Menu Bar Avatars section).
- Full `npm test` passed; release menu bar app built and restarted on v3.136.0; committed and pushed as v3.137.0.

## Open follow-ups
- 2026-12-04: Kejia approved adding a `depleted` mood for a future session: shown when the 5h or weekly limit is at 100%, ranked above `exhausted` (which then means 90-99%). Proposed look: slumped asleep next to an unplugged battery, with time until reset. Implemented 2026-12-04 in v3.138.0 (no time-until-reset text: too small for the pixel sprite).
- Cold-start path (debug Chrome quit, then the hourly credits job relaunches it headed) not yet observed live.
