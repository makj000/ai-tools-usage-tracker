# Agentic Tool Usage Tracker

A self-hosted dashboard that tracks Claude Code, OpenAI Codex, and Google Antigravity activity. It processes local transcripts, histories, quota signals, token consumption, and estimated API-equivalent costs.

Also includes a native macOS menu bar app showing live usage bars for all providers.

<img width="1400" alt="Claude Tracker — Overview tab" src="screenshots/claude-overview.png">

## Features

- Per-session and per-project token/cost breakdown
- Rate limit detection and usage window estimation
- Extra credit tracking
- Tool usage frequency (Claude Code)
- Claude Cowork scheduled-task integration
- Antigravity prompt, conversation, project, storage, and weekly quota tracking
- Native macOS menu bar widget with usage bars for Claude, Codex, and Antigravity
- Live credit balances and remaining usage-limit resets read from the official usage pages

## Screenshots

### Claude Dashboard

<img width="1400" alt="Claude Tracker — Cost &amp; Tokens tab" src="screenshots/claude-cost-tokens.png">

<img width="1400" alt="Claude Tracker — Tool Usage tab" src="screenshots/claude-tool-usage.png">

### Codex Dashboard

<img width="1400" alt="Codex Tracker dashboard" src="screenshots/codex-overview.png">

### Menu Bar

<img width="400" alt="Menu bar app — Claude and Codex usage" src="screenshots/menubar-dropdown.png">

## Prerequisites

- macOS (menu bar app requires macOS 13+)
- [Node.js](https://nodejs.org/) (v18+) — `brew install node`
- Python 3 — included with macOS or `brew install python`
- Swift toolchain — included with Xcode or `xcode-select --install` (menu bar only)
- Claude Code CLI

## Installation

### 1. Clone the repo

```bash
git clone https://github.com/your-username/ai-tools-usage-tracker.git
cd ai-tools-usage-tracker
```

### 2. Wire up Claude Code hooks

Add the following to `~/.claude/settings.json` (merge with any existing hooks):

```json
{
  "hooks": {
    "PreToolUse":      [{"matcher": "", "hooks": [{"type": "command", "command": "python3 /path/to/ai-tools-usage-tracker/claude/scripts/log_hook.py"}]}],
    "PostToolUse":     [{"matcher": "", "hooks": [{"type": "command", "command": "python3 /path/to/ai-tools-usage-tracker/claude/scripts/log_hook.py"}]}],
    "Notification":    [{"matcher": "", "hooks": [{"type": "command", "command": "python3 /path/to/ai-tools-usage-tracker/claude/scripts/log_hook.py"}]}],
    "UserPromptSubmit":[{"matcher": "", "hooks": [{"type": "command", "command": "python3 /path/to/ai-tools-usage-tracker/claude/scripts/log_hook.py"}]}]
  }
}
```

Replace `/path/to/ai-tools-usage-tracker` with the actual path.

### 3. Build the dashboard data

```bash
npm run build
```

Then open `claude/report.html`, `codex/report.html`, or `antigravity/report.html` in your browser.

### 4. (Optional) Build and run the menu bar app

```bash
npm run menubar:build
npm run menubar
```

Or install as a launch agent so it starts automatically at login:

```bash
./install_launch_agent.sh
```

## Usage

```bash
npm run build          # One-shot build of all dashboards
npm run watch:claude   # Auto-rebuild Claude dashboard on file changes
npm test               # Run all tests
npm run menubar        # Start menu bar app (must be built first)
npm run menubar:build  # Build menu bar app
npm run menubar:restart # Restart the launchd-managed menu bar app
```

Open any provider's `report.html` in a browser after building.

## Configuration

Copy the example config (optional) to tune estimates:

```bash
cp claude/data/config.example.json claude/data/config.json
```

```json
{
  "plan": "pro",
  "extraPurchasedSeed": null,
  "extraSpentOverride": null,
  "weeklyLimitSeed": null,
  "windowLimitSeed": null
}
```

| Field | Description |
|---|---|
| `plan` | Your Claude plan: `"pro"`, `"max5x"`, or `"max20x"` — sets default usage ceilings |
| `extraPurchasedSeed` | Default extra credit purchased (USD), used as browser localStorage fallback |
| `extraSpentOverride` | Override transcript-derived extra credit spend (USD) |
| `weeklyLimitSeed` | Override estimated weekly ceiling (USD) |
| `windowLimitSeed` | Override estimated per-window ceiling (USD) — auto-calibrated too |

## Credits & usage-limit resets

`accuracy/credits.js` reads live credit balances, spend limits, and how many
spendable usage-limit resets are left for Claude and Codex from the official
pages, and writes them to `~/.claude/claude-credits.json` for the menu bar.
It also keeps the Codex 5-hour countdown (`resets.codex.fiveHour`), which the
Codex menu bar row uses for its reset time while that capture is under 2 hours
old and the reset is still ahead; otherwise it falls back to its local estimate.
It attaches over CDP to a dedicated, headed debug Chrome (`accuracy/launch_chrome.sh`,
profile `accuracy/.chrome-cdp-profile`).

One-time setup:

```bash
cd accuracy && npm i && cd ..
./accuracy/launch_chrome.sh   # sign into claude.ai, platform.claude.com and chatgpt.com in that window
./install_launch_agent.sh     # installs the menu-bar, credits and advisor launch agents
```

Keep the debug Chrome window open (minimizing is fine). Run a refresh manually with
`node accuracy/credits.js`. The launch agent (`com.ai-tools-usage-tracker.accuracy`)
runs `accuracy/run_inspect.sh` hourly and logs to `logs/credits.log`.

## Architecture

```
~/.claude/settings.json   hooks: PreToolUse, PostToolUse, Notification, UserPromptSubmit
        |
        v
claude/scripts/log_hook.py    Appends events to data/events.jsonl, triggers rebuild
        |
        v
claude/scripts/build.js       Reads transcripts + history + events, writes data.js
        |
        v
claude/report.html + data.js  Static dashboard, open in any browser
```

## Tests

```bash
npm test
```

39 JS tests (`claude/test/build.test.js`) + 7 Python tests (`claude/test/log_hook.test.py`).

## License

MIT
