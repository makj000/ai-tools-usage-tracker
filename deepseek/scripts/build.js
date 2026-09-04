#!/usr/bin/env node
/**
 * DeepSeek tracker build script.
 *
 * Two data sources:
 *   1. Local DeepCode session usage — ~/.deepcode/projects/<project>/sessions-index.json
 *      (session-level token usage, per model, written by the DeepCode CLI).
 *   2. Live platform credit balance — https://api.deepseek.com/user/balance
 *      (API key from DEEPSEEK_API_KEY / API_KEY in the environment, or from
 *      ~/.deepseek/.env).
 *
 * Outputs:
 *   - deepseek/data/data.js                         (dashboard payload)
 *   - ~/.deepseek/deepseek-tracker-menubar.json     (menu bar payload)
 *
 * Run: node deepseek/scripts/build.js
 *      node deepseek/scripts/build.js --menubar-only   (skip dashboard output)
 */
"use strict";

const fs = require("fs");
const os = require("os");
const path = require("path");

const ROOT = path.dirname(__dirname);
const DATA_DIR = path.join(ROOT, "data");
const OUTPUT = path.join(DATA_DIR, "data.js");
const DEEPSEEK_DIR = path.join(os.homedir(), ".deepseek");
const ENV_FILE = path.join(DEEPSEEK_DIR, ".env");
const MENUBAR_JSON_PATH = path.join(DEEPSEEK_DIR, "deepseek-tracker-menubar.json");
const DEEPCODE_PROJECTS_DIR = path.join(os.homedir(), ".deepcode", "projects");
const BALANCE_URL = "https://api.deepseek.com/user/balance";
const USAGE_PAGE_URL = "https://platform.deepseek.com/usage";
const REQUEST_TIMEOUT_MS = 20000;
const TIME_ZONE = "America/Los_Angeles";
const MENUBAR_ONLY_FLAG = "--menubar-only";

// ---------------------------------------------------------------------------
// Local session usage (~/.deepcode)
// ---------------------------------------------------------------------------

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

function listProjectIndexes(projectsDir = DEEPCODE_PROJECTS_DIR) {
  if (!fs.existsSync(projectsDir)) return [];
  const indexes = [];
  for (const entry of fs.readdirSync(projectsDir, { withFileTypes: true })) {
    if (!entry.isDirectory()) continue;
    const indexPath = path.join(projectsDir, entry.name, "sessions-index.json");
    if (fs.existsSync(indexPath)) indexes.push(indexPath);
  }
  return indexes;
}

function dateKey(epochMs) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: TIME_ZONE,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(new Date(epochMs));
  const values = Object.fromEntries(
    parts.filter((part) => part.type !== "literal").map((part) => [part.type, part.value])
  );
  return `${values.year}-${values.month}-${values.day}`;
}

function shortProjectName(workspace) {
  if (!workspace) return "unknown";
  const parts = workspace.replace(/\/$/, "").split("/").filter(Boolean);
  return parts.slice(-2).join("/") || workspace;
}

function countMessageRoles(filePath) {
  const roles = { user: 0, assistant: 0 };
  for (const message of readJsonl(filePath)) {
    if (message && message.role === "user") roles.user += 1;
    else if (message && message.role === "assistant") roles.assistant += 1;
  }
  return roles;
}

function pickModel(entry) {
  const perModel = entry.usagePerModel || {};
  let best = null;
  let bestTokens = -1;
  for (const [model, usage] of Object.entries(perModel)) {
    const tokens = usage && typeof usage.total_tokens === "number" ? usage.total_tokens : 0;
    if (tokens > bestTokens) {
      best = model;
      bestTokens = tokens;
    }
  }
  return best || "unknown";
}

