# Claude Tracker — CLAUDE.md

## Versioning

- **Increment the patch version** (e.g. 2.2.0 -> 2.2.1) for each turn (each assistant response).
- **Increment the minor version** (e.g. 2.2.0 -> 2.3.0) for each command (each user prompt/request). Reset patch to 0 on minor bump.
- Version appears in two places — keep them in sync:
  - `package.json` `"version"` field
  - `claude/report.html` header span (the `v3.x.x` label)

## Project Overview

Claude Tracker is a self-hosted dashboard that tracks Claude Code usage, Claude Cowork scheduled-task activity, token consumption, and estimated API-equivalent costs. It runs entirely locally — a Python hook logs events, a Node.js build script processes Claude Code and Claude Cowork data, and a single HTML file renders everything in the browser.

## Architecture

```
~/.claude/settings.json   hooks: PreToolUse, PostToolUse, Notification, UserPromptSubmit
        |
        v
scripts/log_hook.py       Appends events to data/events.jsonl, triggers background rebuild
        |
        v
scripts/build.js          Reads transcripts + history + events, writes data.js
        |
        v
report.html + data.js     Static dashboard, open in any browser
```

### Data Flow

1. **Hooks** (`log_hook.py`): Claude Code fires hooks on tool use and prompt submission. The hook appends a JSON line to `data/events.jsonl` and kicks off `node scripts/build.js` in the background.
2. **Build** (`build.js`): Walks all Claude Code transcripts (`~/.claude/projects/*/sessions/*/transcript.jsonl`) and history (`~/.claude/history.jsonl`), and also reads Claude Cowork local-agent-mode session data from the desktop app's storage. Computes per-session, per-day, per-project token counts and costs. Detects rate limits and classifies extra-credit turns. Enriches history entries with cost data, merges Cowork runs into dashboard datasets, and synthesizes Cowork tool events for the Tool Usage tab. Outputs `data.js`.
3. **Dashboard** (`report.html`): Single-file HTML/CSS/JS. Loads `data.js` via script tag (cache-busted). Renders overview, token usage, and tool usage tabs, with Cowork scheduled tasks visually distinguished from Claude Code items.

## File Structure

```
claude-tracker/
  package.json              Version, scripts (build, watch, test)
  report.html               Single-file dashboard (HTML + CSS + JS)
  data.js                   Generated data file (gitignored)
  data/                     Runtime data directory
    config.json             Optional runtime config (extraPurchasedSeed, extraSpentOverride)
    events.jsonl            Hook event log (rotated at 10MB)
    events-*.jsonl          Rotated event files
  scripts/
    build.js                Build script — reads transcripts, writes data.js
    log_hook.py             Hook handler — logs events, triggers rebuild
    log_hook.sh             Legacy shell hook wrapper
  test/
    build.test.js           39 tests for build.js functions
    log_hook.test.py        7 tests for log_hook.py
  CLAUDE.md                 This file
```

## Key Design Decisions

### Dashboard Layout (report.html)

- **Header**: Title, version, absolute timestamp of data freshness, monthly cost total
- **Sidebar** (left, 280px):
  - Top Projects list — shows cost bar + `$X.XX` + `Xk in · Xk out` tokens (clickable: single-click = filter, double-click = jump to Token Usage tab); Claude Cowork projects are tinted and labeled `Scheduled`
  - Sessions list sorted by equiv. cost — shows cost, `Xk in · Xk out` tokens, and date (clickable = filter by session); Claude Cowork runs are tinted and labeled `Scheduled`
- **Main area** (right):
  - Filter bar (shown when any filter is active, with tag chips and reset button)
  - Three tabs: Overview, Token Usage, Tool Usage

#### Overview Tab

- **Top row** (two-column grid):
  - Left: Stat cards — Extra Credit Used, Today (equiv.), Input Tokens, Output Tokens, All-time Extra
  - Right: Usage Limits Estimate (window/daily/weekly/monthly bars) + Extra Credit Usage gauge
