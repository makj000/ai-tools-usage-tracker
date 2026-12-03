# 2026-12-02 — Menu bar avatars

## Requests
- Kejia: visualize the four agents (Claude Code, Codex, Antigravity, DeepSeek) as avatars in the menu bar — "some are energetic, some are kind of a little sleepy because they haven't been working for a while, and some are drinking coffee because they are exhausted."
- Chose D1: hand-made 16×16 pixel sprites (over emoji combos and minimal blob faces).
- Chose B1: a toggle between bars and avatars, keeping both (over replacing bars, or showing both side by side).

## Decisions
- Activity (busy/sleepy) is derived from the existing hourly buckets (`weeklySpark.hourly`, DeepSeek `usage.hourly`) instead of adding a `lastActivityAt` field to the build scripts.
- DeepSeek mood follows its USD balance: < $1 exhausted, < $5 coffee.
- Original characters in each provider's colour, not official logos.
- Animation is two frames on a 1s timer, only while avatars mode is on.

## Result
- `menubar/Sources/AgentMood.swift`, `menubar/Sources/AvatarView.swift`, wiring in `main.swift` and `DeepSeekStatusController.swift`; "Show Avatars" / "Show Bars" button in the hover popover.
- Tests: `menubar/test/avatar-mood.test.js` (20 checks). Design doc: CLAUDE.md "Menu Bar Avatars".
- Status: built and tested; not committed.

## Follow-up ideas (not built)
- "Pick me": the agent with the most headroom raises a hand.
- Alarm clock showing when an exhausted agent wakes up (reset), plus a wake-up notification.
- Click an avatar to open its usage page.

## Follow-up request (2026-12-02 21:5x)
- Kejia: "默认显示小人模式。小人需要白色底儿，看得更清楚。小人可以再放大一点吗？小人模式下也是要显示进度条的，把进度条放在每个小人的左边"
- Result: avatars mode is now the default; each column is the bar card (or DeepSeek clock) followed by a square white tile with the sprite, scaled to card height (16pt → about 20pt on a 22pt bar), pixels snapped to device pixels. The separate `AvatarStripView` was removed; `CombinedBarView` draws both.
- Found: the item is now about 148pt wide, and on the built-in notch display there is only about 104pt free right of the notch, so macOS hides it there. It shows on the external display. Open question to Kejia on how to make room.

## Follow-up request (2026-12-02 22:03)
- Kejia: "Anti-gravity 不要用紫色吧，可不可以用四色混混色的？"
- Result: the Antigravity body is split into four quadrants matching its card border (blue top-left, green top-right, yellow bottom-right, red bottom-left); outlines are darker shades of each.
- Still open: how to fit the wider item on the built-in notch display (6a hide other icons / 6b narrower bars / 6c avatars only on the built-in screen).
