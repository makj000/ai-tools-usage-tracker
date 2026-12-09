# Warm-up Scheduler (`warmup/`)

Staggers the 5-hour windows of Claude Code, Codex and Antigravity by sending one tiny message per provider each morning, so the three providers never run dry together.

## Algorithm (`planWarmups`)

1. Read each provider's menu-bar JSON (`primary.startEpoch/endEpoch`, `updatedAt`). Data older than 2h is skipped.
2. `earliest = max(previous window end, 05:00 America/Los_Angeles)`. The previous window end is the proxy for how late the provider was used last night.
3. Providers that already started a window today (after 05:00, still active) count as warm.
4. Remaining providers are sorted by `earliest` ascending (latest-working last) and spaced at least `5h / n` apart (n = providers still eligible: 100 min for three, 2.5h for two), also from any already-warm provider.
5. Exhausted providers take no slot. A provider is exhausted when its weekly/third-party quota is at 100% (`secondary.pct >= 1`, until `secondary.endEpoch`) or a send failed with a 429 / `RESOURCE_EXHAUSTED` plus `Resets in XhYmZs` (stored as `paused[name]` in `state.json`, carried across days, so it is not retried until the reset). It is shown as `exhausted` in `HISTORY.md` and planned again once the reset time passes. A 5h-window-only exhaustion needs no special case: the window end is already the earliest time.

## Runtime

- `run_warmup.sh` via launchd every 15 min. Each run reads three small JSON files; cost is constant, independent of history.
- A warm-up fires only inside a 30 min lateness window after its planned time and before 11:00 LA; otherwise it is logged as missed and skipped for the day (no catch-up bursts after sleep). Sends are also kept at least min(gap, 100 min) apart using actual send times.
- Per provider: at most 2 attempts per day, 2h backoff, then "GIVING UP for today". State (`state.json`) is written atomically before and after every attempt.
- Dry run by default (logs only). Set `WARMUP_SEND=1` in the plist to send.
- Locked-down messages from the system temp dir: `claude -p hi --model haiku --no-session-persistence --strict-mcp-config --disable-slash-commands --tools ""`, `codex exec --ephemeral --skip-git-repo-check -s read-only hi`, `agy --mode plan -p hi`.
- Logs: `logs/warmup.log`, only plan (once a day), DUE, sent, failed and missed lines. Failures are logged with stderr and stdout, never swallowed.
- A provider whose window the user started manually before 05:00 is warmed at that window's end, so its slot can differ from the plan.

## Open verification

Whether each provider's window starts on the first message is only confirmed by the first real send after a window ends.

## History table

Each run records per provider: the window running at the first check of the day (proxy for last night's usage), the planned kick-off, the actual kick-off, and the first new window observed today (start/end). At date rollover the day is appended to `history.jsonl`; `HISTORY.md` (last 60 days, one row per day and agent) is regenerated every run. Review it periodically.
