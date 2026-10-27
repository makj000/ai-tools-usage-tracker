#!/usr/bin/env node
/**
 * Build script: reads all data sources and writes data.js
 * Run: node scripts/build.js
 *      node scripts/build.js --watch    (re-run on file changes)
 */
const fs = require("fs");
const os = require("os");
const path = require("path");

const ROOT = path.dirname(__dirname);
const DATA_DIR = path.join(ROOT, "data");
const OUTPUT = path.join(DATA_DIR, "data.js");
const CONFIG_PATH = path.join(DATA_DIR, "config.json");
const HISTORY_PATH = path.join(os.homedir(), ".claude", "history.jsonl");
const PROJECTS_DIR = path.join(os.homedir(), ".claude", "projects");
const COWORK_BASE  = path.join(os.homedir(), "Library", "Application Support", "Claude", "local-agent-mode-sessions");
const MENUBAR_JSON_PATH = path.join(os.homedir(), ".claude", "claude-tracker-menubar.json");
const STATUSLINE_RATE_LIMIT_CACHE_PATH = path.join(os.homedir(), ".claude", "statusline-rate-limits.json");
const MENUBAR_ONLY_FLAG = "--menubar-only";

const SIX_MONTHS_MS = 180 * 24 * 60 * 60 * 1000;

// API-equivalent cost ceilings per plan (5h window, weekly).
// Derived empirically: window = usage / claude.ai_window_pct, weekly = usage / claude.ai_weekly_pct.
// Pro values calibrated 2026-05-09 ($9.08 / 46% window, $25.90 / 27% weekly).
// Max values are proportional estimates — calibrate with weeklyLimitSeed/windowLimitSeed if off.
const PLAN_CEILINGS = {
  "pro":    { window: 19.74, weekly:  95.93 },
  "max5x":  { window: 98.70, weekly: 479.65 },
  "max20x": { window: 394.8, weekly: 1918.6 },
};

// Pricing per million tokens
const MODEL_PRICING = {
  "claude-fable-5":    { input: 10.0, output: 50.0, cacheWrite: 12.50, cacheRead: 1.00 },
  "claude-sonnet-4-6": { input: 3.0, output: 15.0, cacheWrite: 3.75, cacheRead: 0.30 },
  "claude-opus-4-6":   { input: 15.0, output: 75.0, cacheWrite: 18.75, cacheRead: 1.50 },
  "claude-haiku-4-5":  { input: 0.80, output: 4.0, cacheWrite: 1.0, cacheRead: 0.08 },
  "default":           { input: 3.0, output: 15.0, cacheWrite: 3.75, cacheRead: 0.30 },
};

// Fable 5 usage is billed from claude.ai's pay-as-you-go usage credits rather
// than counting against a plan quota, so it's always classified as extra
// credit (see isExtraCredit in readAllTranscripts).
const FABLE_MODEL_RE = /fable/i;
const EXPENSIVE_MODEL_RE = /\b(opus|allpost|fable)\b/i;
const MODEL_ALERT_RECENT_SEC = 2 * 3600;

function getPricing(model) {
  if (!model) return MODEL_PRICING.default;
  for (const [key, price] of Object.entries(MODEL_PRICING)) {
    if (key !== "default" && model.includes(key)) return price;
  }
  return MODEL_PRICING.default;
}

function calcCost(usage, model) {
  const p = getPricing(model);
  return (
    (usage.input_tokens || 0) * p.input +
    (usage.cache_creation_input_tokens || 0) * p.cacheWrite +
    (usage.cache_read_input_tokens || 0) * p.cacheRead +
    (usage.output_tokens || 0) * p.output
  ) / 1_000_000;
}

function readJsonl(filePath) {
  if (!fs.existsSync(filePath)) return [];
  return fs.readFileSync(filePath, "utf8").split("\n").filter(Boolean).map(line => {
    try { return JSON.parse(line); } catch { return null; }
  }).filter(Boolean);
}

// Read events.jsonl plus any rotated events-*.jsonl files in DATA_DIR.
// Returns merged events plus metadata about rotated files (including which
// are older than 6 months and eligible for cleanup).
function readAllEventFiles() {
  if (!fs.existsSync(DATA_DIR)) return { events: [], rotated: [], oldFiles: [] };
  const all = fs.readdirSync(DATA_DIR)
    .filter(f => f === "events.jsonl" || /^events-.*\.jsonl$/.test(f))
    .sort();

  const events = [];
  const rotated = [];
  const oldFiles = [];
  const cutoff = Date.now() - SIX_MONTHS_MS;

  for (const f of all) {
    const fp = path.join(DATA_DIR, f);
    const stat = fs.statSync(fp);
    events.push(...readJsonl(fp));
    if (f !== "events.jsonl") {
      const info = { name: f, sizeKB: Math.round(stat.size / 1024), mtime: stat.mtimeMs };
      rotated.push(info);
      if (stat.mtimeMs < cutoff) oldFiles.push(info);
    }
  }
  return { events, rotated, oldFiles };
}

// Atomic write: write to a temp file, then rename. Prevents corruption if
// two builds run concurrently (e.g. backgrounded by hook).
function writeAtomic(target, content) {
  const tmp = target + ".tmp." + process.pid;
  fs.writeFileSync(tmp, content);
  fs.renameSync(tmp, target);
}

function readStatuslineRateLimits() {
  if (!fs.existsSync(STATUSLINE_RATE_LIMIT_CACHE_PATH)) return null;
  try {
    return JSON.parse(fs.readFileSync(STATUSLINE_RATE_LIMIT_CACHE_PATH, "utf8")).rate_limits || null;
  } catch {
    return null;
  }
}

function formatResetDetail(epochSeconds) {
  if (!Number.isInteger(epochSeconds)) return null;
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles",
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
    hour12: true,
    timeZoneName: "short",
  }).formatToParts(new Date(epochSeconds * 1000));
  const values = Object.fromEntries(parts.filter((part) => part.type !== "literal").map((part) => [part.type, part.value]));
  return `resets ${values.month} ${values.day}, ${values.hour}:${values.minute} ${values.dayPeriod} ${values.timeZoneName}`;
}

function laDateStrFromEpochSeconds(epochSeconds) {
  if (!Number.isInteger(epochSeconds)) return null;
  const la = toLADate(new Date(epochSeconds * 1000).toISOString());
  return `${la.year}-${String(la.month).padStart(2, "0")}-${String(la.day).padStart(2, "0")}`;
}

function dateOnlyDiffDays(startDateStr, endDateStr) {
  const start = new Date(startDateStr + "T12:00:00Z");
  const end = new Date(endDateStr + "T12:00:00Z");
  return Math.round((end.getTime() - start.getTime()) / (24 * 60 * 60 * 1000));
}