- **Chart**: Single dual-bar chart, last 14 days — amber bar = prompts (up), green bar = cost (up), red bar = extra credit (down from baseline); each series scaled independently to its own max; amber y-axis on the left, green y-axis on the right (top/mid/0 labels); red max label at bottom-left; clicking a day column filters by that day (whole column highlights, not individual bars)
- **Recent Prompts**: Searchable list with cost pills, turn counts, expand/collapse for per-turn details table; Claude Cowork scheduled tasks are labeled `Scheduled Task` and use a stronger purple treatment than standard Claude Code items

#### Token Usage Tab

- Token totals, per-project cost bars, per-day cost table; Cowork scheduled-task projects are labeled `Scheduled`

#### Tool Usage Tab

- Tool frequency grid, per-tool counts, and tool-event feed
- Includes synthesized Claude Cowork tool events from scheduled-task runs, labeled `Scheduled Task`

### Claude Cowork Integration

- `readCoworkSessions()` reads Claude Cowork scheduled-task runs from the desktop app's local-agent-mode storage
- Scheduled-task runs are merged into:
  - `history` for the main command feed
  - `tokens.sessions` for the sidebar session list
  - `tokens.projects` for project cost aggregation
  - `events` / `stats.toolCounts` via synthesized tool events for the Tool Usage tab
- Cowork items are identified with `isCowork` and rendered with `Scheduled` / `Scheduled Task` badges across the dashboard

### Timezone Handling

- All date/time logic uses **America/Los_Angeles** (PT) via `Intl.DateTimeFormat`
- `toLADate(isoStr)` — converts any ISO timestamp to LA date parts `{year, month, day, hour, ...}`; normalizes `hour: 24` (midnight quirk) to `0`
- `laEpoch(year, month, day, hour)` — converts an LA date+hour back to a UTC epoch ms; uses a modulo-aware diff `((laH - hour) % 24 + 24) % 24` (clamped to ±12h) to avoid the naive subtraction landing on the previous day when `hour = 0`
- `dailyCosts` and `hitDays` in `buildWindowUsage` use LA date (not UTC slice) to prevent post-5pm PT usage from leaking into the next calendar day
- `days` array and `todayKey` in `renderOverview` and `renderExtraGauge` use `laDateStr(new Date())` (client-side LA date) for the same reason

### Rate Limit Detection

- Scans transcripts for `error: "rate_limit"` entries
- Extracts window boundaries from reset-hour messages (e.g. "resets 1pm")
- Known reset hours: `[0, 4, 7, 13, 18, 23]` PT (derived from data)
- Uses binary search to classify turns as extra-credit (after a rate_limit hit in the same window)

### Usage Ceiling Estimation

- Collects cost-at-hit for each rate limit event per tier (window, daily, weekly, monthly)
- Uses **median** ceiling (robust against outliers like large compaction sessions)
- Deduplicates same-window retries
- **Window bar is segmented** — one slot per detected reset-hour for today (widths proportional to hours); fill = usage vs. median ceiling; past slots faded to 40%; current slot has blue outline + blue start-time label (`.win-current`); hover highlights start/end timestamps and shows usage % below each slot; falls back to plain `renderUsageBar` if `todayWindows` data is missing; **`isCurrent`/`isPast` computed client-side** (`winIsCurrent = ww.startHour === startHour`, `winIsPast = endHour !== 0 ? endHour <= nowHour : false`) so stale data.js never shows the wrong slot highlighted
- **Weekly window resets on Thursday mornings** — `weekKey()` in build.js groups dates into Thu–Wed weeks, keyed by the Thursday start date (YYYY-MM-DD format)
- **Weekly bar is segmented** — 7 equal slots (Thu–Wed), each showing that day's usage vs. the **daily ceiling** (not weekly); segment is full when the day's allotment is exhausted regardless of weekly budget remaining; current day has blue outline + label; past days faded to 40%; future days at 55%; overall weekly % shown in the header; tooltip shows `Day MM/DD: $X.XX / $Y.YY daily (Z%)`; **`isCurrent`/`isPast` computed client-side** (`wd.date === laDateStr(new Date())`) so stale data.js never highlights the wrong day
- **Daily bar is hidden** — daily estimated cap shown as inline text in the "Est. cap" row alongside the monthly spend
- **Monthly has no known ceiling** — shown as a plain number (no bar/percentage), blue text only

