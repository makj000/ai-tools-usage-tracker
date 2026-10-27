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

// execFileSync's default Error.message echoes the full argv, including our
// multi-KB prompt, so keep persisted failures short.
function shortError(e) {
  const stderr = e.stderr ? e.stderr.toString().trim() : "";
  const stdout = e.stdout ? e.stdout.toString().trim() : "";
  return stderr || stdout || e.message;
}

function detectRetryableInvocationFailure(e) {
  const stdout = e.stdout ? e.stdout.toString() : "";
  const env = extractJsonObject(stdout);
  if (env && env.api_error_status === 429) return env.result || "rate limit hit";
  const combined = `${stdout} ${e.stderr ? e.stderr.toString() : ""}`;
  if (/session limit|rate limit|usage limit|not logged in|please run \/login/i.test(combined)) {
    return (env && env.result) || "agent unavailable";
  }
  return null;
}

function runClaude(prompt) {
  const cliArgs = ["-p", "--output-format", "json", "--allowedTools", CLAUDE_TOOLS];
  let raw;
  try {
    raw = execFileSync("claude", cliArgs, {
      cwd: REPO_ROOT, input: prompt, encoding: "utf8",
      maxBuffer: 64 * 1024 * 1024, timeout: 1000 * 60 * 15,
    });
  } catch (e) {
    const retryableMsg = detectRetryableInvocationFailure(e);
    const err = new Error(retryableMsg ? `claude: ${retryableMsg}` : shortError(e));
    err.retryable = !!retryableMsg;
    throw err;
  }
  // --output-format json wraps the result; the verdict is inside .result.
  const env = extractJsonObject(raw);
  const inner = env && typeof env.result === "string" ? extractJsonObject(env.result) : null;
  return inner || (env && env.status ? env : null);
}

function runCodex(prompt) {
  const lastMsgPath = path.join(path.dirname(STATUS_PATH), ".codex-last-message.txt");
  const cliArgs = [
    "exec",
    "-C", REPO_ROOT,
    "-s", "workspace-write",
    "--output-last-message", lastMsgPath,
    "--skip-git-repo-check",
  ];
  try {
    execFileSync("codex", cliArgs, {
      input: prompt, encoding: "utf8",
      maxBuffer: 64 * 1024 * 1024, timeout: 1000 * 60 * 15,
    });
  } catch (e) {
    const retryableMsg = detectRetryableInvocationFailure(e);
    const err = new Error(retryableMsg ? `codex: ${retryableMsg}` : shortError(e));
    err.retryable = !!retryableMsg;
    throw err;
  }
  const lastMsg = fs.readFileSync(lastMsgPath, "utf8");
  return extractJsonObject(lastMsg);
}

// Retry the other CLI when the preferred one is temporarily unusable.
function runWithFallback(primaryKey, prompt, { claudeAvailable, codexAvailable }) {
  if (MOCK_AGENT) {
    log("--mock-agent: reading verdict from", MOCK_AGENT);
    return { agentUsed: primaryKey, verdict: readJsonSafe(path.resolve(MOCK_AGENT)) };
  }
  const available = { claude: claudeAvailable, codex: codexAvailable };
  const order = primaryKey === "codex" ? ["codex", "claude"] : ["claude", "codex"];
  let lastFailure = null;
  for (const key of order) {
    if (!available[key]) continue;
    log(`invoking ${key}…`);
    try {
      return { agentUsed: key, verdict: key === "codex" ? runCodex(prompt) : runClaude(prompt) };
    } catch (e) {
      log(`${key} invocation failed${e.retryable ? " (retrying other agent)" : ""}:`, e.message);
      lastFailure = { key, e };
      if (!e.retryable) break;
    }
  }
  const { key, e } = lastFailure || { key: primaryKey, e: new Error("no agent binary available") };
  return { agentUsed: key, verdict: { status: "error", summary: `${key} invocation failed`, notes: e.message } };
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
  const claudeAvailable = binExists("claude");
  const codexAvailable = binExists("codex");
  const agentKey = MOCK_AGENT ? "claude" : pickAgent({
    claudeAvailable,
    codexAvailable,
    claudeWindowPct: claudeData?.window?.pct,
    codexWindowPct: codexData?.window?.pct,
  });

  const prompt = buildPrompt();
  const { agentUsed, verdict: rawVerdict } = runWithFallback(agentKey, prompt, { claudeAvailable, codexAvailable });
  const verdict = rawVerdict || { status: "error", summary: "no verdict returned" };

  writeDiff();
  const now = new Date().toISOString();
  const out = {
    checkedAt: now,
    agent: agentUsed,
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
    JSON.stringify({ at: now, agent: agentUsed, description: DESCRIPTION, ...out }) + "\n"
  );
  log(`verdict: ${out.status} (agent=${agentUsed})${out.summary ? " — " + out.summary : ""}`);
  if (out.status === "error") process.exitCode = 1;
}

main();