function shiftDateStr(dateStr, days) {
  const d = new Date(dateStr + "T12:00:00Z");
  d.setUTCDate(d.getUTCDate() + days);
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}-${String(d.getUTCDate()).padStart(2, "0")}`;
}

function buildWeeklyCycleFromReset(todayDateStr, resetEpoch, nowSec) {
  if (!Number.isInteger(resetEpoch)) return null;
  const resetDate = new Date(resetEpoch * 1000);
  const resetDateStr = laDateStrFromEpochSeconds(resetEpoch);
  if (!resetDateStr) return null;
  const includesResetDate =
    resetDate.getHours() !== 0 ||
    resetDate.getMinutes() !== 0 ||
    resetDate.getSeconds() !== 0;
  const cycleEndDateStr = includesResetDate ? resetDateStr : shiftDateStr(resetDateStr, -1);
  const cycleStartDateStr = shiftDateStr(cycleEndDateStr, -6);
  const daysElapsed = Math.max(0, dateOnlyDiffDays(cycleStartDateStr, todayDateStr));
  const dayFraction = Number.isFinite(nowSec) ? laDayFraction(nowSec) : 1;
  return {
    totalDots: 7,
    activeDots: Math.min(7, daysElapsed + dayFraction),
    resetEpoch,
  };
}

function laDayFraction(epochSeconds) {
  const la = toLADate(new Date(epochSeconds * 1000).toISOString());
  return (la.hour * 3600 + la.minute * 60 + la.second) / 86400;
}

function slugToPath(slug) { return slug.replace(/-/g, "/").replace(/^\//, ""); }
function zeroCounts() { return { input_tokens: 0, output_tokens: 0, cache_creation_input_tokens: 0, cache_read_input_tokens: 0, messages: 0, cost: 0 }; }
function addCounts(target, usage) {
  target.input_tokens += usage.input_tokens || 0;
  target.output_tokens += usage.output_tokens || 0;
  target.cache_creation_input_tokens += usage.cache_creation_input_tokens || 0;
  target.cache_read_input_tokens += usage.cache_read_input_tokens || 0;
  target.messages = (target.messages || 0) + 1;
}

// Decide whether a transcript `type:"user"` entry is a real new prompt
// (worth starting a new cost bucket) or just a tool_result / sidechain /
// compact-summary that should attach to the current bucket.
function isRealPrompt(entry) {
  if (entry.type !== "user") return false;
  if (entry.isSidechain) return false;
  if (entry.isCompactSummary) return false;
  const content = entry.message?.content;
  if (typeof content === "string") return content.length > 0;
  if (Array.isArray(content)) {
    // tool_result entries are model-facing plumbing, not user prompts
    return content.some(c => c && c.type !== "tool_result");
  }
  return false;
}

function extractPromptText(entry) {
  const content = entry.message?.content;
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    const textPart = content.find(c => c && (c.type === "text" || typeof c.text === "string"));
    if (textPart?.text) return textPart.text;
  }
  return "";
}

// --- Unified transcript loader (single pass, mtime/size-cached) ---
// ~/.claude/projects only ever grows, and used to get re-read from disk and
// re-JSON.parsed in full, several separate times per build (once each in
// deriveRateLimitContext, readAllTranscripts, buildWindowUsage) — so every
// build got slower as history accumulated, without bound. This loader walks
// the tree once, parses each file once,
// and caches the extracted per-line records by (mtime, size) in
// data/.build-cache.json. Session files are append-only and frozen once a
// session ends, so on a typical build only the 1-2 currently-active
// sessions actually need re-parsing; everything else is served from cache
// with zero disk I/O. All downstream consumers below read from this shared
// per-file record list instead of touching the filesystem themselves.
const BUILD_CACHE_PATH = path.join(DATA_DIR, ".build-cache.json");
const BUILD_CACHE_SCHEMA_VERSION = 2;

// Extract only the fields downstream logic needs from one transcript line,
// discarding the rest (message bodies, tool_use blocks, thinking, etc.) so
// the cache stays far smaller than the source transcripts.
function extractRecord(entry) {
  if (entry.error === "rate_limit") {
    let resetHour = null;
    const content = entry.message?.content;
    let text = "";
    if (Array.isArray(content)) { const t = content.find(c => c && c.type === "text"); if (t) text = t.text || ""; }
    else if (typeof content === "string") text = content;
    const m = text.match(/resets?\s+(\d+)(am|pm)/i);
    if (m) {
      let h = parseInt(m[1]);
      if (m[2].toLowerCase() === "pm" && h !== 12) h += 12;
      if (m[2].toLowerCase() === "am" && h === 12) h = 0;
      resetHour = h;
    }
    // quotaLimits.resetsAt is the API's own exact reset epoch (seconds) for
    // this specific hit — used as the precise end of the extra-credit window
    // in deriveRateLimitContext(), instead of approximating it from resetHour.
    const resetsAt = typeof entry.quotaLimits?.resetsAt === "number" ? entry.quotaLimits.resetsAt * 1000 : null;
    return { kind: "rate_limit", ts: entry.timestamp || null, resetHour, resetsAt, rateLimitType: entry.quotaLimits?.rateLimitType || null };
  }
  if (isRealPrompt(entry)) {
    return { kind: "prompt", ts: entry.timestamp || null, uuid: entry.uuid || null, text: extractPromptText(entry) };
  }
  if (entry.type === "assistant" && entry.message?.usage) {
    const model = entry.message.model;
    if (!model || model === "<synthetic>") return null;
    const usage = entry.message.usage;
    return {
      kind: "assistant",
      ts: entry.timestamp || null,
      model,
      usage: {
        input_tokens: usage.input_tokens || 0,
        output_tokens: usage.output_tokens || 0,
        cache_creation_input_tokens: usage.cache_creation_input_tokens || 0,
        cache_read_input_tokens: usage.cache_read_input_tokens || 0,
      },
      cost: calcCost(usage, model),
    };
  }
  return null;
}

// Returns [{ filePath, sessionId, projectName, records }] — one entry per
// transcript file, in the same directory/file traversal order the old
// per-purpose scanners used, with records in original line order.
function loadTranscriptFiles() {
  if (!fs.existsSync(PROJECTS_DIR)) return [];

  let cache = {};
  try { cache = JSON.parse(fs.readFileSync(BUILD_CACHE_PATH, "utf8")); } catch {}

  const nextCache = {};
  const files = [];

  const projectDirs = fs.readdirSync(PROJECTS_DIR, { withFileTypes: true }).filter(d => d.isDirectory()).map(d => d.name);
  for (const projectSlug of projectDirs) {
    const projectPath = path.join(PROJECTS_DIR, projectSlug);
    const projectName = "/" + slugToPath(projectSlug);
    // Root-level .jsonl only — skips the `subagents/` subfolder so subagent
    // usage isn't double-counted (it already rolls up into the parent).
    let names;
    try { names = fs.readdirSync(projectPath).filter(f => f.endsWith(".jsonl")); } catch { continue; }

    for (const f of names) {
      const filePath = path.join(projectPath, f);
      const sessionId = f.replace(".jsonl", "");
      let stat;
      try { stat = fs.statSync(filePath); } catch { continue; }

      const cached = cache[filePath];
      let records;
      if (cached && cached.schemaVersion === BUILD_CACHE_SCHEMA_VERSION && cached.mtimeMs === stat.mtimeMs && cached.size === stat.size) {
        records = cached.records;
      } else {
        records = [];
        try {
          const lines = fs.readFileSync(filePath, "utf8").split("\n").filter(Boolean);
          for (const line of lines) {
            let entry;
            try { entry = JSON.parse(line); } catch { continue; }
            const rec = extractRecord(entry);
            if (rec) records.push(rec);
          }
        } catch { continue; }
      }
      nextCache[filePath] = { schemaVersion: BUILD_CACHE_SCHEMA_VERSION, mtimeMs: stat.mtimeMs, size: stat.size, records };
      files.push({ filePath, sessionId, projectName, records });
    }
  }

  try { writeAtomic(BUILD_CACHE_PATH, JSON.stringify(nextCache)); } catch {}
  return files;
}

// Global rate-limit context derived from the shared record set — small and
// cheap regardless of history size, so no caching needed beyond the record
// extraction above.
function deriveRateLimitContext(files) {
  // rateLimitIntervals feeds isExtraCredit() below, which flags turns as paid
  // extra credit. A hit's own quotaLimits.resetsAt is the API's exact reset
  // time for that hit, so a turn falling in [hitTs, resetsAt) happened while
  // the account's free quota was exhausted — any such turn that still
  // succeeded had to be paid from purchased usage credits. Hits without a
  // resetsAt (older transcripts, before the field existed) are skipped since
  // there's no reliable window to attribute to them.
  const raw = [];
  for (const f of files) {
    for (const r of f.records) {
      if (r.kind !== "rate_limit") continue;
      if (r.ts && r.resetsAt) raw.push({ start: new Date(r.ts).getTime(), end: r.resetsAt });
    }
  }
  raw.sort((a, b) => a.start - b.start);
  const rateLimitIntervals = [];
  for (const h of raw) {
    const last = rateLimitIntervals[rateLimitIntervals.length - 1];
    if (last && h.start <= last.end) last.end = Math.max(last.end, h.end);
    else rateLimitIntervals.push({ start: h.start, end: h.end });
  }
  return { rateLimitIntervals };
}

function readAllTranscripts(files, rateLimitIntervals) {
  if (!files.length) return { sessions: {}, perDay: {}, perProject: {}, totals: zeroCounts(), prompts: [], extraTotals: zeroCounts() };

  // A turn is extra credit if it falls inside a [hit, resetsAt) interval —
  // i.e. it happened while the account's free quota was known to be
  // exhausted (see deriveRateLimitContext()).
  function isExtraCredit(turnEpoch) {
    if (!rateLimitIntervals.length) return false;
    // Binary search for the last interval with start <= turnEpoch.
    let lo = 0, hi = rateLimitIntervals.length - 1, idx = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (rateLimitIntervals[mid].start <= turnEpoch) { idx = mid; lo = mid + 1; }
      else hi = mid - 1;
    }
    return idx !== -1 && turnEpoch < rateLimitIntervals[idx].end;
  }

  const sessions = {};
  const perDay = {};
  const perProject = {};
  const totals = zeroCounts();
  const extraTotals = zeroCounts();
  const extraPerDay = {};
  const extraPerProject = {};
  const prompts = [];

  for (const f of files) {
    const { sessionId, projectName } = f;
    let currentPrompt = null; // resets per transcript file

    for (const r of f.records) {
      if (r.kind === "prompt") {
        currentPrompt = {
          sessionId,
          uuid: r.uuid,
          ts: r.ts,
          project: projectName,
          text: r.text,
          cost: 0,
          extraCost: 0,
          turns: 0,
          turnDetails: [],
          counts: zeroCounts(),
        };
        // messages counter in zeroCounts() is meant for assistant turns;
        // reset it so it reflects turns, not the 1 from initialization.
        currentPrompt.counts.messages = 0;
        prompts.push(currentPrompt);
        continue;
      }

      if (r.kind !== "assistant") continue;
      const { model, usage, cost, ts } = r;
      const day = ts ? ts.slice(0, 10) : "unknown";
      const turnEpoch = ts ? new Date(ts).getTime() : 0;
      const extra = isExtraCredit(turnEpoch) || FABLE_MODEL_RE.test(model);

      if (!sessions[sessionId]) {
        sessions[sessionId] = { sessionId, project: projectName, model, counts: zeroCounts(), cost: 0, extraCost: 0, firstTs: ts, lastTs: ts };
      }
      addCounts(sessions[sessionId].counts, usage);
      sessions[sessionId].cost += cost;
      if (extra) sessions[sessionId].extraCost += cost;
      if (ts < sessions[sessionId].firstTs) sessions[sessionId].firstTs = ts;
      if (ts > sessions[sessionId].lastTs) sessions[sessionId].lastTs = ts;

      if (!perDay[day]) perDay[day] = { counts: zeroCounts(), cost: 0 };
      addCounts(perDay[day].counts, usage);
      perDay[day].cost += cost;

      if (!perProject[projectName]) perProject[projectName] = { counts: zeroCounts(), cost: 0 };
      addCounts(perProject[projectName].counts, usage);
      perProject[projectName].cost += cost;

      addCounts(totals, usage);
      totals.cost = (totals.cost || 0) + cost;

      if (extra) {
        addCounts(extraTotals, usage);
        extraTotals.cost = (extraTotals.cost || 0) + cost;

        const extraLA = toLADate(ts);
        const extraDay = `${extraLA.year}-${String(extraLA.month).padStart(2,"0")}-${String(extraLA.day).padStart(2,"0")}`;
        if (!extraPerDay[extraDay]) extraPerDay[extraDay] = { cost: 0 };
        extraPerDay[extraDay].cost += cost;

        if (!extraPerProject[projectName]) extraPerProject[projectName] = { cost: 0 };
        extraPerProject[projectName].cost += cost;
      }

      // Attribute this assistant turn to the in-flight prompt bucket.
      if (currentPrompt) {
        addCounts(currentPrompt.counts, usage);
        currentPrompt.cost += cost;
        if (extra) currentPrompt.extraCost += cost;
        currentPrompt.turns += 1;
        currentPrompt.turnDetails.push({
          ts,
          model: model || 'unknown',
          cost,
          extra,
          in: usage.input_tokens || 0,
          out: usage.output_tokens || 0,
          cw: usage.cache_creation_input_tokens || 0,
          cr: usage.cache_read_input_tokens || 0,
        });
      }
    }
  }

  return { sessions, perDay, perProject, totals, prompts, extraTotals, extraPerDay, extraPerProject };
}

function buildTokens(files, rateLimitIntervals) {
  const data = readAllTranscripts(files, rateLimitIntervals);
  const sessionList = Object.values(data.sessions)
    .sort((a, b) => (b.lastTs || "").localeCompare(a.lastTs || ""))
    .slice(0, 100);
  const projectList = Object.entries(data.perProject)
    .map(([project, d]) => ({ project, ...d }))
    .sort((a, b) => b.cost - a.cost);
  return {
    totals: data.totals,
    extraTotals: data.extraTotals,
    extraPerDay: data.extraPerDay || {},
    extraPerProject: data.extraPerProject || {},
    sessions: sessionList,
    perDay: data.perDay,
    projects: projectList,
    // Expose raw prompts so enrichHistory() can attach costs to history.jsonl
    // entries. Not serialized to data.js — dropped before write.
    _prompts: data.prompts || [],
  };
}

// Attach per-prompt cost data to each history.jsonl entry by matching
// (sessionId, display text) → transcript prompt bucket. history.jsonl is
// authoritative for "what the user typed and when"; transcripts are
// authoritative for cost. This runs server-side so the browser doesn't need
// any matching logic, and we're not bounded by a serialization cap.
function enrichHistory(history, prompts) {
  // Build a (sessionId, textKey) → prompt index. When multiple prompts share
  // a key in a session (rare: same prompt sent twice), we queue them and
  // pop in chronological order so each history entry gets a distinct bucket.
  const buckets = new Map();
  const keyOf = (sessionId, text) => sessionId + "\0" + (text || "").slice(0, 200);
  const sortedPrompts = [...prompts].sort((a, b) => (a.ts || "").localeCompare(b.ts || ""));
  for (const p of sortedPrompts) {
    const k = keyOf(p.sessionId, p.text);
    if (!buckets.has(k)) buckets.set(k, []);
    buckets.get(k).push(p);
  }

  // history.jsonl is appended chronologically per session, so iterate in
  // order and shift from the queue for each match — this handles duplicate
  // prompt text within a session correctly.
  const sortedHistory = [...history].sort((a, b) => (a.timestamp || 0) - (b.timestamp || 0));
  let matched = 0, unmatched = 0;
  for (const h of sortedHistory) {
    const k = keyOf(h.sessionId || "", h.display || "");
    const queue = buckets.get(k);
    if (queue && queue.length) {
      const p = queue.shift();
      h.cost = p.cost;
      h.extraCost = p.extraCost || 0;
      h.turns = p.turns;
      h.tokenCounts = p.counts;
      h.turnDetails = p.turnDetails || [];
      matched++;
    } else {
      unmatched++;
    }
  }
  return { matched, unmatched };
}

// --- Rate-limit / window usage detection ---
// Scan all transcripts for `error:"rate_limit"` entries and assistant usage,
// then compute: (a) learned window boundaries, (b) historical ceiling at each
// limit hit, (c) current window usage, (d) estimated % of limit used.

function toLADate(isoStr) {
  // Convert ISO timestamp to LA-local date parts
  const d = new Date(isoStr);
  const la = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles",
    year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hour12: false,
  }).formatToParts(d);
  const p = {};
  for (const { type, value } of la) p[type] = value;
  return {
    year: +p.year, month: +p.month, day: +p.day,
    hour: +p.hour, minute: +p.minute, second: +p.second,
    epoch: d.getTime(),
  };
}

function laEpoch(year, month, day, hour) {
  // Build a Date for the given LA-local hour, return epoch ms.
  // We use a trick: construct in UTC, then adjust by the TZ offset.
  const isoGuess = `${year}-${String(month).padStart(2,"0")}-${String(day).padStart(2,"0")}T${String(hour).padStart(2,"0")}:00:00`;
  // Use Intl to find the actual offset
  const fmt = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles", timeZoneName: "shortOffset",
  });
  const guessDate = new Date(isoGuess + "Z");
  // Get LA time at guessDate to find offset
  const laParts = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles",
    year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", hour12: false,
  }).formatToParts(guessDate);
  const laH = +laParts.find(p => p.type === "hour").value % 24; // normalize 24→0 at midnight
  // Modulo-aware diff: pick the shortest path so hour=0 doesn't wrap to previous day
  let diff = ((laH - hour) % 24 + 24) % 24;
  if (diff > 12) diff -= 24;
  return guessDate.getTime() - diff * 3600000;
}

// Read Claude Cowork (local-agent-mode) sessions from the desktop app's storage.
// Returns rich session objects that are used both for window detection and for
// merging into tokens.sessions, tokens.projects, and history in build().
function readCoworkSessions() {
  if (!fs.existsSync(COWORK_BASE)) return [];
  const sessions = [];

  for (const workspace of fs.readdirSync(COWORK_BASE)) {
    const wPath = path.join(COWORK_BASE, workspace);
    try { if (!fs.statSync(wPath).isDirectory()) continue; } catch { continue; }

    for (const room of fs.readdirSync(wPath)) {
      const rPath = path.join(wPath, room);
      try { if (!fs.statSync(rPath).isDirectory()) continue; } catch { continue; }

      // Build scheduled-task map: runAtMs → task metadata (±5s tolerance)
      const scheduledPairs = [];
      const tasksPath = path.join(rPath, "scheduled-tasks.json");
      if (fs.existsSync(tasksPath)) {
        try {
          const tasks = JSON.parse(fs.readFileSync(tasksPath, "utf8"));
          for (const t of (tasks.scheduledTasks || [])) {
            if (t.lastRunAt) {
              scheduledPairs.push({
                runMs:    new Date(t.lastRunAt).getTime(),
                schedMs:  t.lastScheduledFor ? new Date(t.lastScheduledFor).getTime() : null,
                schedTs:  t.lastScheduledFor || null,
                taskName: t.id || "cowork-session",
              });
            }
          }
        } catch {}
      }

      // Load local_{id}.json descriptors → cliSessionId + model
      const descriptors = {};
      for (const item of fs.readdirSync(rPath)) {
        if (!item.startsWith("local_") || !item.endsWith(".json")) continue;
        try {
          const meta = JSON.parse(fs.readFileSync(path.join(rPath, item), "utf8"));
          descriptors[item.replace(".json", "")] = meta;
        } catch {}
      }

      // Scan local_{id}/audit.jsonl
      for (const item of fs.readdirSync(rPath)) {
        if (!item.startsWith("local_")) continue;
        const auditPath = path.join(rPath, item, "audit.jsonl");
        if (!fs.existsSync(auditPath)) continue;
        try {
          const lines = fs.readFileSync(auditPath, "utf8").split("\n").filter(Boolean);
          let firstTs = null, lastTs = null, totalCost = null;
          let durationMs = null, numTurns = 0, isError = false;
          let resultText = null, usage = null, model = null;
          let lastAssistantText = null;
          const toolCalls = [];

          for (const line of lines) {
            let e;
            try { e = JSON.parse(line); } catch { continue; }
            const ts = e._audit_timestamp;
            if (!firstTs && ts) firstTs = ts;
            if (ts) lastTs = ts;

            if (e.type === "assistant") {
              const content = e.message?.content;
              if (!model && e.message?.model) model = e.message.model;
              if (Array.isArray(content)) {
                for (const c of content) {
                  if (c.type === "tool_use") {
                    toolCalls.push({
                      ts, cost: 0, model: model || "cowork",
                      in: 0, out: 0, cr: 0,
                      toolName: c.name,
                      toolInput: c.input ? JSON.stringify(c.input).slice(0, 150) : "",
                      isCoworkTool: true,
                    });
                  } else if (c.type === "text" && c.text && c.text.trim()) {
                    lastAssistantText = c.text.trim();
                  }
                }
              }
            }

            if (e.type === "result") {
              totalCost = typeof e.total_cost_usd === "number" ? e.total_cost_usd : null;
              durationMs = e.duration_ms || null;
              numTurns = e.num_turns || 0;
              isError = !!e.is_error;
              resultText = typeof e.result === "string" ? e.result : null;
              const u = e.usage;
              if (u) {
                usage = {
                  input_tokens:                 parseInt(u.input_tokens) || 0,
                  cache_creation_input_tokens:  parseInt(u.cache_creation_input_tokens) || 0,
                  cache_read_input_tokens:      parseInt(u.cache_read_input_tokens) || 0,
                  output_tokens:                parseInt(u.output_tokens) || 0,
                  messages:                     numTurns,
                };
              }
            }
          }

          if (!firstTs || !totalCost) continue;

          const runMs = new Date(firstTs).getTime();
          const match = scheduledPairs.find(p => Math.abs(p.runMs - runMs) <= 5000);
          const effectiveTs    = match?.schedTs   || firstTs;
          const effectiveEpoch = match?.schedMs   || runMs;
          const taskName       = match?.taskName  || "cowork-session";
          const project        = "cowork/" + taskName;
          const meta           = descriptors[item] || {};
          const sessionId      = meta.cliSessionId || item;

          // Display text: prefer the final assistant output over raw result field
          const display = (lastAssistantText || resultText || taskName).slice(0, 500);

          sessions.push({
            // usageEntry fields (for buildWindowUsage)
            ts: effectiveTs, epoch: effectiveEpoch, cost: totalCost,
            // session fields (for tokens.sessions)
            sessionId, project, taskName,
            model: model || "cowork",
            counts: usage || { input_tokens: 0, output_tokens: 0, cache_creation_input_tokens: 0, cache_read_input_tokens: 0, messages: numTurns },
            extraCost: 0,
            firstTs: effectiveTs,
            lastTs,
            durationMs,
            // history fields
            turns: numTurns,
            tokenCounts: usage,
            turnDetails: toolCalls,
            display,
            timestamp: effectiveEpoch,
            isCowork: true,
          });
        } catch {}
      }
    }
  }
  return sessions;
}

function buildWindowUsage(files, coworkSessions) {
  // Pass 1: collect all assistant usage entries and rate_limit entries
  const usageEntries = [];   // { ts (ISO), epoch, cost }
  const rateLimitHits = [];  // { ts, epoch, resetHour }

  for (const f of files) {
    for (const r of f.records) {
      if (r.kind === "rate_limit") {
        if (!r.ts) continue;
        rateLimitHits.push({ ts: r.ts, epoch: new Date(r.ts).getTime(), resetHour: r.resetHour, resetsAt: r.resetsAt, rateLimitType: r.rateLimitType || null });
      } else if (r.kind === "assistant") {
        if (!r.ts) continue;
        usageEntries.push({ ts: r.ts, epoch: new Date(r.ts).getTime(), cost: r.cost });
      }
    }
  }

  // Merge Cowork (local-agent-mode) sessions — treated identically to Code turns
  for (const s of (coworkSessions || [])) usageEntries.push({ ts: s.ts, epoch: s.epoch, cost: s.cost });

  if (!rateLimitHits.length) return null;

  usageEntries.sort((a, b) => a.epoch - b.epoch);
  if (!usageEntries.length) return null;

  // Hourly cost buckets over the last 9 days (7d window + buffer, since the
  // real reset instant rarely lands on a UTC hour boundary) — feeds the
  // menu-bar weekly sparkline. Keyed by UTC-hour-start epoch (ms).
  const HOUR_MS = 60 * 60 * 1000;
  const hourlyLookbackCutoff = Date.now() - 9 * 24 * HOUR_MS;
  const recentHourly = {};
  for (const u of usageEntries) {
    if (u.epoch < hourlyLookbackCutoff) continue;
    const hourEpoch = Math.floor(u.epoch / HOUR_MS) * HOUR_MS;
    recentHourly[hourEpoch] = (recentHourly[hourEpoch] || 0) + u.cost;
  }

  // Rolling 5h windows: a new window starts at the first usage event after the
  // previous window closes. This matches Claude's actual behaviour where windows
  // are anchored to session-start time, not fixed clock boundaries.
  const WINDOW_DURATION_MS = 5 * 60 * 60 * 1000;
  const detectedWindows = [];
  for (const u of usageEntries) {
    const last = detectedWindows[detectedWindows.length - 1];
    if (!last || u.epoch >= last.endEpoch) {
      detectedWindows.push({ startEpoch: u.epoch, endEpoch: u.epoch + WINDOW_DURATION_MS, usage: 0, messages: 0 });
    }
    const win = detectedWindows[detectedWindows.length - 1];
    win.usage += u.cost;
    win.messages++;
  }

  // Keep reset hours for display context only (no longer used for window boundaries)
  const resetHours = [...new Set(rateLimitHits.map(r => r.resetHour).filter(h => h !== null))].sort((a, b) => a - b);

  // Sum usage cost between two epochs
  function sumCostBetween(startEpoch, endEpoch) {
    let total = 0;
    for (const u of usageEntries) {
      if (u.epoch >= startEpoch && u.epoch < endEpoch) total += u.cost;
    }
    return total;
  }

  // Compute ceiling at each rate_limit hit using the rolling window that contained
  // the hit. Deduplicate: multiple hits in the same window count as one data point.
  const seenWindows = new Set();
  const ceilings = [];
  for (const hit of rateLimitHits) {
    const hitWin = detectedWindows.find(w => hit.epoch >= w.startEpoch && hit.epoch < w.endEpoch);
    if (!hitWin) continue;
    const winKey = String(hitWin.startEpoch);
    if (seenWindows.has(winKey)) continue;
    seenWindows.add(winKey);
    const cost = sumCostBetween(hitWin.startEpoch, hit.epoch);
    if (cost > 0) ceilings.push({ ts: hit.ts, cost });
  }

  // Use median ceiling for robustness against outliers (e.g. a session with
  // a huge compaction/cache fill that inflates one window's equiv. cost).
  const sortedCosts = ceilings.map(c => c.cost).sort((a, b) => a - b);
  const medianCeiling = sortedCosts.length
    ? sortedCosts.length % 2 === 1
      ? sortedCosts[Math.floor(sortedCosts.length / 2)]
      : (sortedCosts[sortedCosts.length / 2 - 1] + sortedCosts[sortedCosts.length / 2]) / 2
    : null;

  // Current rolling window
  const now = Date.now();
  const laNow = toLADate(new Date(now).toISOString());
  const currentWin = [...detectedWindows].reverse().find(w => w.startEpoch <= now) || null;
  const isCurrentActive = currentWin !== null && now < currentWin.endEpoch;
  const currentWindowStart = currentWin ? currentWin.startEpoch : now;
  const currentUsage = isCurrentActive ? currentWin.usage : 0;
  const currentIsExtra = rateLimitHits.some(h => h.epoch >= currentWindowStart && h.epoch < now);
  const activeWeeklyRateLimit = rateLimitHits
    .filter(h => h.rateLimitType === "seven_day" && h.resetsAt && h.epoch <= now && now < h.resetsAt)
    .sort((a, b) => b.resetsAt - a.resetsAt)[0] || null;

  // --- Daily / Weekly / Monthly ceilings ---
  // Helper: compute median of a number array
  function median(arr) {
    if (!arr.length) return null;
    const s = [...arr].sort((a, b) => a - b);
    return s.length % 2 === 1
      ? s[Math.floor(s.length / 2)]
      : (s[s.length / 2 - 1] + s[s.length / 2]) / 2;
  }

  // Build per-day cost map from usage entries — use LA date, not UTC
  const dailyCosts = {};
  for (const u of usageEntries) {
    const la = toLADate(u.ts);
    const day = `${la.year}-${String(la.month).padStart(2,"0")}-${String(la.day).padStart(2,"0")}`;
    dailyCosts[day] = (dailyCosts[day] || 0) + u.cost;
  }

  // Days that had at least one rate_limit hit → daily ceiling data points (LA date)
  const hitDays = new Set();
  for (const hit of rateLimitHits) {
    const la = toLADate(hit.ts);
    hitDays.add(`${la.year}-${String(la.month).padStart(2,"0")}-${String(la.day).padStart(2,"0")}`);
  }
  const dailyCeilingValues = [...hitDays].map(d => dailyCosts[d] || 0).filter(c => c > 0);
  const dailyCeiling = median(dailyCeilingValues);

  // Current day usage (LA date)
  const todayLA = `${laNow.year}-${String(laNow.month).padStart(2,"0")}-${String(laNow.day).padStart(2,"0")}`;
  const dailyUsage = dailyCosts[todayLA] || 0;

  // --- Weekly ---
  // Week key based on Saturday reset: weeks run Sat–Fri.
  // Returns the date string (YYYY-MM-DD) of the Saturday that started the week.
  function weekKey(dateStr) {
    const d = new Date(dateStr + "T12:00:00Z");
    // getUTCDay(): Sun=0, Mon=1, ..., Sat=6, Fri=5
    // Distance back to most-recent Saturday: (day - 6 + 7) % 7
    const daysBack = (d.getUTCDay() - 6 + 7) % 7;
    d.setUTCDate(d.getUTCDate() - daysBack);
    return `${d.getUTCFullYear()}-${String(d.getUTCMonth()+1).padStart(2,"0")}-${String(d.getUTCDate()).padStart(2,"0")}`;
  }

  // Per-week costs
  const weeklyCosts = {};
  for (const [day, cost] of Object.entries(dailyCosts)) {
    const wk = weekKey(day);
    weeklyCosts[wk] = (weeklyCosts[wk] || 0) + cost;
  }

  // Weeks with hits
  const hitWeeks = new Set();
  for (const d of hitDays) hitWeeks.add(weekKey(d));
  const weeklyCeilingValues = [...hitWeeks].map(w => weeklyCosts[w] || 0).filter(c => c > 0);
  const weeklyCeiling = median(weeklyCeilingValues);

  // Current week
  const currentWeek = weekKey(todayLA);
  const weeklyUsage = weeklyCosts[currentWeek] || 0;

  // Per-day breakdown for the current week (Sat–Fri, 7 days)
  const weekDays = Array.from({ length: 7 }, (_, i) => {
    const d = new Date(currentWeek + "T12:00:00Z");
    d.setUTCDate(d.getUTCDate() + i);
    const dateStr = `${d.getUTCFullYear()}-${String(d.getUTCMonth()+1).padStart(2,"0")}-${String(d.getUTCDate()).padStart(2,"0")}`;
    return {
      date: dateStr,
      usage: +((dailyCosts[dateStr] || 0).toFixed(4)),
      isCurrent: dateStr === todayLA,
      isPast: dateStr < todayLA,
    };
  });

  // --- Monthly ---
  const monthlyCosts = {};
  for (const [day, cost] of Object.entries(dailyCosts)) {
    const mo = day.slice(0, 7);
    monthlyCosts[mo] = (monthlyCosts[mo] || 0) + cost;
  }

  const hitMonths = new Set();
  for (const d of hitDays) hitMonths.add(d.slice(0, 7));
  const monthlyCeilingValues = [...hitMonths].map(m => monthlyCosts[m] || 0).filter(c => c > 0);
  const monthlyCeiling = median(monthlyCeilingValues);

  const currentMonth = todayLA.slice(0, 7);
  const monthlyUsage = monthlyCosts[currentMonth] || 0;

  // Today's windows: detected windows that overlap today's PT date
  const todayStartMs = laEpoch(laNow.year, laNow.month, laNow.day, 0);
  const todayEndMs = todayStartMs + 24 * 3600 * 1000;
  const todayWindows = detectedWindows
    .filter(w => w.endEpoch > todayStartMs && w.startEpoch < todayEndMs)
    .map(w => {
      const sLA = toLADate(new Date(w.startEpoch).toISOString());
      const eLA = toLADate(new Date(w.endEpoch).toISOString());
      return {
        startEpoch: w.startEpoch,
        endEpoch: w.endEpoch,
        durationHours: 5,
        usage: +w.usage.toFixed(4),
        messages: w.messages,
        startHour: sLA.hour,
        endHour: eLA.hour,
      };
    });

  return {
    resetHours,
    recentHourly,
    windowStartEpoch: isCurrentActive ? currentWin.startEpoch : null,
    windowEndEpoch: isCurrentActive ? currentWin.endEpoch : null,
    windowStartTs: isCurrentActive ? new Date(currentWin.startEpoch).toISOString() : null,
    windowEndTs: isCurrentActive ? new Date(currentWin.endEpoch).toISOString() : null,
    windowStartHour: currentWin ? toLADate(new Date(currentWin.startEpoch).toISOString()).hour : null,
    // Per-window
    currentUsage,
    hitEpochs: rateLimitHits.map(h => h.epoch),
    medianCeiling,
    pctUsed: medianCeiling ? Math.min(currentUsage / medianCeiling, 1.5) : null,
    ceilings: ceilings.map(c => ({ ts: c.ts, cost: +c.cost.toFixed(4) })),
    totalHits: rateLimitHits.length,
    detectedWindows: detectedWindows.slice(-50).map(w => ({
      startEpoch: w.startEpoch,
      endEpoch: w.endEpoch,
      startTs: new Date(w.startEpoch).toISOString(),
      endTs: new Date(w.endEpoch).toISOString(),
      usage: +w.usage.toFixed(4),
      messages: w.messages,
    })),
    todayWindows,
    // Daily
    daily: {
      usage: dailyUsage,
      ceiling: dailyCeiling,
      pct: dailyCeiling ? Math.min(dailyUsage / dailyCeiling, 1.5) : null,
      dataPoints: dailyCeilingValues.length,
      date: todayLA,
    },
    // Weekly
    weekly: {
      usage: weeklyUsage,
      ceiling: weeklyCeiling,
      pct: weeklyCeiling ? Math.min(weeklyUsage / weeklyCeiling, 1.5) : null,
      dataPoints: weeklyCeilingValues.length,
      week: currentWeek,
      weekDays,
      rateLimitedUntilEpoch: activeWeeklyRateLimit ? Math.floor(activeWeeklyRateLimit.resetsAt / 1000) : null,
    },
    // Monthly
    monthly: {
      usage: monthlyUsage,
      ceiling: monthlyCeiling,
      pct: monthlyCeiling ? Math.min(monthlyUsage / monthlyCeiling, 1.5) : null,
      dataPoints: monthlyCeilingValues.length,
      month: currentMonth,
    },
  };
}

function buildStats(events, historyEntries = null) {
  const history = historyEntries || readJsonl(HISTORY_PATH);

  const sessions = {};
  for (const h of history) {
    if (!h.sessionId) continue;
    if (!sessions[h.sessionId]) {
      sessions[h.sessionId] = { sessionId: h.sessionId, project: h.project, prompts: [], start: h.timestamp, end: h.timestamp };
    }
    sessions[h.sessionId].prompts.push(h.display);
    sessions[h.sessionId].start = Math.min(sessions[h.sessionId].start, h.timestamp);
    sessions[h.sessionId].end = Math.max(sessions[h.sessionId].end, h.timestamp);
  }

  const toolCounts = {};
  for (const e of events) {
    const tool = e.tool_name || e.toolName || "unknown";
    toolCounts[tool] = (toolCounts[tool] || 0) + 1;
  }

  const perDay = {};
  for (const h of history) {
    if (!h.timestamp) continue;
    const day = new Date(h.timestamp).toISOString().slice(0, 10);
    perDay[day] = (perDay[day] || 0) + 1;
  }

  return {
    totalPrompts: history.length,
    totalSessions: Object.keys(sessions).length,
    totalToolUses: events.filter(e => e.event_type === "PreToolUse").length,
    toolCounts,
    perDay,
    sessions: Object.values(sessions).sort((a, b) => b.end - a.end).slice(0, 50),
  };
}

function buildCoworkToolEvents(coworkSessions) {
  const events = [];
  for (const s of (coworkSessions || [])) {
    for (const t of (s.turnDetails || [])) {
      if (!t?.isCoworkTool) continue;
      events.push({
        timestamp: t.ts || s.firstTs || s.ts,
        event_type: "PreToolUse",
        tool_name: t.toolName || "unknown",
        tool_input: t.toolInput || "",
        isCowork: true,
        project: s.project,
        sessionId: s.sessionId,
        taskName: s.taskName,
      });
    }
  }
  return events;
}

function maybeCleanup(oldFiles) {
  if (!process.argv.includes("--cleanup")) return [];
  const removed = [];
  for (const info of oldFiles) {
    try {
      fs.unlinkSync(path.join(DATA_DIR, info.name));
      removed.push(info.name);
      console.log(`[cleanup] removed ${info.name} (${info.sizeKB} KB)`);
    } catch (e) {
      console.warn(`[cleanup] failed to remove ${info.name}: ${e.message}`);
    }
  }
  return removed;
}

function readConfig() {
  return fs.existsSync(CONFIG_PATH) ? JSON.parse(fs.readFileSync(CONFIG_PATH, "utf8")) : {};
}

function applyUsageConfig(config, windowUsage, tokens) {
  if (config.extraSpentOverride != null) tokens.extraTotals.cost = config.extraSpentOverride;
  // Plan-based ceilings: fill in seeds from the plan table when not manually overridden.
  if (config.plan && PLAN_CEILINGS[config.plan]) {
    const p = PLAN_CEILINGS[config.plan];
    if (config.windowLimitSeed == null) config.windowLimitSeed = p.window;
    if (config.weeklyLimitSeed == null) config.weeklyLimitSeed = p.weekly;
  }
  if (config.weeklyLimitSeed != null && windowUsage?.weekly) {
    windowUsage.weekly.ceiling = config.weeklyLimitSeed;
    windowUsage.weekly.pct = Math.min(windowUsage.weekly.usage / config.weeklyLimitSeed, 1.5);
  }
  if (config.windowLimitSeed != null && windowUsage) {
    windowUsage.medianCeiling = config.windowLimitSeed;
    windowUsage.pctUsed = Math.min(windowUsage.currentUsage / config.windowLimitSeed, 1.5);
    if (windowUsage.todayWindows) {
      for (const w of windowUsage.todayWindows) {
        w.ceiling = config.windowLimitSeed;
        w.pct = Math.min(w.usage / config.windowLimitSeed, 1.5);
      }
    }
  }
}

// Slices wu.recentHourly into the current 7-day weekly window for the
// hover-panel sparkline. Only returns data when a real (live-API) reset
// epoch is known — mirrors buildWeeklyCycleFromReset's gating, so there's
// no new "stale estimate" case for the client to reason about.
function buildWeeklySpark(wu, weeklyResetEpochSec, nowSec) {
  if (!Number.isInteger(weeklyResetEpochSec) || !wu?.recentHourly) return null;
  const HOUR_MS = 60 * 60 * 1000;
  const windowEndMs = weeklyResetEpochSec * 1000;
  const windowStartMs = Math.floor((windowEndMs - 7 * 24 * HOUR_MS) / HOUR_MS) * HOUR_MS;
  const nowMs = nowSec * 1000;

  const hourly = [];
  for (let t = windowStartMs; t < windowEndMs && t < nowMs; t += HOUR_MS) {
    hourly.push({ epoch: Math.floor(t / 1000), cost: +(wu.recentHourly[t] || 0).toFixed(4) });
  }

  const maxedHours = [...new Set(
    (wu.hitEpochs || [])
      .filter(ms => ms >= windowStartMs && ms < nowMs)
      .map(ms => Math.floor((Math.floor(ms / HOUR_MS) * HOUR_MS) / 1000))
  )];

  return {
    windowStartEpoch: Math.floor(windowStartMs / 1000),
    windowEndEpoch: weeklyResetEpochSec,
    hourly,
    maxedHours,
  };
}

function buildMenubarData(wu, extraTotals, extraPurchasedSeed, options = {}) {
  const rateLimits = options.rateLimits ?? readStatuslineRateLimits();
    // Claude Code repopulates this cache only on API activity, so stale 5h
    // data can survive either past resets_at or a locally detected newer window.
    const nowSec = options.nowSec ?? Math.floor(Date.now() / 1000);
    const fiveHourResetsAt = rateLimits?.five_hour?.resets_at;
    const sevenDayResetsAt = rateLimits?.seven_day?.resets_at;
    const localWindowStartSec = wu?.windowStartEpoch ? Math.floor(wu.windowStartEpoch / 1000) : null;
    const cacheCanContainLocalWindow = typeof localWindowStartSec !== "number" ||
      fiveHourResetsAt >= localWindowStartSec + 4.5 * 3600;
    const fiveHourFresh = typeof fiveHourResetsAt === "number" && fiveHourResetsAt > nowSec && cacheCanContainLocalWindow;
    const sevenDayFresh = typeof sevenDayResetsAt === "number" && sevenDayResetsAt > nowSec;
    const fiveHourUsedPct = fiveHourFresh ? rateLimits?.five_hour?.used_percentage : undefined;
    const sevenDayUsedPct = sevenDayFresh ? rateLimits?.seven_day?.used_percentage : undefined;
    const weeklyResetEpoch = sevenDayFresh ? sevenDayResetsAt : null;
    const windowMetric = typeof fiveHourUsedPct === "number" ? {
      usage: fiveHourUsedPct,
      ceiling: 100,
      pct: +Math.min(fiveHourUsedPct / 100, 1).toFixed(4),
      usageDisplay: `${Math.round(fiveHourUsedPct)}% used`,
      ceilingDisplay: null,
      detail: formatResetDetail(rateLimits?.five_hour?.resets_at),
      startEpoch: typeof fiveHourResetsAt === "number" ? fiveHourResetsAt - 5 * 3600 : null,
      endEpoch: fiveHourResetsAt ?? null,
      isRemaining: false,
    } : wu ? {
      usage: +(wu.currentUsage || 0).toFixed(4),
      ceiling: wu.medianCeiling != null ? +wu.medianCeiling.toFixed(4) : null,
      pct: wu.pctUsed != null ? +Math.min(wu.pctUsed, 1).toFixed(4) : null,
      usageDisplay: `$${(wu.currentUsage || 0).toFixed(2)}`,
      ceilingDisplay: wu.medianCeiling != null ? `$${wu.medianCeiling.toFixed(2)}` : null,
      startEpoch: wu.windowStartEpoch ? Math.floor(wu.windowStartEpoch / 1000) : null,
      endEpoch: wu.windowEndEpoch ? Math.floor(wu.windowEndEpoch / 1000) : null,
      detail: wu.windowEndEpoch ? formatResetDetail(Math.floor(wu.windowEndEpoch / 1000)) : null,
      isRemaining: false,
    } : null;
    const weeklyRateLimitedUntil = Number.isInteger(wu?.weekly?.rateLimitedUntilEpoch) && wu.weekly.rateLimitedUntilEpoch > nowSec
      ? wu.weekly.rateLimitedUntilEpoch
      : null;
    const effectiveWeeklyResetEpoch = weeklyRateLimitedUntil || weeklyResetEpoch;
    const weeklyUsedPct = weeklyRateLimitedUntil ? 100 : sevenDayUsedPct;
    const weeklyMetric = typeof weeklyUsedPct === "number" ? {
      usage: weeklyUsedPct,
      ceiling: 100,
      pct: +Math.min(weeklyUsedPct / 100, 1).toFixed(4),
      usageDisplay: `${Math.round(weeklyUsedPct)}% used`,
      ceilingDisplay: null,
      detail: formatResetDetail(effectiveWeeklyResetEpoch),
      endEpoch: effectiveWeeklyResetEpoch,
      isRemaining: false,
    } : wu?.weekly ? {
      usage: +(wu.weekly.usage || 0).toFixed(4),
      ceiling: wu.weekly.ceiling != null ? +wu.weekly.ceiling.toFixed(4) : null,
      pct: wu.weekly.pct != null ? +Math.min(wu.weekly.pct, 1).toFixed(4) : null,
      usageDisplay: `$${(wu.weekly.usage || 0).toFixed(2)}`,
      ceilingDisplay: wu.weekly.ceiling != null ? `$${wu.weekly.ceiling.toFixed(2)}` : null,
      isRemaining: false,
    } : null;
    const todayDate = wu?.daily?.date || laDateStrFromEpochSeconds(nowSec);
    const weeklyCycle = todayDate
      ? buildWeeklyCycleFromReset(todayDate, effectiveWeeklyResetEpoch, nowSec)
      : null;
    const weeklySpark = buildWeeklySpark(wu, effectiveWeeklyResetEpoch, nowSec);
    return {
      updatedAt: new Date().toISOString(),
      title: "Claude",
      reportPath: path.resolve(ROOT, "report.html"),
      primaryLabel: "5h used",
      secondaryLabel: "Week used",
      primary: windowMetric,
      secondary: weeklyMetric,
      window: windowMetric,
      weekly: weeklyMetric,
      weeklyCycle,
      weeklySpark,
      extraSpent: typeof extraTotals?.cost === "number" ? +extraTotals.cost.toFixed(4) : null,
      extraPurchased: typeof extraPurchasedSeed === "number" ? +extraPurchasedSeed.toFixed(4) : null,
      // Manually maintained in config.json — claude.ai has no API for this,
      // so the balance is read off the Usage settings page by hand.
      usageCreditsBalance: typeof options.usageCreditsBalance === "number" ? +options.usageCreditsBalance.toFixed(4) : null,
      usageCreditsUrl: options.usageCreditsUrl ?? options.reconciliationUrl ?? null,
      modelAlert: buildModelAlert(options.sessions || [], { nowSec, modelAlertRecentSec: options.modelAlertRecentSec }),
    };
}

function buildModelAlert(sessions, options = {}) {
  const nowSec = options.nowSec ?? Math.floor(Date.now() / 1000);
  const recentSec = options.modelAlertRecentSec ?? MODEL_ALERT_RECENT_SEC;
  const expensive = (sessions || [])
    .filter((session) => EXPENSIVE_MODEL_RE.test(session.model || ""))
    .sort((a, b) => Date.parse(b.lastTs || b.updatedAt || "") - Date.parse(a.lastTs || a.updatedAt || ""));
  const latest = expensive[0];
  if (!latest) return null;
  const lastMs = Date.parse(latest.lastTs || latest.updatedAt || "");
  if (!Number.isFinite(lastMs)) return null;
  const ageSec = Math.max(0, nowSec - Math.floor(lastMs / 1000));
  if (ageSec > recentSec) return null;
  const project = latest.project || latest.taskName || "unknown";
  return {
    active: true,
    model: latest.model,
    project,
    updatedAt: new Date(lastMs).toISOString(),
    detail: `Claude expensive model: ${latest.model} in ${project}`,
  };
}

function writeMenubarJson(wu, totals, extraTotals, extraPurchasedSeed, options = {}) {
  try {
    const out = buildMenubarData(wu, extraTotals, extraPurchasedSeed, options);
    fs.writeFileSync(MENUBAR_JSON_PATH, JSON.stringify(out, null, 2));
  } catch (e) {
    console.warn("[build] could not write menubar.json:", e.message);
  }
}

function build(argv = process.argv.slice(2)) {
  const t0 = Date.now();
  const menubarOnly = argv.includes(MENUBAR_ONLY_FLAG);

  // Single shared read+parse of ~/.claude/projects, cached by file
  // mtime/size across builds — see loadTranscriptFiles().
  const transcriptFiles = loadTranscriptFiles();
  const rateLimitContext = deriveRateLimitContext(transcriptFiles);

  const tokens = buildTokens(transcriptFiles, rateLimitContext.rateLimitIntervals);
  // Cowork sessions — read once, used for window detection + data merging
  const coworkSessions = readCoworkSessions();
  const windowUsage = buildWindowUsage(transcriptFiles, coworkSessions);
  const config = readConfig();
  applyUsageConfig(config, windowUsage, tokens);

  if (menubarOnly) {
    delete tokens._prompts;
    writeMenubarJson(windowUsage, tokens.totals, tokens.extraTotals, config.extraPurchasedSeed ?? null, {
      usageCreditsBalance: config.usageCreditsBalance ?? null,
      usageCreditsUrl: config.usageCreditsUrl ?? config.reconciliationUrl ?? null,
      sessions: [...Object.values(tokens.sessions || {}), ...coworkSessions],
    });
    const ms = Date.now() - t0;
    console.log(`[build] wrote ${MENUBAR_JSON_PATH} — $${tokens.totals.cost.toFixed(2)} equiv · ${tokens.totals.messages} turns · ${ms}ms`);
    return;
  }

  const eventData = readAllEventFiles();
  maybeCleanup(eventData.oldFiles);
  // Re-scan after cleanup so the report reflects the new state.
  const fresh = process.argv.includes("--cleanup") ? readAllEventFiles() : eventData;
  const history = readJsonl(HISTORY_PATH);
  const enrichResult = enrichHistory(history, tokens._prompts);
  delete tokens._prompts; // internal, don't ship

  // Merge Cowork into tokens.sessions (sorted by lastTs desc, cap at 100)
  const coworkSessionEntries = coworkSessions.map(s => ({
    sessionId: s.sessionId, project: s.project, model: s.model,
    counts: s.counts, cost: s.cost, extraCost: 0,
    firstTs: s.firstTs, lastTs: s.lastTs, isCowork: true,
  }));
  tokens.sessions = [...tokens.sessions, ...coworkSessionEntries]
    .sort((a, b) => (b.lastTs || "").localeCompare(a.lastTs || ""))
    .slice(0, 100);

  // Merge Cowork into tokens.projects (aggregate cost + counts per task name)
  const coworkProjects = {};
  for (const s of coworkSessions) {
    if (!coworkProjects[s.project]) {
      coworkProjects[s.project] = { project: s.project, cost: 0, counts: { input_tokens: 0, output_tokens: 0, cache_creation_input_tokens: 0, cache_read_input_tokens: 0, messages: 0 }, isCowork: true };
    }
    const p = coworkProjects[s.project];
    p.cost += s.cost;
    if (s.counts) for (const k of Object.keys(p.counts)) p.counts[k] = (p.counts[k] || 0) + (s.counts[k] || 0);
  }
  tokens.projects = [...tokens.projects, ...Object.values(coworkProjects)]
    .sort((a, b) => b.cost - a.cost);

  // Merge Cowork runs into history as enriched entries
  for (const s of coworkSessions) {
    history.push({
      display: s.display,
      project: s.project,
      sessionId: s.sessionId,
      timestamp: s.timestamp,
      cost: s.cost,
      extraCost: 0,
      turns: s.turns,
      tokenCounts: s.tokenCounts,
      turnDetails: s.turnDetails,
      isCowork: true,
    });
  }

  const coworkToolEvents = buildCoworkToolEvents(coworkSessions);
  const mergedEvents = [...fresh.events, ...coworkToolEvents]
    .filter(e => e.timestamp)
    .sort((a, b) => new Date(a.timestamp).getTime() - new Date(b.timestamp).getTime());

  const data = {
    generatedAt: new Date().toISOString(),
    ...(config.extraPurchasedSeed != null ? { extraPurchasedSeed: config.extraPurchasedSeed } : {}),
    tokens,
    stats: buildStats(mergedEvents, history),
    history,
    events: mergedEvents,
    windowUsage,
    maintenance: {
      eventFiles: fresh.rotated,
      oldFiles: fresh.oldFiles.map(f => f.name),
    },
  };
  const js = `// Generated by scripts/build.js — do not edit\nwindow.TRACKER_DATA = ${JSON.stringify(data)};\n`;
  writeAtomic(OUTPUT, js);
  writeMenubarJson(windowUsage, data.tokens.totals, tokens.extraTotals, config.extraPurchasedSeed ?? null, {
    usageCreditsBalance: config.usageCreditsBalance ?? null,
    usageCreditsUrl: config.usageCreditsUrl ?? config.reconciliationUrl ?? null,
    sessions: tokens.sessions,
  });
  const ms = Date.now() - t0;
  const kb = (js.length / 1024).toFixed(1);
  console.log(`[build] wrote data.js (${kb} KB) — $${data.tokens.totals.cost.toFixed(2)} equiv · ${data.tokens.totals.messages} turns · ${ms}ms`);
  console.log(`[build] history costs attached: ${enrichResult.matched} matched, ${enrichResult.unmatched} unmatched`);
}

// Export internals for testing; skip build when required as a module.
if (typeof module !== "undefined" && module.exports && require.main !== module) {
  module.exports = {
    getPricing, calcCost, zeroCounts, addCounts, slugToPath,
    isRealPrompt, extractPromptText, enrichHistory, readJsonl, toLADate,
    applyUsageConfig, buildMenubarData,
    buildModelAlert,
    extractRecord, deriveRateLimitContext,
  };
} else {
  build();
}

if (require.main === module && process.argv.includes("--watch")) {
  console.log("[build] watching for changes... (Ctrl+C to stop)");
  let timer = null;
  const debounced = () => { clearTimeout(timer); timer = setTimeout(build, 800); };
  // Watch projects dir, events file, history file
  try { fs.watch(PROJECTS_DIR, { recursive: true }, debounced); } catch (e) { console.warn("[build] cannot watch projects dir:", e.message); }
  try { if (fs.existsSync(EVENTS_FILE)) fs.watch(EVENTS_FILE, debounced); } catch {}
  try { if (fs.existsSync(HISTORY_PATH)) fs.watch(HISTORY_PATH, debounced); } catch {}
}