function normalizeSession(entry, projectDir, projectPath) {
  const usage = entry.usage || {};
  const perModel = entry.usagePerModel || {};
  const messages = readJsonl(path.join(projectDir, `${entry.id}.jsonl`));
  let userTurns = 0;
  let assistantTurns = 0;
  const messageEpochs = [];
  for (const message of messages) {
    if (message && message.role === "user") userTurns += 1;
    else if (message && message.role === "assistant") assistantTurns += 1;
    const epochMs = Date.parse((message && message.createTime) || "");
    if (Number.isFinite(epochMs)) messageEpochs.push(Math.floor(epochMs / 1000));
  }
  const createdAtMs = Date.parse(entry.createTime || "");
  const updatedAtMs = Date.parse(entry.updateTime || "");

  let tokens = usage.total_tokens;
  let inputTokens = usage.prompt_tokens;
  let outputTokens = usage.completion_tokens;
  let requests = usage.total_reqs;
  if (typeof tokens !== "number") {
    // Fall back to summing per-model usage when the top-level usage is absent.
    tokens = 0;
    inputTokens = 0;
    outputTokens = 0;
    requests = 0;
    for (const modelUsage of Object.values(perModel)) {
      tokens += modelUsage && typeof modelUsage.total_tokens === "number" ? modelUsage.total_tokens : 0;
      inputTokens += modelUsage && typeof modelUsage.prompt_tokens === "number" ? modelUsage.prompt_tokens : 0;
      outputTokens += modelUsage && typeof modelUsage.completion_tokens === "number" ? modelUsage.completion_tokens : 0;
      requests += modelUsage && typeof modelUsage.total_reqs === "number" ? modelUsage.total_reqs : 0;
    }
  }
  if (typeof requests !== "number") {
    // Some session indexes only carry total_reqs inside usagePerModel.
    requests = 0;
    for (const modelUsage of Object.values(perModel)) {
      requests += modelUsage && typeof modelUsage.total_reqs === "number" ? modelUsage.total_reqs : 0;
    }
  }

  return {
    id: entry.id || null,
    summary: entry.summary || "",
    model: pickModel(entry),
    status: entry.status || "unknown",
    project: projectPath || null,
    shortProject: shortProjectName(projectPath),
    createTime: Number.isFinite(createdAtMs) ? new Date(createdAtMs).toISOString() : null,
    updateTime: Number.isFinite(updatedAtMs) ? new Date(updatedAtMs).toISOString() : null,
    tokens: tokens || 0,
    inputTokens: inputTokens || 0,
    outputTokens: outputTokens || 0,
    cachedTokens: (usage.prompt_tokens_details && usage.prompt_tokens_details.cached_tokens)
      || usage.prompt_cache_hit_tokens || 0,
    requests: requests || 0,
    userTurns,
    assistantTurns,
    messageEpochs,
  };
}

function readSessions(projectsDir = DEEPCODE_PROJECTS_DIR) {
  const sessions = [];
  for (const indexPath of listProjectIndexes(projectsDir)) {
    let index;
    try {
      index = JSON.parse(fs.readFileSync(indexPath, "utf8"));
    } catch {
      continue;
    }
    const projectDir = path.dirname(indexPath);
    const projectPath = index.originalPath || null;
    for (const entry of index.entries || []) {
      sessions.push(normalizeSession(entry, projectDir, projectPath));
    }
  }
  return sessions.sort((a, b) => (b.createTime || "").localeCompare(a.createTime || ""));
}

function buildProjects(sessions) {
  const projects = new Map();
  for (const session of sessions) {
    if (!session.project) continue;
    const bucket = projects.get(session.project) || {
      workspace: session.project,
      shortProject: session.shortProject,
      sessions: 0,
      tokens: 0,
      inputTokens: 0,
      outputTokens: 0,
      cachedTokens: 0,
      requests: 0,
      userTurns: 0,
      lastActivityAt: null,
    };
    bucket.sessions += 1;
    bucket.tokens += session.tokens;
    bucket.inputTokens += session.inputTokens;
    bucket.outputTokens += session.outputTokens;
    bucket.cachedTokens += session.cachedTokens;
    bucket.requests += session.requests;
    bucket.userTurns += session.userTurns;
    if (!bucket.lastActivityAt || (session.updateTime || session.createTime) > bucket.lastActivityAt) {
      bucket.lastActivityAt = session.updateTime || session.createTime;
    }
    projects.set(session.project, bucket);
  }
  return Array.from(projects.values())
    .sort((a, b) => b.tokens - a.tokens || (b.lastActivityAt || "").localeCompare(a.lastActivityAt || ""));
}

