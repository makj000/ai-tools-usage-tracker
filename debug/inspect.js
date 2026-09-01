#!/usr/bin/env node
/**
 * inspect.js — one on-demand debug cycle, triggered by the menu bar's
 * "Debug Issue" button (menubar/Sources/main.swift, runDebugCheck).
 *
 *   node inspect.js                              auto-investigate, no description
 *   node inspect.js --description "..."          investigate with a user-supplied description
 *   node inspect.js --mock-agent verdict.json     skip the CLI, inject a verdict (testing)
 *
 * Picks whichever of `claude` / `codex` has more headroom left in its current
 * 5-hour window (see lib/paths.js pickAgent), invokes it read-write-scoped
 * against this repo, and writes the verdict to status.json for the menu bar
 * to read. Fixes are left uncommitted for the user to review.
 */
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const {
  REPO_ROOT, PROMPT_PATH, STATUS_PATH, HISTORY_PATH, DIFF_PATH,
  CLAUDE_MENUBAR_JSON, CODEX_MENUBAR_JSON, EVENTS_PATH, ACCURACY_HISTORY_PATH,
  pickAgent,
} = require("./lib/paths");

const args = process.argv.slice(2);
const descIdx = args.indexOf("--description");
const DESCRIPTION = descIdx >= 0 ? args[descIdx + 1] : null;
const mockIdx = args.indexOf("--mock-agent");
const MOCK_AGENT = mockIdx >= 0 ? args[mockIdx + 1] : null;

function log(...a) { console.log("[debug]", ...a); }

function readJsonSafe(p, fallback = null) {
  try { return JSON.parse(fs.readFileSync(p, "utf8")); } catch { return fallback; }
}

function tail(p, n) {
  try {
    return fs.readFileSync(p, "utf8").split("\n").filter(Boolean).slice(-n).join("\n");
  } catch { return ""; }
}

function gitStatus() {
  try { return execFileSync("git", ["status", "--porcelain"], { cwd: REPO_ROOT, encoding: "utf8" }); }
  catch { return ""; }
}

function binExists(bin) {
  try { execFileSync("which", [bin], { encoding: "utf8" }); return true; }
  catch { return false; }
}

function buildPrompt() {
  const tmpl = fs.readFileSync(PROMPT_PATH, "utf8");
  const ctx = {
    USER_DESCRIPTION: DESCRIPTION,
    RECENT_EVENTS: tail(EVENTS_PATH, 40),
    RECENT_ACCURACY_HISTORY: tail(ACCURACY_HISTORY_PATH, 5),
    GIT_STATUS: gitStatus(),
    MENUBAR_JSON: {
      claude: readJsonSafe(CLAUDE_MENUBAR_JSON),
      codex: readJsonSafe(CODEX_MENUBAR_JSON),
    },
  };
  return `${tmpl}\n\n---\n## Run context\n\n\`\`\`json\n${JSON.stringify(ctx, null, 2)}\n\`\`\`\n`;
}

function extractJsonObject(text) {
  if (!text) return null;
  const start = text.indexOf("{");
  const end = text.lastIndexOf("}");
  if (start < 0 || end <= start) return null;
  for (let s = start; s >= 0 && s <= end; s = text.indexOf("{", s + 1)) {
    try { return JSON.parse(text.slice(s, end + 1)); } catch { /* try next opening brace */ }
  }
  return null;
}

// Unattended runs can't answer permission prompts, so both agents get an
// explicit scoped allowlist rather than full/dangerous access: read + edit +
// run tests/build within this repo, plus the git commands needed to verify
// and revert. Nothing broader.
const CLAUDE_TOOLS = [
  "Read", "Glob", "Grep", "Edit", "Write",
  "Bash(node *)", "Bash(npm test*)", "Bash(npm run *)", "Bash(swift build*)",
  "Bash(git diff*)", "Bash(git status*)", "Bash(git checkout *)",
].join(",");

function runClaude(prompt) {
  const cliArgs = ["-p", prompt, "--output-format", "json", "--allowedTools", CLAUDE_TOOLS];
  const raw = execFileSync("claude", cliArgs, {
    cwd: REPO_ROOT, encoding: "utf8", maxBuffer: 64 * 1024 * 1024, timeout: 1000 * 60 * 15,
  });
  // --output-format json wraps the result; the verdict is inside .result.
  const env = extractJsonObject(raw);
  const inner = env && typeof env.result === "string" ? extractJsonObject(env.result) : null;
  return inner || (env && env.status ? env : null);
}

function runCodex(prompt) {
  const lastMsgPath = path.join(path.dirname(STATUS_PATH), ".codex-last-message.txt");
  const cliArgs = [
    "exec", prompt,
    "-C", REPO_ROOT,
    "-s", "workspace-write",
    "--output-last-message", lastMsgPath,
    "--skip-git-repo-check",
  ];
  execFileSync("codex", cliArgs, {
    encoding: "utf8", maxBuffer: 64 * 1024 * 1024, timeout: 1000 * 60 * 15,
  });
  const lastMsg = fs.readFileSync(lastMsgPath, "utf8");
  return extractJsonObject(lastMsg);
}

function runAgent(agentKey, prompt) {
  if (MOCK_AGENT) {
    log("--mock-agent: reading verdict from", MOCK_AGENT);
    return readJsonSafe(path.resolve(MOCK_AGENT));
  }
  log(`invoking ${agentKey}…`);
  try {
    return agentKey === "codex" ? runCodex(prompt) : runClaude(prompt);
  } catch (e) {
    log(`${agentKey} invocation failed:`, e.message);
    return { status: "error", summary: `${agentKey} invocation failed`, notes: e.message };
  }
}

function writeDiff() {
  try {
    const diff = execFileSync("git", ["diff"], {
      cwd: REPO_ROOT, encoding: "utf8", maxBuffer: 32 * 1024 * 1024,
    });
    fs.writeFileSync(DIFF_PATH, diff || "(no uncommitted changes)");
  } catch (e) {
    fs.writeFileSync(DIFF_PATH, `(could not compute diff: ${e.message})`);
  }
}

function main() {
  const claudeData = readJsonSafe(CLAUDE_MENUBAR_JSON);
  const codexData = readJsonSafe(CODEX_MENUBAR_JSON);
  const agentKey = MOCK_AGENT ? "claude" : pickAgent({
    claudeAvailable: binExists("claude"),
    codexAvailable: binExists("codex"),
    claudeWindowPct: claudeData?.window?.pct,
    codexWindowPct: codexData?.window?.pct,
  });

  const prompt = buildPrompt();
  const verdict = runAgent(agentKey, prompt) || { status: "error", summary: "no verdict returned" };

  writeDiff();
  const now = new Date().toISOString();
  const out = {
    checkedAt: now,
    agent: agentKey,
    status: verdict.status || "error",
    summary: verdict.summary || verdict.notes || null,
    filesChanged: verdict.filesChanged || [],
    testsPassed: verdict.testsPassed ?? null,
    notes: verdict.notes || null,
    diffPath: DIFF_PATH,
  };
  fs.writeFileSync(STATUS_PATH, JSON.stringify(out, null, 2));
  fs.appendFileSync(
    HISTORY_PATH,
    JSON.stringify({ at: now, agent: agentKey, description: DESCRIPTION, ...out }) + "\n"
  );
  log(`verdict: ${out.status} (agent=${agentKey})${out.summary ? " — " + out.summary : ""}`);
  if (out.status === "error") process.exitCode = 1;
}

main();