### Runtime Config (`data/config.json`)

Optional JSON file read by build.js on every build. Supported fields:
- `extraPurchasedSeed` — default purchased extra credit amount (number, USD); used as the `localStorage` fallback in `getExtraPurchased()` when the user hasn't set a value in the browser
- `extraSpentOverride` — override the transcript-derived `extraTotals.cost` (number, USD); useful when transcript detection undercounts actual extra credit charges
- `weeklyLimitSeed` — override the estimated weekly ceiling (number, USD); use to calibrate against the actual % shown on claude.ai's usage page: `weeklyLimitSeed = currentWeeklyUsage / claudeAiPct`; calibration history is tracked in memory (`project_weekly_calibration.md`) — always record old seed + weeklyUsage + claude.ai % before updating, to detect oscillation
- `windowLimitSeed` — override the median-derived per-window ceiling (number, USD); use when the median is stale (old rate-limit hits from when limits were higher): `windowLimitSeed = currentWindowUsage / claudeAiWindowPct`
- `usageCreditsBalance` — legacy manual snapshot of claude.ai's "Usage credits → Current balance" figure (number, USD). Avoid setting this unless the value is clearly labeled as manual; the menu-bar item should normally link to live usage via `usageCreditsUrl` instead of displaying a stale amount.
- `usageCreditsUrl` — URL opened when the Usage Credits menu-bar line is clicked; should point at the live Claude usage page (`https://claude.ai/settings/usage`), not a static Artifact. `reconciliationUrl` is still accepted as a legacy fallback.

### Credits & Resets (`accuracy/`)

Hourly browser-backed refresh for live credit balances, spend controls, and spendable usage-limit resets (the older accuracy-checker scripts `inspect.js`/`scrape.js`/`expected.js` were removed now that Claude, Codex, and Antigravity all read exact official percentages locally).

Codex menu-bar 5h usage is percentage-first and uses the same direction as Claude: `% used`. Use the official 5-hour usage-page value when present, normalized to used; otherwise show an estimated `% used (est.)` value whenever a 5h window anchor can be derived. Do not show token-only text for the Codex 5h row when a 5h window exists.

Codex 菜单栏的 5 小时用量必须优先显示百分比，并且和 Claude 使用同一个方向：`% used`。有官方 5 小时用量页数据时使用官方值，并统一转换成已用百分比；否则只要能推导出 5 小时窗口锚点，就显示估算的 `% used (est.)`。当 5 小时窗口存在时，不要在 Codex 5h 行只显示 token 文本。