function buildDaily(sessions) {
  const daily = new Map();
  for (const session of sessions) {
    if (!session.createTime) continue;
    const date = dateKey(Date.parse(session.createTime));
    const bucket = daily.get(date) || { date, tokens: 0, inputTokens: 0, outputTokens: 0, sessions: 0, requests: 0, userTurns: 0 };
    bucket.tokens += session.tokens;
    bucket.inputTokens += session.inputTokens;
    bucket.outputTokens += session.outputTokens;
    bucket.sessions += 1;
    bucket.requests += session.requests;
    bucket.userTurns += session.userTurns;
    daily.set(date, bucket);
  }
  return Array.from(daily.values()).sort((a, b) => a.date.localeCompare(b.date));
}

function buildHourly(sessions, nowSec = Math.floor(Date.now() / 1000), hours = 7 * 24) {
  const windowStart = Math.floor(nowSec / 3600) * 3600 - (hours - 1) * 3600;
  const windowEnd = windowStart + hours * 3600;
  const buckets = new Map();
  for (let i = 0; i < hours; i += 1) {
    buckets.set(windowStart + i * 3600, 0);
  }

  // Session indexes carry total tokens per session, not per hour. Distribute
  // each session's tokens over the hours that have messages in the window,
  // weighted by how many of that session's messages fell in each hour — a
  // message-count proxy for activity, since per-message token counts are not
  // recorded locally.
  for (const session of sessions) {
    const epochs = session.messageEpochs || [];
    if (!epochs.length || !session.tokens) continue;
    const totalMessages = epochs.length;
    const windowMessages = epochs.filter((epoch) => epoch >= windowStart && epoch < windowEnd);
    if (!windowMessages.length) continue;
    const windowTokens = session.tokens * (windowMessages.length / totalMessages);
    const hourCounts = new Map();
    for (const epoch of windowMessages) {
      const hour = Math.floor(epoch / 3600) * 3600;
      hourCounts.set(hour, (hourCounts.get(hour) || 0) + 1);
    }
    for (const [hour, count] of hourCounts) {
      buckets.set(hour, (buckets.get(hour) || 0) + windowTokens * (count / windowMessages.length));
    }
  }

  return Array.from(buckets.entries())
    .sort((a, b) => a[0] - b[0])
    .map(([epoch, tokens]) => ({ epoch, tokens: Math.round(tokens) }));
}

function buildModels(sessions) {
  const models = new Map();
  for (const session of sessions) {
    const bucket = models.get(session.model) || {
      model: session.model,
      sessions: 0,
      tokens: 0,
      inputTokens: 0,
      outputTokens: 0,
      cachedTokens: 0,
      requests: 0,
    };
    bucket.sessions += 1;
    bucket.tokens += session.tokens;
    bucket.inputTokens += session.inputTokens;
    bucket.outputTokens += session.outputTokens;
    bucket.cachedTokens += session.cachedTokens;
    bucket.requests += session.requests;
    models.set(session.model, bucket);
  }
  return Array.from(models.values()).sort((a, b) => b.tokens - a.tokens);
}

function sumBucket(sessions) {
  return sessions.reduce(
    (acc, session) => ({
      tokens: acc.tokens + session.tokens,
      inputTokens: acc.inputTokens + session.inputTokens,
      outputTokens: acc.outputTokens + session.outputTokens,
      cachedTokens: acc.cachedTokens + session.cachedTokens,
      sessions: acc.sessions + 1,
      requests: acc.requests + session.requests,
      userTurns: acc.userTurns + session.userTurns,
    }),
    { tokens: 0, inputTokens: 0, outputTokens: 0, cachedTokens: 0, sessions: 0, requests: 0, userTurns: 0 }
  );
}

