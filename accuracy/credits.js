#!/usr/bin/env node
/**
 * credits.js — scrape the real Usage credits balance (claude.ai) and API credit
 * balance (platform.claude.com) and write ~/.claude/claude-credits.json for the
 * menu bar. Unlike scrape.js this DOES parse numbers: a balance is a single
 * labelled dollar figure, and the menu bar needs it as data.
 *
 *   node credits.js
 *
 * Reuses scrape.js's browser attach (CDP by default), so Chrome must be logged
 * into both sites (see launch_chrome.sh). A section that cannot be read keeps
 * its last good balance with its old asOf, so the menu bar can show staleness.
 */
const fs = require("fs");
const path = require("path");
const { SNAPSHOTS_DIR, CREDITS_PATH } = require("./lib/paths");
const { getContext, acquireScraperPage, parkScraperPage, readBodyText, looksLikeLoginWall } = require("./lib/browser");

const USAGE_URL = "https://claude.ai/settings/usage";
const API_URL = "https://platform.claude.com/settings/billing";
const API_LIMIT_URL = "https://platform.claude.com/settings/spend-limits";
const CODEX_URL = "https://chatgpt.com/settings/usage?tab=overview";

const MONEY = "\\$\\s*([\\d,]+(?:\\.\\d{1,2})?)";

function money(re, text) {
  const m = re.exec(text || "");
  return m ? Number(m[1].replace(/,/g, "")) : null;
}

function firstMoney(patterns, text) {
  for (const re of patterns) {
    const v = money(re, text);
    if (v !== null) return v;
  }
  return null;
}

function parseUsageCredits(text) {
  const t = text || "";
  const auto = /Auto-reload\s*(On|Off)/i.exec(t);
  const month = new RegExp(`${MONEY}\\s*of\\s*${MONEY}\\s*this month`, "i").exec(t);
  const toNum = (v) => Number(v.replace(/,/g, ""));
  return {
    balance: firstMoney([
      new RegExp(`${MONEY}\\s*Current balance`, "i"),
      new RegExp(`Usage credits[\\s\\S]{0,300}?${MONEY}`, "i"),
    ], t),
    spent: month ? toNum(month[1]) : money(new RegExp(`${MONEY}\\s*spent`, "i"), t),
    monthlyLimit: month ? toNum(month[2]) : money(new RegExp(`${MONEY}\\s*Monthly spend limit`, "i"), t),
    autoReload: auto ? auto[1][0].toUpperCase() + auto[1].slice(1).toLowerCase() : null,
  };
}

function parseApiCredits(text) {
  const balance = firstMoney([
    new RegExp(`Credit balance[\\s\\S]{0,300}?${MONEY}`, "i"),
    new RegExp(`${MONEY}\\s*(?:remaining\\s+)?(?:credit\\s+)?balance`, "i"),
  ], text);
  return { balance };
}

// "Usage limit resets": spendable resets shown on the official pages. Both pages
// print expiries as e.g. "Dec 15, 8:59 PM PST" with no year, so the year is
// inferred as the next occurrence of that date.
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const TZ_OFFSET_HOURS = { PST: -8, PDT: -7 };
const EXPIRY_RE = /expires?\s+([A-Z][a-z]{2})\s+(\d{1,2}),\s*(\d{1,2}):(\d{2})\s*([AP]M)\s*([A-Z]{3})/gi;

function parseExpiries(section, now = new Date()) {
  const out = new Set();
  for (const m of section.matchAll(EXPIRY_RE)) {
    const month = MONTHS.indexOf(m[1][0].toUpperCase() + m[1].slice(1).toLowerCase());
    const offset = TZ_OFFSET_HOURS[m[6].toUpperCase()];
    if (month < 0 || offset === undefined) continue;
    const hour = (Number(m[3]) % 12) + (m[5].toUpperCase() === "PM" ? 12 : 0);
    let year = now.getUTCFullYear();
    let epoch = Date.UTC(year, month, Number(m[2]), hour - offset, Number(m[4])) / 1000;
    if (epoch < now.getTime() / 1000 - 31 * 86400) {
      year += 1;
      epoch = Date.UTC(year, month, Number(m[2]), hour - offset, Number(m[4])) / 1000;
    }
    out.add(epoch);
  }
  return [...out].sort((a, b) => a - b);
}

function resetsSection(text, startRe, endRe) {
  const start = startRe.exec(text || "");
  if (!start) return null;
  const rest = text.slice(start.index + start[0].length);
  const end = rest.search(endRe);
  return end >= 0 ? rest.slice(0, end) : rest.slice(0, 600);
}

function parseClaudeResets(text, now = new Date()) {
  const section = resetsSection(text, /Limit resets/i, /Claude Duet credit|Cloud session credits|Usage credits/i);
  if (section === null) return { available: null, expiries: [] };
  const count = /(\d+)\s+available/i.exec(section);
  const available = count ? Number(count[1]) : /no resets/i.test(section) ? 0 : null;
  return { available, expiries: parseExpiries(section, now) };
}

function parseCodexResets(text, now = new Date()) {
  const section = resetsSection(text, /Usage limit resets/i, /\nCredits\b|Credit usage history/i);
  if (section === null) return { available: null, expiries: [] };
  const count = /Available\s+(\d+)/i.exec(section);
  return { available: count ? Number(count[1]) : null, expiries: parseExpiries(section, now) };
}

