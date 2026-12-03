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