function buildUsageSummary(sessions) {
  const now = new Date();
  const today = dateKey(now.getTime());
  const weekStart = new Date(now);
  weekStart.setDate(weekStart.getDate() - 6);
  const weekStartKey = dateKey(weekStart.getTime());

  const todaySessions = sessions.filter((session) => session.createTime && dateKey(Date.parse(session.createTime)) === today);
  const weekSessions = sessions.filter((session) => {
    if (!session.createTime) return false;
    const key = dateKey(Date.parse(session.createTime));
    return key >= weekStartKey && key <= today;
  });

  const total = sumBucket(sessions);
  const todaySummary = sumBucket(todaySessions);
  const weekSummary = sumBucket(weekSessions);

  return {
    today: {
      date: today,
      tokens: todaySummary.tokens,
      sessions: todaySummary.sessions,
      requests: todaySummary.requests,
      userTurns: todaySummary.userTurns,
    },
    week: {
      tokens: weekSummary.tokens,
      sessions: weekSummary.sessions,
      requests: weekSummary.requests,
      userTurns: weekSummary.userTurns,
    },
    total: {
      tokens: total.tokens,
      sessions: total.sessions,
      requests: total.requests,
      userTurns: total.userTurns,
    },
    inputTokens: total.inputTokens,
    outputTokens: total.outputTokens,
    cachedTokens: total.cachedTokens,
  };
}

function buildTrackerData(sessions, creditState) {
  const projects = buildProjects(sessions);
  const daily = buildDaily(sessions);
  const models = buildModels(sessions);
  const usage = buildUsageSummary(sessions);
  const activeDays = new Set(daily.map((entry) => entry.date));
  return {
    generatedAt: new Date().toISOString(),
    provider: "deepseek",
    overview: {
      sessionCount: sessions.length,
      promptCount: usage.total.userTurns,
      requestCount: usage.total.requests,
      totalTokens: usage.total.tokens,
      inputTokens: usage.inputTokens,
      outputTokens: usage.outputTokens,
      cachedTokens: usage.cachedTokens,
      projectCount: projects.length,
      activeDays: activeDays.size,
    },
    credit: creditState,
    models,
    projects,
    daily,
    sessions: sessions.slice(0, 200).map((session) => ({
      id: session.id,
      summary: session.summary,
      model: session.model,
      status: session.status,
      shortProject: session.shortProject,
      createTime: session.createTime,
      updateTime: session.updateTime,
      tokens: session.tokens,
      inputTokens: session.inputTokens,
      outputTokens: session.outputTokens,
      cachedTokens: session.cachedTokens,
      requests: session.requests,
      userTurns: session.userTurns,
    })),
  };
}

// ---------------------------------------------------------------------------
// Live platform credit balance (api.deepseek.com)
// ---------------------------------------------------------------------------

function readApiKey() {
  for (const value of [process.env.DEEPSEEK_API_KEY, process.env.API_KEY]) {
    if (value && value.trim()) return value.trim();
  }
  try {
    const text = fs.readFileSync(ENV_FILE, "utf8");
    for (const rawLine of text.split(/\r?\n/)) {
      const match = rawLine.match(/^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$/);
      if (!match) continue;
      const key = match[1];
      const value = match[2].replace(/^["']/, "").replace(/["']$/, "");
      if ((key === "DEEPSEEK_API_KEY" || key === "API_KEY") && value) {
        return value;
      }
    }
  } catch {
    // Fall through to the no-key state below.
  }
  return null;
}

function readPreviousMenubarData() {
  try {
    return JSON.parse(fs.readFileSync(MENUBAR_JSON_PATH, "utf8"));
  } catch {
    return {};
  }
}

async function fetchBalance(apiKey) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetch(BALANCE_URL, {
      method: "GET",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        Accept: "application/json",
      },
      signal: controller.signal,
    });
    if (!response.ok) {
      throw new Error(`HTTP ${response.status}${response.statusText ? ` ${response.statusText}` : ""}`.trim());
    }
    return await response.json();
  } finally {
    clearTimeout(timeout);
  }
}