// The Codex page shows the 5-hour limit only as a countdown ("Resets in 1h 28m"),
// so the reset time is the capture time plus that countdown.
function parseCodexFiveHour(text, now = new Date()) {
  const m = /5-hour limit\s+Resets in((?:\s*\d+\s*[dhm])+)\s+(\d+)%\s+(left|used)/i.exec(text || "");
  if (!m) return null;
  const unitSec = { d: 86400, h: 3600, m: 60 };
  let sec = 0;
  for (const [, n, unit] of m[1].matchAll(/(\d+)\s*([dhm])/gi)) sec += Number(n) * unitSec[unit.toLowerCase()];
  return { pct: Number(m[2]), isRemaining: m[3].toLowerCase() === "left", resetEpoch: Math.floor(now.getTime() / 1000) + sec };
}

// The "use usage credits past a plan limit" switch has no text of its own, so
// read its aria-checked state from the DOM.
async function readUsageSwitch(page) {
  const checked = await page.evaluate(() => {
    const el = document.querySelector('[role="switch"][aria-label="Usage credits"]');
    return el ? el.getAttribute("aria-checked") : null;
  }).catch(() => null);
  return { enabled: checked === null ? null : checked === "true" };
}

function parseApiLimit(text) {
  return {
    spent: money(new RegExp(`${MONEY}\\s*spent`, "i"), text),
    monthlyLimit: money(new RegExp(`Monthly spend limit\\s*${MONEY}`, "i"), text),
  };
}

async function capture(page, key, url, parse, extract, ready = "balance") {
  let text = "";
  let finalUrl = url;
  let extra = {};
  try {
    await page.goto(url, { waitUntil: "domcontentloaded", timeout: 45000 });
    const deadline = Date.now() + 25000;
    while (Date.now() < deadline) {
      await page.waitForTimeout(1500);
      text = await readBodyText(page);
      finalUrl = page.url();
      if (parse(text)[ready] !== null || looksLikeLoginWall(finalUrl, text)) break;
    }
    if (extract) extra = await extract(page);
  } catch (e) {
    text = text || (await readBodyText(page));
    return { text, status: "error", error: e.message };
  }
  fs.mkdirSync(SNAPSHOTS_DIR, { recursive: true });
  fs.writeFileSync(path.join(SNAPSHOTS_DIR, `credits-${key}.txt`), `URL: ${finalUrl}\n\n${text}`);
  const values = { ...parse(text), ...extra };
  if (values[ready] !== null) return { text, values, status: "ok" };
  return { text, status: looksLikeLoginWall(finalUrl, text) ? "login" : "unparsed" };
}

function mergeSection(previous, result, now) {
  if (result.status === "ok") return { ...result.values, asOf: now, status: "ok" };
  return { ...(previous || {}), status: result.status };
}

async function main() {
  let chromium;
  try {
    ({ chromium } = require("playwright"));
  } catch {
    console.error("Playwright not installed. Run: cd accuracy && npm i -D playwright");
    process.exit(3);
  }

  let context, browser, cleanup;
  try {
    ({ context, browser, cleanup } = await getContext(chromium, { headless: true }));
  } catch (e) {
    console.error(e.message);
    process.exit(4);
  }

  let page = null;
  let usage, api, apiLimit, codex;
  try {
    page = await acquireScraperPage(context, { browser });
    usage = await capture(page, "usage", USAGE_URL, parseUsageCredits, readUsageSwitch);
    api = await capture(page, "api", API_URL, parseApiCredits);
    apiLimit = await capture(page, "api-limit", API_LIMIT_URL, parseApiLimit, undefined, "monthlyLimit");
    codex = await capture(page, "codex", CODEX_URL,
      (t) => ({ ...parseCodexResets(t), fiveHour: parseCodexFiveHour(t) }), undefined, "available");
  } finally {
    await parkScraperPage(page);
    await cleanup();
  }

  let previous = {};
  try { previous = JSON.parse(fs.readFileSync(CREDITS_PATH, "utf8")); } catch {}
  const now = new Date().toISOString();
  const out = {
    updatedAt: now,
    usage: mergeSection(previous.usage, usage, now),
    api: mergeSection(previous.api, api, now),
  };
  // Claude's resets come from the usage page already captured above, so they
  // cost no extra page load.
  const claudeResets = parseClaudeResets(usage.text);
  out.resets = {
    claude: mergeSection(previous.resets && previous.resets.claude, {
      values: claudeResets,
      status: claudeResets.available !== null ? "ok" : usage.status === "ok" ? "unparsed" : usage.status,
    }, now),
    codex: mergeSection(previous.resets && previous.resets.codex, codex, now),
  };
  if (apiLimit.status === "ok") {
    out.api.monthlyLimit = apiLimit.values.monthlyLimit;
    out.api.spent = apiLimit.values.spent;
  }
  fs.writeFileSync(CREDITS_PATH, JSON.stringify(out, null, 2));
  console.log(`[credits] usage=${out.usage.status} api=${out.api.status} resets.claude=${out.resets.claude.status} resets.codex=${out.resets.codex.status}`);
}

module.exports = { parseUsageCredits, parseApiCredits, parseApiLimit, parseClaudeResets, parseCodexResets, parseCodexFiveHour, mergeSection };

if (require.main === module) {
  main().catch((e) => { console.error(e); process.exit(1); });
}
