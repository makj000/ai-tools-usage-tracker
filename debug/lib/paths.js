/**
 * Shared paths and the agent-selection helper for the on-demand debug assistant.
 */
const os = require("os");
const path = require("path");

const DEBUG_DIR = path.dirname(__dirname);
const REPO_ROOT = path.dirname(DEBUG_DIR);

// Per-provider home dirs the Swift menu bar reads from (main.swift:1764-1775).
const CLAUDE_DIR = path.join(os.homedir(), ".claude");
const CODEX_DIR = path.join(os.homedir(), ".codex");

const PROMPT_PATH = path.join(DEBUG_DIR, "prompt.md");
const STATUS_PATH = path.join(DEBUG_DIR, "status.json");
const HISTORY_PATH = path.join(DEBUG_DIR, "history.jsonl");
const DIFF_PATH = path.join(DEBUG_DIR, "last-diff.txt");

const CLAUDE_MENUBAR_JSON = path.join(CLAUDE_DIR, "claude-tracker-menubar.json");
const CODEX_MENUBAR_JSON = path.join(CODEX_DIR, "codex-tracker-menubar.json");
const EVENTS_PATH = path.join(REPO_ROOT, "claude", "data", "events.jsonl");
const ACCURACY_HISTORY_PATH = path.join(REPO_ROOT, "accuracy", "history.jsonl");

/**
 * Pick which CLI should handle this debug pass: whichever provider has more
 * headroom left in its current 5-hour window (the constraint that actually
 * blocks running a task right now). Falls back to whichever binary is
 * actually installed, and to "claude" as the tie-break default.
 */
function pickAgent({ claudeAvailable, codexAvailable, claudeWindowPct, codexWindowPct }) {
  if (!claudeAvailable && !codexAvailable) return "claude"; // fail loudly with a clear error
  if (!claudeAvailable) return "codex";
  if (!codexAvailable) return "claude";
  const claudeHeadroom = Number.isFinite(claudeWindowPct) ? 1 - claudeWindowPct : 0.5;
  const codexHeadroom = Number.isFinite(codexWindowPct) ? 1 - codexWindowPct : 0.5;
  return codexHeadroom > claudeHeadroom ? "codex" : "claude";
}

module.exports = {
  DEBUG_DIR,
  REPO_ROOT,
  CLAUDE_DIR,
  CODEX_DIR,
  PROMPT_PATH,
  STATUS_PATH,
  HISTORY_PATH,
  DIFF_PATH,
  CLAUDE_MENUBAR_JSON,
  CODEX_MENUBAR_JSON,
  EVENTS_PATH,
  ACCURACY_HISTORY_PATH,
  pickAgent,
};