function normalizeBalancePayload(payload) {
  const infos = Array.isArray(payload && payload.balance_infos) ? payload.balance_infos : [];
  const balances = infos.map((info) => ({
    currency: info && info.currency != null ? String(info.currency) : null,
    totalBalance: info && info.total_balance != null ? String(info.total_balance) : null,
    grantedBalance: info && info.granted_balance != null ? String(info.granted_balance) : null,
    toppedUpBalance: info && info.topped_up_balance != null ? String(info.topped_up_balance) : null,
  }));
  return {
    isAvailable: payload && payload.is_available !== false && balances.length > 0,
    balances,
  };
}

async function fetchCreditState() {
  const previous = readPreviousMenubarData();
  const apiKey = readApiKey();
  if (!apiKey) {
    return {
      isAvailable: false,
      error: "No DeepSeek API key found (set DEEPSEEK_API_KEY or add API_KEY to ~/.deepseek/.env)",
      balances: Array.isArray(previous.balances) ? previous.balances : [],
    };
  }
  try {
    const payload = await fetchBalance(apiKey);
    const normalized = normalizeBalancePayload(payload);
    return { ...normalized, error: null };
  } catch (error) {
    return {
      isAvailable: false,
      error: error && error.message ? error.message : String(error),
      balances: Array.isArray(previous.balances) ? previous.balances : [],
    };
  }
}

// ---------------------------------------------------------------------------
// Output
// ---------------------------------------------------------------------------

function writeAtomic(target, content) {
  fs.mkdirSync(path.dirname(target), { recursive: true });
  const temp = `${target}.tmp.${process.pid}`;
  fs.writeFileSync(temp, content);
  fs.renameSync(temp, target);
}

function buildMenubarData(usage, creditState, hourly) {
  return {
    updatedAt: new Date().toISOString(),
    title: "DeepSeek",
    usagePageUrl: USAGE_PAGE_URL,
    isAvailable: creditState.isAvailable,
    error: creditState.error || null,
    balances: creditState.balances || [],
    usage: {
      today: usage.today,
      week: usage.week,
      total: usage.total,
      inputTokens: usage.inputTokens,
      outputTokens: usage.outputTokens,
      cachedTokens: usage.cachedTokens,
      hourly: hourly || [],
    },
  };
}

async function main(argv = process.argv.slice(2)) {
  const menubarOnly = argv.includes(MENUBAR_ONLY_FLAG);
  const sessions = readSessions();
  const usage = buildUsageSummary(sessions);
  const hourly = buildHourly(sessions);
  const creditState = await fetchCreditState();

  writeAtomic(MENUBAR_JSON_PATH, JSON.stringify(buildMenubarData(usage, creditState, hourly), null, 2));

  if (!menubarOnly) {
    const data = buildTrackerData(sessions, creditState);
    writeAtomic(OUTPUT, `window.TRACKER_DATA = ${JSON.stringify(data)};\n`);
  }

  const usd = (creditState.balances || []).find((balance) => balance.currency === "USD");
  const balanceDisplay = usd ? `$${Number(usd.totalBalance).toFixed(2)}` : "balance unavailable";
  const target = menubarOnly ? MENUBAR_JSON_PATH : OUTPUT;
  console.log(
    `[deepseek build] wrote ${target} — ${usage.total.sessions} sessions · ${usage.total.tokens} tokens · ${balanceDisplay}`
  );
}

if (require.main === module) {
  main().catch((error) => {
    console.warn(`[deepseek build] failed: ${error && error.message ? error.message : error}`);
    process.exit(1);
  });
}

module.exports = {
  buildDaily,
  buildHourly,
  buildMenubarData,
  buildModels,
  buildProjects,
  buildTrackerData,
  buildUsageSummary,
  countMessageRoles,
  dateKey,
  fetchCreditState,
  listProjectIndexes,
  normalizeBalancePayload,
  pickModel,
  readApiKey,
  readJsonl,
  readSessions,
  shortProjectName,
};