- `lib/browser.js` — shared Playwright CDP/bundled browser attach helpers used by `credits.js` and `credits_control.js`. Before attaching it opens a blank tab over CDP if the debug Chrome has no open window, because Chrome refuses Playwright's attach (`Browser context management is not supported`) when every window is closed. Both scripts reuse a single dedicated background tab (`acquireScraperPage` / `parkScraperPage`, parked at `about:blank#ai-tools-usage-tracker` when idle, created via CDP `Target.createTarget` with `background: true` if absent) so they neither hijack user tabs nor pop foreground tabs up while browsing.
- **Debug Chrome runs headed**: `run_inspect.sh` and `run_credits_control.sh` start `launch_chrome.sh` with `ACCURACY_BACKGROUND=1` (using `open -g -n` with `about:blank#ai-tools-usage-tracker` so cold starts don't steal focus) and without `ACCURACY_HEADLESS`. Headless Chrome fails claude.ai's Cloudflare check and can't decrypt the profile's Keychain-encrypted cookies, which signs the profile out. Sign in once by running `./accuracy/launch_chrome.sh` manually (its own profile, no bookmarks) and keep it open or minimized. `launch_chrome.sh` waits up to 15 s for the CDP port before returning, and both run scripts append its output to `logs/credits.log`.
- **Security note**: CDP port 9222 on 127.0.0.1 has no authentication, so any local process can drive the signed-in claude.ai, platform.claude.com (including spend controls) and chatgpt.com sessions in the debug Chrome.
- `credits.js` — run hourly by `com.ai-tools-usage-tracker.accuracy.plist` (`accuracy/run_inspect.sh`); refreshes Claude Usage credits, API credits, and spendable "Limit resets" for Claude and Codex into `~/.claude/claude-credits.json` (`resets.{claude,codex}` as `{available, expiries (epoch s), asOf, status}`). Failed scrapes keep the last good values with their old `asOf` and a non-ok `status`.
- `credits_control.js` / `run_credits_control.sh` — applies on-demand spend-control edits (usage-credits switch, monthly cap, API monthly cap) from the Claude menu bar section.
- **Gitignored**: `accuracy/{node_modules,snapshots,state.json,history.jsonl,.browser-profile}`.

### Debug Assistant (`debug/`)

On-demand bug fixing from the menu bar's hover popover — no terminal needed. Click "Debug Issue"; it tries to find and fix the problem itself first, and only asks you to describe it if it can't tell what's wrong.

- `inspect.js` — orchestrator: picks whichever CLI (`claude` or `codex`) has more headroom left in its current 5-hour window (read from `~/.claude/claude-tracker-menubar.json` / `~/.codex/codex-tracker-menubar.json`, via `pickAgent()` in `lib/paths.js`), builds a prompt from recent `claude/data/events.jsonl`, `git status`, and both providers' menu-bar JSON, invokes the picked agent scoped to this repo, and writes the verdict to `status.json`. Flags: `--description "..."`, `--mock-agent <verdict.json>` (test hook).
- `prompt.md` — agent instructions: investigate first without a description (must say `needs_description` rather than guess), fix minimally and scoped, verify with the relevant test suite, revert on failure, leave successful fixes **uncommitted** for the user to review, emit a strict JSON verdict.
- **Agent invocation is scoped, not `--dangerously-skip-permissions`**: `claude` gets an explicit `--allowedTools` allowlist (read/edit/write + `node`/`npm test`/`swift build`/`git diff`/`git status`/`git checkout`); `codex` runs `-s workspace-write` with `--output-last-message` for structured output.
- **Menu bar surface** (`menubar/Sources/main.swift`): hover popover shows a result row (`DebugStatus.resultTitle()`, click opens `last-diff.txt`) plus a "Debug Issue" / "Investigating…" / "Describe the bug…" action button (`debugActionTapped`); `needs_description` pops an `NSAlert` text field and re-runs with `--description`.
- **Gitignored**: `debug/{status.json,history.jsonl,last-diff.txt,.codex-last-message.txt}`.

### Menu Bar Avatars (`menubar/Sources/AgentMood.swift`, `AvatarView.swift`, `main.swift`)

The menu bar item has two display modes, toggled with an SF Symbol icon button ("Show Avatars" / "Show Bars") alongside an `ⓘ Moods` legend badge in the hover popover and persisted in `UserDefaults` (`avatarMode`, default **on**). In avatars mode `CombinedBarView` hides the 4 legacy horizontal bar rows and renders each provider card around its avatar slot (vertical 5h wave bar + optional face + mood prop + vertical weekly wave bar) inside a full-height opaque white card with a full 2pt rounded border in the agent's color (`drawAvatarBorder`; Antigravity uses four Google quadrant colors), while DeepSeek keeps its 24h pricing clock beside its face/mood prop inside a matching 2pt indigo border. Avatar cards have a fixed width, so the hover popover hides the `Width` slider in avatars mode. In bars-only mode ("Show Bars") cards show the 4 horizontal bar rows (and DeepSeek's 24h clock) sized by the Width slider with `2.5pt` left/right colored side borders (Antigravity splits them into four Google quadrant colors).

