#!/usr/bin/env node
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");

const ROOT = path.dirname(__dirname);
const DATA_DIR = path.join(ROOT, "data");
const OUTPUT = path.join(DATA_DIR, "data.js");
const ANTIGRAVITY_DIR = path.join(os.homedir(), ".gemini", "antigravity-cli");
const HISTORY_PATH = path.join(ANTIGRAVITY_DIR, "history.jsonl");
const CONVERSATIONS_DIR = path.join(ANTIGRAVITY_DIR, "conversations");
const BRAIN_DIR = path.join(ANTIGRAVITY_DIR, "brain");
const LOG_DIR = path.join(ANTIGRAVITY_DIR, "log");
const USAGE_CACHE_PATH = path.join(ANTIGRAVITY_DIR, "usage-cache.json");
const MENUBAR_JSON_PATH = path.join(ANTIGRAVITY_DIR, "antigravity-tracker-menubar.json");
const TIME_ZONE = "America/Los_Angeles";
const MENUBAR_ONLY_FLAG = "--menubar-only";
const FORCE_USAGE_FLAG = "--force-usage";

const FIVE_HOUR_WINDOW_SEC = 5 * 3600;
const WEEKLY_CYCLE_DAYS = 7;
const MENUBAR_LOOKBACK_DAYS = 14;
const USAGE_CACHE_IDLE_TTL_MS = 3 * 60 * 1000;
const USAGE_CACHE_ACTIVE_MIN_INTERVAL_MS = 30 * 1000;
const AGY_USAGE_TIMEOUT_MS = 15 * 1000;

// Estimated API-equivalent pricing per million tokens (USD).
// Used to weight hourly quota burn for the weekly sparkline (Antigravity's
// /usage notes that quota is consumed proportionally to token cost) and to
// show estimated API-equivalent spend on the local dashboard.
const MODEL_PRICING = [
  { match: /opus/i,                     pricing: { input: 15.0, output: 75.0, cacheRead: 1.50 } },
  { match: /sonnet/i,                   pricing: { input: 3.0,  output: 15.0, cacheRead: 0.30 } },
  { match: /neon/i,                     pricing: { input: 2.0,  output: 12.0, cacheRead: 0.20 } },
  { match: /carbon|orchestrator|pro/i,  pricing: { input: 1.25, output: 10.0, cacheRead: 0.125 } },
  { match: /hydrogen|flash/i,           pricing: { input: 0.30, output: 2.50, cacheRead: 0.03 } },
];
const DEFAULT_PRICING = { input: 1.25, output: 10.0, cacheRead: 0.125 };

function getModelPricing(model) {
  const name = String(model || "");
  for (const entry of MODEL_PRICING) {
    if (entry.match.test(name)) return entry.pricing;
  }
  return DEFAULT_PRICING;
}

function calcTurnCost(turn) {
  const p = getModelPricing(turn.model);
  const input = Math.max(0, Number(turn.inputTokens) || 0);
  const cacheRead = Math.max(0, Number(turn.cacheReadTokens) || 0);
  const output = Math.max(0, Number(turn.outputTokens) || 0);
  return (input * p.input + cacheRead * p.cacheRead + output * p.output) / 1_000_000;
}

function readJsonl(filePath) {
  if (!fs.existsSync(filePath)) return [];
  return fs.readFileSync(filePath, "utf8")
    .split("\n")
    .filter(Boolean)
    .map((line) => {
      try {
        return JSON.parse(line);
      } catch {
        return null;
      }
    })
    .filter(Boolean);
}

function formatDateParts(epochMs) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: TIME_ZONE,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false,
  }).formatToParts(new Date(epochMs));
  const values = Object.fromEntries(parts.filter((part) => part.type !== "literal").map((part) => [part.type, part.value]));
  if (values.hour === "24") values.hour = "00";
  return values;
}

function dateKey(epochMs) {
  const values = formatDateParts(epochMs);
  return `${values.year}-${values.month}-${values.day}`;
}