- **Wide hatless/footless sprite (`23×14`)**: omits hats/antennas and feet so the face (`14×13`) and dedicated right-side mood prop (`8×14`) fill nearly the full menu bar height (capped at `28pt` on tall notched displays). Each agent is identified by card position + body color (Claude terracotta, Codex blue, Antigravity 4-color Google quadrants, DeepSeek indigo).
- **Avatar slot layout** (`avatarLayout`, `drawAvatarBars`, `drawWaveBar`, `AgentSprite.drawParts`): left to right, a 4pt vertical 5h wave bar, the optional face scaled to `avatarFaceScale` (0.78), the mood prop (the right half: laptop, battery, Zz, star, ...), then a 4pt vertical weekly wave bar. Both bars span the card inside `avatarInsetY` (3pt inset from top/bottom), while each mood prop is fitted to its tight pixel bounds (`AgentSprite.propBounds`) inside `propInnerHeight` (`barHeight - avatarBorderWidth * 2`, border-to-border full interior height) and `propSlotWidth` (`ceil(propInnerHeight * 0.85 * scale)`), centered with square pixels so tall props (laptop, battery, coffee, Zz, `?`, overtime) always take the full card height. Faces are hidden by default (`UserDefaults` `showFaces`, toggled by the popover's Show Faces / Hide Faces button). DeepSeek shows its 24h pricing clock beside its face/full-height prop, no wave bars.
- **Wave bars** (`drawWaveBar`, pure helpers in `PaceBar.swift`): each bar merges "% used" and "% time elapsed" into one. The filled length is % used, drawn as an area chart growing upward from the bottom, with its thickness measured from the left edge, follows hourly cost from `weeklySpark.hourly` since the window/week started (`PaceBar.activity` + `PaceBar.thickness`, 30%–100% of the bar, flat when there is no data). Fill color is traffic-light pace (`PaceBar.level`): green when usage ≤ time, yellow up to 15 points ahead, red beyond that or at ≥ 95% used; same scheme for every agent. Time elapsed is a 1pt dark tick across the bar at its position, overhanging the bar by 1pt on each side (`timeTickOverhang`) so it reads as a separate marker.
- **Mood classification & visuals** (`AgentMoodClassifier.classify`, pure and unit-tested), in priority order:
  - `ghost` (`updatedAt` missing or > 2h stale): faded translucent gray startled face + `?`
  - `depleted` (5h or weekly at 100%, DeepSeek balance ≤ $0): strongly desaturated, slumped closed-eye face + empty unplugged battery whose outline blinks red (with the overtime badge, a short battery under the badge)
  - `exhausted` (5h 90–99%, DeepSeek < $1): desaturated `X X` frown face + blinking low red battery
  - `coffee` (5h ≥ 70%, DeepSeek < $5): heavy-lidded face + brown coffee mug with handle and rising steam
  - `recharged` (5h started < 20m ago and < 10% used): gleaming smile + 100% full emerald-green charging battery with pulsing bolt
  - `busy` (latest non-empty hourly bucket < 2h ago): black-rimmed coder glasses looking at a live-typing dark-screen laptop
  - `sleepy` (no activity ≥ 3h): flat closed `- -` eyes + yawn `o` + floating dark-indigo `Z/z`
  - `energetic` (otherwise): curved `^ ^` eyes + white-toothed grin + chunky gold 5-point star (hops on alt frame)
- **Overlays**: pink/white forehead bandage when weekly usage is ≥ 85%; yellow/black `!` overtime badge stacked above the battery when busy at 100% window or weekly quota.
- **Visual mood legend tooltip (`HoverTooltipPanel`, `AgentSpritePreviewView`)**: hovering over the `Show Bars`/`Show Avatars` button or `ⓘ Moods` badge displays a non-activating floating panel clamped to the active monitor's `visibleFrame` (supporting multi-monitor negative coordinates), rendering each of the 8 moods and 2 overlays using neutral outline-only (`AgentKind.outline`) transparent-face sprites next to bilingual Chinese + English descriptions.
- **Overflow auto-fit (`MenuBarFitPlanner`)**: when no wide non-notched external display (`≥1280pt`, non-built-in) is connected, monitors window visibility/occlusion and `auxiliaryTopRightArea` notch clipping, stepping down bar width then avatar scale across 5 tiers (and clearing stale `NSStatusItem Preferred Position` keys if still clipped) without modifying the user's saved `barItemWidth` slider preference; automatically restores full size when a wide external monitor is connected or when unclipped occlusion returns with enough headroom (`restoreAutoFitIfRoom`, 15s cooldown).
- **Inputs & animation**: reads existing menu-bar JSON (`primary`/`secondary`, `primary.startEpoch`, `weeklySpark.hourly`; DeepSeek balance + `usage.hourly`). Two animation frames flipped by a 1s timer while avatars mode is on.

### History Enrichment (server-side)

- `enrichHistory()` matches `history.jsonl` entries to transcript prompt buckets by `(sessionId, textPrefix)`
- Attaches cost, turn count, token counts, turn-level details to each history entry
- Per-key queues handle duplicate prompt text within a session

### Filters

- Project, day, session filters — all persisted in localStorage
- Charts, prompts list, and sidebar all react to active filters

### Extra Credit Tracking

- Manual purchase entry via localStorage (`claude-tracker-extraPurchased`)
- Balance = purchased - consumed, with add/reset buttons
- Daily extra credit charges shown as downward red bars in the Activity & Cost chart (bottom half, 40px section); scaled independently to their own max; red max label on bottom-left y-axis
- **Fable 5 usage is always classified as extra credit** (`build.js`'s `isExtraCredit` check ORs in `FABLE_MODEL_RE.test(model)`): as of 2026-07-21, claude.ai bills all Fable 5 usage from the account's pay-as-you-go "Usage credits" balance (Settings → Usage → Usage credits) rather than counting it against a separate weekly plan quota. There is no longer a distinct "Fable 5 weekly limit" line on claude.ai, so the dashboard no longer tracks one either — the previous `fableWeekly`/`fableWeeklyLimitSeed`/tertiary-menubar-metric machinery was removed. Fable spend now just flows into the existing extraTotals/Extra Credit gauge like any other overage usage

## Commands

```bash
npm run build     # One-shot build of data.js
npm run watch     # Rebuild on file changes
npm test          # Run all tests (39 JS + 7 Python)
```

## Testing

- `test/build.test.js`: Tests for getPricing, calcCost, zeroCounts/addCounts, slugToPath, isRealPrompt, extractPromptText, enrichHistory, readJsonl
- `test/log_hook.test.py`: Tests for event writing, appending, empty stdin, invalid JSON, UserPromptSubmit, file rotation
- `menubar/test/pace-bar.test.js`: compiles `PaceBar.swift` with `menubar/test/pace_bar/main.swift` via `swiftc` and checks pace levels, activity bucket selection, and wave thickness
- `menubar/test/avatar-mood.test.js`: compiles `AgentMood.swift` with `menubar/test/avatar_mood/main.swift` via `swiftc` and checks each mood threshold, accessories, and DeepSeek balance mapping

Both test files use lightweight custom test harnesses (no external dependencies).

## Exports (build.js)

When required as a module (not run as main), build.js exports:
`getPricing, calcCost, zeroCounts, addCounts, slugToPath, isRealPrompt, extractPromptText, enrichHistory, readJsonl, toLADate`