function formatResetDetail(epochSeconds) {
  if (!Number.isInteger(epochSeconds)) return null;
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: TIME_ZONE,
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

function dateOnlyDiffDays(startDateStr, endDateStr) {
  const start = new Date(`${startDateStr}T12:00:00Z`);
  const end = new Date(`${endDateStr}T12:00:00Z`);
  return Math.round((end.getTime() - start.getTime()) / (24 * 60 * 60 * 1000));
}

function shiftDateStr(dateStr, days) {
  const d = new Date(`${dateStr}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}-${String(d.getUTCDate()).padStart(2, "0")}`;
}

function laDayFraction(nowMs) {
  const p = formatDateParts(nowMs);
  return (Number(p.hour) * 3600 + Number(p.minute) * 60 + Number(p.second)) / 86400;
}

function buildWeeklyCycle(todayDateStr, resetEpoch, nowMs) {
  if (!Number.isInteger(resetEpoch)) return null;
  const resetDate = new Date(resetEpoch * 1000);
  const resetParts = formatDateParts(resetDate.getTime());
  const resetDateStr = `${resetParts.year}-${resetParts.month}-${resetParts.day}`;
  const includesResetDate =
    Number(resetParts.hour) !== 0 ||
    Number(resetParts.minute) !== 0 ||
    Number(resetParts.second) !== 0;
  const cycleEndDateStr = includesResetDate ? resetDateStr : shiftDateStr(resetDateStr, -1);
  const cycleStartDateStr = shiftDateStr(cycleEndDateStr, -(WEEKLY_CYCLE_DAYS - 1));
  const daysElapsed = Math.max(0, dateOnlyDiffDays(cycleStartDateStr, todayDateStr));
  const dayFraction = Number.isFinite(nowMs) ? laDayFraction(nowMs) : 1;
  const activeDots = Math.min(WEEKLY_CYCLE_DAYS, daysElapsed + dayFraction);
  return {
    totalDots: WEEKLY_CYCLE_DAYS,
    activeDots,
    resetEpoch,
  };
}

function shortProjectName(workspace) {
  if (!workspace) return "unknown";
  const parts = workspace.replace(/\/$/, "").split("/").filter(Boolean);
  return parts.slice(-2).join("/") || workspace;
}

function buildProjects(history) {
  const projects = new Map();
  for (const entry of history) {
    if (!entry.workspace) continue;
    const bucket = projects.get(entry.workspace) || {
      workspace: entry.workspace,
      shortProject: shortProjectName(entry.workspace),
      prompts: 0,
      conversations: new Set(),
      lastActivityAtEpochMs: 0,
      lastPrompt: "",
    };
    bucket.prompts += 1;
    if (entry.conversationId) bucket.conversations.add(entry.conversationId);
    if (entry.timestamp > bucket.lastActivityAtEpochMs) {
      bucket.lastActivityAtEpochMs = entry.timestamp;
      bucket.lastPrompt = entry.display || "";
    }
    projects.set(entry.workspace, bucket);
  }
  return Array.from(projects.values())
    .map((project) => {
      const { conversations, ...fields } = project;
      return {
        ...fields,
        conversationCount: conversations.size,
        lastActivityAt: project.lastActivityAtEpochMs ? new Date(project.lastActivityAtEpochMs).toISOString() : null,
      };
    })
    .sort((a, b) => b.prompts - a.prompts || b.lastActivityAtEpochMs - a.lastActivityAtEpochMs);
}

function buildDaily(history, turns = []) {
  const daily = new Map();
  const ensure = (date) => {
    let bucket = daily.get(date);
    if (!bucket) {
      bucket = {
        date,
        prompts: 0,
        conversations: new Set(),
        turns: 0,
        tokens: 0,
        inputTokens: 0,
        cacheReadTokens: 0,
        outputTokens: 0,
        estCost: 0,
      };
      daily.set(date, bucket);
    }
    return bucket;
  };
  for (const entry of history) {
    if (!Number.isFinite(entry.timestamp)) continue;
    const bucket = ensure(dateKey(entry.timestamp));
    bucket.prompts += 1;
    if (entry.conversationId) bucket.conversations.add(entry.conversationId);
  }
  for (const turn of turns) {
    if (!Number.isFinite(turn.tsMs)) continue;
    const bucket = ensure(dateKey(turn.tsMs));
    bucket.turns += 1;
    bucket.tokens += turn.totalTokens;
    bucket.inputTokens += turn.inputTokens;
    bucket.cacheReadTokens += turn.cacheReadTokens;
    bucket.outputTokens += turn.outputTokens;
    bucket.estCost += turn.estCost;
  }
  return Array.from(daily.values())
    .map((entry) => ({
      date: entry.date,
      prompts: entry.prompts,
      conversations: entry.conversations.size,
      turns: entry.turns,
      tokens: entry.tokens,
      inputTokens: entry.inputTokens,
      cacheReadTokens: entry.cacheReadTokens,
      outputTokens: entry.outputTokens,
      estCost: +entry.estCost.toFixed(4),
    }))
    .sort((a, b) => a.date.localeCompare(b.date));
}

function buildModelSummary(turns) {
  const models = new Map();
  for (const turn of turns) {
    const key = turn.model || "unknown";
    const bucket = models.get(key) || {
      model: key,
      turns: 0,
      inputTokens: 0,
      cacheReadTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
      estCost: 0,
    };
    bucket.turns += 1;
    bucket.inputTokens += turn.inputTokens;
    bucket.cacheReadTokens += turn.cacheReadTokens;
    bucket.outputTokens += turn.outputTokens;
    bucket.totalTokens += turn.totalTokens;
    bucket.estCost += turn.estCost;
    models.set(key, bucket);
  }
  return Array.from(models.values())
    .map((m) => ({ ...m, estCost: +m.estCost.toFixed(4) }))
    .sort((a, b) => b.estCost - a.estCost || b.totalTokens - a.totalTokens);
}

function readTranscriptTurns(brainDir = BRAIN_DIR, options = {}) {
  const empty = { turns: [], latestMtimeMs: 0 };
  if (!fs.existsSync(brainDir)) return empty;
  const cutoffMs = Number.isFinite(options.sinceMs) ? options.sinceMs : null;
  const turns = [];
  let latestMtimeMs = 0;

  let entries = [];
  try {
    entries = fs.readdirSync(brainDir, { withFileTypes: true });
  } catch {
    return empty;
  }

  for (const entry of entries) {
    if (!entry.isDirectory()) continue;
    const transcriptPath = path.join(brainDir, entry.name, ".system_generated", "logs", "transcript.jsonl");
    let stat;
    try {
      stat = fs.statSync(transcriptPath);
    } catch {
      continue;
    }
    if (stat.mtimeMs > latestMtimeMs) latestMtimeMs = stat.mtimeMs;
    if (cutoffMs != null && stat.mtimeMs < cutoffMs) continue;

    let raw;
    try {
      raw = fs.readFileSync(transcriptPath, "utf8");
    } catch {
      continue;
    }
    for (const line of raw.split("\n")) {
      if (!line) continue;
      let rec;
      try {
        rec = JSON.parse(line);
      } catch {
        continue;
      }
      if (rec.type !== "PLANNER_RESPONSE") continue;
      const tsMs = Date.parse(rec.created_at || "");
      if (!Number.isFinite(tsMs)) continue;
      if (cutoffMs != null && tsMs < cutoffMs) continue;
      const inputTokens = typeof rec.input_tokens === "number" ? Math.max(0, rec.input_tokens) : 0;
      const cacheReadTokens = typeof rec.cache_read_tokens === "number" ? Math.max(0, rec.cache_read_tokens) : 0;
      const outputTokens = typeof rec.output_tokens === "number" ? Math.max(0, rec.output_tokens) : 0;
      const totalTokens = inputTokens + cacheReadTokens + outputTokens;
      if (totalTokens <= 0) continue;
      const turn = {
        conversationId: entry.name,
        tsMs,
        model: rec.model || "unknown",
        inputTokens,
        cacheReadTokens,
        outputTokens,
        totalTokens,
      };
      turn.estCost = calcTurnCost(turn);
      turns.push(turn);
    }
  }

  turns.sort((a, b) => a.tsMs - b.tsMs);
  return { turns, latestMtimeMs };
}

function readConversationStorage(conversationsDir = CONVERSATIONS_DIR) {
  if (!fs.existsSync(conversationsDir)) return { databaseCount: 0, totalBytes: 0 };
  let databaseCount = 0;
  let totalBytes = 0;
  for (const entry of fs.readdirSync(conversationsDir, { withFileTypes: true })) {
    if (!entry.isFile() || !entry.name.endsWith(".db")) continue;
    databaseCount += 1;
    try {
      totalBytes += fs.statSync(path.join(conversationsDir, entry.name)).size;
    } catch {}
  }
  return { databaseCount, totalBytes };
}

function parseDurationSeconds(text) {
  const match = text.match(/Resets in (?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?/i);
  if (!match) return null;
  return (Number(match[1]) || 0) * 3600 + (Number(match[2]) || 0) * 60 + (Number(match[3]) || 0);
}

function parseLogEpochSeconds(fileName, line) {
  const yearMatch = fileName.match(/cli-(\d{4})/);
  const lineMatch = line.match(/^[A-Z](\d{2})(\d{2}) (\d{2}):(\d{2}):(\d{2})\./);
  if (!yearMatch || !lineMatch) return null;
  const [, month, day, hour, minute, second] = lineMatch;
  const localDate = new Date(
    Number(yearMatch[1]),
    Number(month) - 1,
    Number(day),
    Number(hour),
    Number(minute),
    Number(second)
  );
  return Math.floor(localDate.getTime() / 1000);
}

function readQuotaState(logDir = LOG_DIR, nowSec = Math.floor(Date.now() / 1000)) {
  if (!fs.existsSync(logDir)) return { exhausted: false, resetEpoch: null, observedAt: null, hitEpochs: [] };
  let latest = null;
  const hitEpochs = [];
  for (const entry of fs.readdirSync(logDir, { withFileTypes: true })) {
    if (!entry.isFile() || !/^cli-\d{8}_\d{6}\.log$/.test(entry.name)) continue;
    let lines;
    try {
      lines = fs.readFileSync(path.join(logDir, entry.name), "utf8").split("\n");
    } catch {
      continue;
    }
    for (const line of lines) {
      if (!line.includes("RESOURCE_EXHAUSTED") || !line.includes("Individual quota reached")) continue;
      const durationSeconds = parseDurationSeconds(line);
      const observedAt = parseLogEpochSeconds(entry.name, line);
      if (durationSeconds == null || observedAt == null) continue;
      hitEpochs.push(observedAt * 1000);
      if (!latest || observedAt > latest.observedAt) {
        latest = { observedAt, resetEpoch: observedAt + durationSeconds };
      }
    }
  }
  if (!latest || latest.resetEpoch <= nowSec) {
    return { exhausted: false, resetEpoch: null, observedAt: latest?.observedAt ?? null, hitEpochs };
  }
  return { exhausted: true, resetEpoch: latest.resetEpoch, observedAt: latest.observedAt, hitEpochs };
}

function resolveAgyBin() {
  if (process.env.AGY_BIN) return process.env.AGY_BIN;
  const candidates = [
    path.join(os.homedir(), ".local", "bin", "agy"),
    "/opt/homebrew/bin/agy",
    "/usr/local/bin/agy",
  ];
  for (const candidate of candidates) {
    try {
      fs.accessSync(candidate, fs.constants.X_OK);
      return candidate;
    } catch {}
  }
  return "agy";
}

function parseIsoResetEpoch(resetTime) {
  if (!resetTime || typeof resetTime !== "string") return null;
  const ms = Date.parse(resetTime);
  if (!Number.isFinite(ms)) return null;
  const sec = Math.floor(ms / 1000);
  // Antigravity returns 1970-01-01T00:00:00Z when a quota bucket has not started yet.
  if (sec <= 86400) return null;
  return sec;
}

function parseUsageCommandOutput(rawOutput, fetchedAtMs = Date.now()) {
  if (!rawOutput || typeof rawOutput !== "string") return null;
  const trimmed = rawOutput.trim();
  let parsed = null;
  try {
    parsed = JSON.parse(trimmed);
  } catch {
    const start = trimmed.indexOf("{");
    const end = trimmed.lastIndexOf("}");
    if (start === -1 || end <= start) return null;
    try {
      parsed = JSON.parse(trimmed.slice(start, end + 1));
    } catch {
      return null;
    }
  }
  if (!parsed || parsed.status !== "SUCCESS") return null;
  const groupsRaw = parsed?.command?.data?.groups;
  if (!Array.isArray(groupsRaw) || groupsRaw.length === 0) return null;

  const groups = [];
  const bucketsById = {};
  for (const group of groupsRaw) {
    const groupBuckets = [];
    for (const bucket of group.buckets || []) {
      if (!bucket || typeof bucket.remaining_fraction !== "number") continue;
      const remainingFraction = Math.max(0, Math.min(1, bucket.remaining_fraction));
      const usedFraction = Math.max(0, Math.min(1, 1 - remainingFraction));
      const resetEpoch = parseIsoResetEpoch(bucket.reset_time);
      const normalized = {
        id: bucket.id || `${group.name || "unknown"}-${bucket.window || "unknown"}`,
        name: bucket.name || bucket.window || "Limit",
        groupName: group.name || "Antigravity",
        window: bucket.window || null,
        description: bucket.description || null,
        remainingFraction: +remainingFraction.toFixed(6),
        usedFraction: +usedFraction.toFixed(6),
        resetTime: resetEpoch ? bucket.reset_time : null,
        resetEpoch,
      };
      groupBuckets.push(normalized);
      bucketsById[normalized.id] = normalized;
    }
    groups.push({
      name: group.name || "Antigravity",
      description: group.description || null,
      buckets: groupBuckets,
    });
  }

  return {
    fetchedAt: new Date(fetchedAtMs).toISOString(),
    fetchedAtMs,
    source: "agy-cli",
    groups,
    bucketsById,
  };
}

function readCachedUsage(cachePath = USAGE_CACHE_PATH) {
  if (!fs.existsSync(cachePath)) return null;
  try {
    const parsed = JSON.parse(fs.readFileSync(cachePath, "utf8"));
    if (!parsed || typeof parsed !== "object" || !parsed.bucketsById) return null;
    return parsed;
  } catch {
    return null;
  }
}

function shouldRefreshUsage(cache, options = {}) {
  if (options.forceUsage) return true;
  if (!cache || !Number.isFinite(cache.fetchedAtMs)) return true;
  const nowMs = options.nowMs ?? Date.now();
  const nowSec = Math.floor(nowMs / 1000);
  const ageMs = nowMs - cache.fetchedAtMs;

  const idleTtlMs = options.idleTtlMs ?? USAGE_CACHE_IDLE_TTL_MS;
  if (ageMs >= idleTtlMs) return true;

  // Refresh promptly if a cached reset timestamp has elapsed so post-reset quota shows immediately.
  const buckets = Object.values(cache.bucketsById || {});
  if (buckets.some((b) => Number.isInteger(b?.resetEpoch) && b.resetEpoch <= nowSec && (b.usedFraction || 0) > 0)) {
    return true;
  }

  // During active conversations, refresh after a short cooldown whenever transcripts advance.
  const latestMtimeMs = options.latestTranscriptMtimeMs ?? 0;
  const activeCooldownMs = options.activeCooldownMs ?? USAGE_CACHE_ACTIVE_MIN_INTERVAL_MS;
  if (latestMtimeMs > cache.fetchedAtMs && ageMs >= activeCooldownMs) {
    return true;
  }

  return false;
}

function fetchLiveUsageFromCli(options = {}) {
  const agyBin = options.agyBin || resolveAgyBin();
  const timeout = options.timeoutMs ?? AGY_USAGE_TIMEOUT_MS;
  try {
    const output = execFileSync(agyBin, ["-p", "/usage", "--output-format", "json"], {
      encoding: "utf8",
      timeout,
      maxBuffer: 4 * 1024 * 1024,
      stdio: ["ignore", "pipe", "ignore"],
    });
    return parseUsageCommandOutput(output, options.nowMs ?? Date.now());
  } catch {
    return null;
  }
}

function loadLiveUsage(options = {}) {
  if (options.liveUsage !== undefined) return options.liveUsage;
  const cachePath = options.cachePath || USAGE_CACHE_PATH;
  const cached = readCachedUsage(cachePath);
  const nowMs = options.nowMs ?? Date.now();
  if (!shouldRefreshUsage(cached, {
    forceUsage: options.forceUsage,
    nowMs,
    latestTranscriptMtimeMs: options.latestTranscriptMtimeMs,
  })) {
    return cached;
  }
  const fresh = fetchLiveUsageFromCli({ nowMs, agyBin: options.agyBin, timeoutMs: options.timeoutMs });
  if (fresh) {
    try {
      writeAtomic(cachePath, JSON.stringify(fresh, null, 2));
    } catch {}
    return fresh;
  }
  return cached ? { ...cached, stale: true } : null;
}

function findBucket(liveUsage, preferredIds, windowType) {
  if (!liveUsage || !liveUsage.bucketsById) return null;
  for (const id of preferredIds) {
    if (liveUsage.bucketsById[id]) return liveUsage.bucketsById[id];
  }
  const all = Object.values(liveUsage.bucketsById);
  return all.find((b) => b.window === windowType) || null;
}

function buildWeeklySpark(turns, weeklyResetEpochSec, nowSec, hitEpochs = []) {
  if (!Number.isInteger(weeklyResetEpochSec) || weeklyResetEpochSec <= nowSec) return null;
  if (!Array.isArray(turns) || turns.length === 0) return null;

  const HOUR_MS = 60 * 60 * 1000;
  const windowEndMs = weeklyResetEpochSec * 1000;
  const windowStartMs = Math.floor((windowEndMs - 7 * 24 * HOUR_MS) / HOUR_MS) * HOUR_MS;
  const nowMs = nowSec * 1000;

  const hourlyCost = {};
  let observedTotal = 0;
  for (const turn of turns) {
    if (!Number.isFinite(turn.tsMs) || turn.tsMs < windowStartMs || turn.tsMs >= nowMs) continue;
    const weight = turn.estCost > 0 ? turn.estCost : (turn.totalTokens || 0) / 1_000_000;
    if (weight <= 0) continue;
    const hourEpoch = Math.floor(turn.tsMs / HOUR_MS) * HOUR_MS;
    hourlyCost[hourEpoch] = (hourlyCost[hourEpoch] || 0) + weight;
    observedTotal += weight;
  }
  if (observedTotal <= 0) return null;

  const hourly = [];
  for (let t = windowStartMs; t < windowEndMs && t < nowMs; t += HOUR_MS) {
    hourly.push({ epoch: Math.floor(t / 1000), cost: +(hourlyCost[t] || 0).toFixed(6) });
  }
  if (!hourly.length) return null;

  const maxedHours = [...new Set(
    (hitEpochs || [])
      .filter((ms) => ms >= windowStartMs && ms < nowMs)
      .map((ms) => Math.floor((Math.floor(ms / HOUR_MS) * HOUR_MS) / 1000))
  )];

  return {
    windowStartEpoch: Math.floor(windowStartMs / 1000),
    windowEndEpoch: weeklyResetEpochSec,
    hourly,
    maxedHours,
  };
}

function buildQuotaMetric(bucket, windowSeconds, nowSec) {
  if (!bucket) return null;
  const hasValidReset = Number.isInteger(bucket.resetEpoch) && bucket.resetEpoch > 86400;
  const resetExpired = hasValidReset && bucket.resetEpoch <= nowSec;
  const usedFraction = resetExpired ? 0 : Math.max(0, Math.min(1, bucket.usedFraction ?? (1 - (bucket.remainingFraction ?? 1))));
  const endEpoch = hasValidReset && !resetExpired ? bucket.resetEpoch : null;
  const startEpoch = endEpoch != null && windowSeconds ? endEpoch - windowSeconds : null;
  const pctRounded = Math.round(usedFraction * 100);
  return {
    usage: pctRounded,
    ceiling: 100,
    pct: +usedFraction.toFixed(4),
    usageDisplay: `${pctRounded}% used`,
    ceilingDisplay: null,
    detail: endEpoch != null ? formatResetDetail(endEpoch) : (usedFraction === 0 ? "ready" : null),
    startEpoch,
    endEpoch,
    isRemaining: false,
  };
}

function buildMenubarData(quota, options = {}) {
  const nowSec = options.nowSec ?? Math.floor(Date.now() / 1000);
  const liveUsage = options.liveUsage || null;
  const turns = options.turns || [];
  const todayDate = dateKey(nowSec * 1000);

  const geminiFiveHour = findBucket(liveUsage, ["gemini-5h"], "5h");
  const geminiWeekly = findBucket(liveUsage, ["gemini-weekly"], "weekly");
  const thirdPartyFiveHour = liveUsage?.bucketsById?.["3p-5h"] || null;
  const thirdPartyWeekly = liveUsage?.bucketsById?.["3p-weekly"] || null;

  let primary = null;
  let secondary = null;
  let primaryLabel = null;
  let secondaryLabel = "weekly";

  if (geminiFiveHour || geminiWeekly) {
    primaryLabel = "5h used";
    secondaryLabel = "Week used";
    primary = buildQuotaMetric(geminiFiveHour, FIVE_HOUR_WINDOW_SEC, nowSec);
    secondary = buildQuotaMetric(geminiWeekly, null, nowSec);
  }

  // Fallback to log-detected quota exhaustion if live usage isn't available yet.
  if (!secondary && quota?.exhausted) {
    secondary = {
      usage: 100,
      ceiling: 100,
      pct: 1,
      usageDisplay: "100% used",
      ceilingDisplay: null,
      detail: quota.resetEpoch ? formatResetDetail(quota.resetEpoch) : null,
      startEpoch: null,
      endEpoch: quota.resetEpoch,
      isRemaining: false,
    };
  }

  // If 3P (Claude/GPT) models inside Antigravity have any active usage, surface
  // the higher-pressure bucket as the optional tertiary row.
  let tertiaryLabel = null;
  let tertiary = null;
  const thirdPartyFiveHourMetric = buildQuotaMetric(thirdPartyFiveHour, FIVE_HOUR_WINDOW_SEC, nowSec);
  const thirdPartyWeeklyMetric = buildQuotaMetric(thirdPartyWeekly, null, nowSec);
  if ((thirdPartyFiveHourMetric?.pct || 0) > 0 || (thirdPartyWeeklyMetric?.pct || 0) > 0) {
    if ((thirdPartyFiveHourMetric?.pct || 0) >= (thirdPartyWeeklyMetric?.pct || 0)) {
      tertiaryLabel = "Claude/GPT 5h";
      tertiary = thirdPartyFiveHourMetric;
    } else {
      tertiaryLabel = "Claude/GPT week";
      tertiary = thirdPartyWeeklyMetric;
    }
  }

  const weeklyResetEpoch = Number.isInteger(secondary?.endEpoch) ? secondary.endEpoch : null;
  const weeklyCycle = buildWeeklyCycle(todayDate, weeklyResetEpoch, nowSec * 1000);
  const weeklySpark = buildWeeklySpark(turns, weeklyResetEpoch, nowSec, quota?.hitEpochs || []);

  return {
    updatedAt: new Date(nowSec * 1000).toISOString(),
    title: "Antigravity",
    reportPath: path.resolve(ROOT, "report.html"),
    primaryLabel,
    secondaryLabel,
    tertiaryLabel,
    primary,
    secondary,
    tertiary,
    weekly: secondary,
    weeklyCycle,
    weeklySpark,
  };
}

function loadTrackerData(options = {}) {
  const nowMs = options.nowMs ?? Date.now();
  const nowSec = Math.floor(nowMs / 1000);
  const menubarOnly = Boolean(options.menubarOnly);
  const cutoffMs = menubarOnly ? nowMs - MENUBAR_LOOKBACK_DAYS * 24 * 60 * 60 * 1000 : null;

  const { turns, latestMtimeMs } = readTranscriptTurns(options.brainDir || BRAIN_DIR, { sinceMs: cutoffMs });
  const quota = readQuotaState(options.logDir || LOG_DIR, nowSec);
  const liveUsage = loadLiveUsage({
    ...options,
    nowMs,
    latestTranscriptMtimeMs: latestMtimeMs,
  });

  if (menubarOnly) {
    return {
      turns,
      quota,
      liveUsage,
      overview: { promptCount: 0, conversationCount: 0, turnCount: turns.length },
    };
  }

  const history = readJsonl(options.historyPath || HISTORY_PATH)
    .filter((entry) => Number.isFinite(entry.timestamp))
    .sort((a, b) => b.timestamp - a.timestamp);
  const projects = buildProjects(history);
  const daily = buildDaily(history, turns);
  const models = buildModelSummary(turns);
  const storage = readConversationStorage(options.conversationsDir || CONVERSATIONS_DIR);
  const conversationIds = new Set([
    ...history.map((entry) => entry.conversationId).filter(Boolean),
    ...turns.map((turn) => turn.conversationId).filter(Boolean),
  ]);
  const activeDays = new Set([
    ...history.map((entry) => dateKey(entry.timestamp)),
    ...turns.map((turn) => dateKey(turn.tsMs)),
  ]);
  const totalInputTokens = turns.reduce((sum, t) => sum + t.inputTokens, 0);
  const totalCacheReadTokens = turns.reduce((sum, t) => sum + t.cacheReadTokens, 0);
  const totalOutputTokens = turns.reduce((sum, t) => sum + t.outputTokens, 0);
  const totalTokens = totalInputTokens + totalCacheReadTokens + totalOutputTokens;
  const totalEstCost = turns.reduce((sum, t) => sum + t.estCost, 0);

  return {
    generatedAt: new Date(nowMs).toISOString(),
    provider: "antigravity",
    overview: {
      promptCount: history.length,
      conversationCount: Math.max(conversationIds.size, storage.databaseCount),
      projectCount: projects.length,
      activeDays: activeDays.size,
      databaseCount: storage.databaseCount,
      databaseBytes: storage.totalBytes,
      turnCount: turns.length,
      inputTokens: totalInputTokens,
      cacheReadTokens: totalCacheReadTokens,
      outputTokens: totalOutputTokens,
      totalTokens,
      estCost: +totalEstCost.toFixed(4),
    },
    quota,
    liveUsage,
    models,
    projects,
    daily,
    turns,
    recentPrompts: history.slice(0, 100).map((entry) => ({
      text: entry.display || "",
      workspace: entry.workspace || "unknown",
      shortProject: shortProjectName(entry.workspace),
      conversationId: entry.conversationId || null,
      timestamp: new Date(entry.timestamp).toISOString(),
    })),
  };
}

function writeAtomic(target, content) {
  fs.mkdirSync(path.dirname(target), { recursive: true });
  const temp = `${target}.tmp.${process.pid}`;
  fs.writeFileSync(temp, content);
  fs.renameSync(temp, target);
}

function main(argv = process.argv.slice(2)) {
  const menubarOnly = argv.includes(MENUBAR_ONLY_FLAG);
  const forceUsage = argv.includes(FORCE_USAGE_FLAG) || argv.includes("--force");
  const nowMs = Date.now();
  const data = loadTrackerData({ menubarOnly, forceUsage, nowMs });

  if (!menubarOnly) {
    const { turns, ...dashboardData } = data;
    writeAtomic(OUTPUT, `window.TRACKER_DATA = ${JSON.stringify(dashboardData)};\n`);
  }

  const menubarData = buildMenubarData(data.quota, {
    liveUsage: data.liveUsage,
    turns: data.turns,
    nowSec: Math.floor(nowMs / 1000),
  });
  try {
    writeAtomic(MENUBAR_JSON_PATH, JSON.stringify(menubarData, null, 2));
  } catch (error) {
    if (menubarOnly) throw error;
    console.warn(`[antigravity build] could not write menubar data: ${error.message}`);
  }
  const target = menubarOnly ? MENUBAR_JSON_PATH : OUTPUT;
  const pctSummary = menubarData.primary || menubarData.secondary
    ? ` (5h: ${menubarData.primary?.usageDisplay ?? "n/a"}, weekly: ${menubarData.secondary?.usageDisplay ?? "n/a"})`
    : "";
  console.log(`[antigravity build] wrote ${target}${pctSummary}`);
}

if (require.main === module) main();

module.exports = {
  buildDaily,
  buildMenubarData,
  buildModelSummary,
  buildProjects,
  buildQuotaMetric,
  buildWeeklyCycle,
  buildWeeklySpark,
  calcTurnCost,
  getModelPricing,
  loadTrackerData,
  parseDurationSeconds,
  parseIsoResetEpoch,
  parseLogEpochSeconds,
  parseUsageCommandOutput,
  readCachedUsage,
  readConversationStorage,
  readJsonl,
  readQuotaState,
  readTranscriptTurns,
  resolveAgyBin,
  shouldRefreshUsage,
  shortProjectName,
};
