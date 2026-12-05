#!/usr/bin/env node
/**
 * credits_control.js — change the spend controls on the official pages by
 * driving the logged-in Chrome (there is no API for these). Used by the menu bar.
 *
 *   node credits_control.js usage-switch on|off   "use usage credits past a plan limit"
 *   node credits_control.js usage-cap <dollars>   claude.ai monthly spend limit
 *   node credits_control.js api-cap <dollars>     Console organization monthly spend limit
 *
 * Every change is re-read from the page afterwards; a mismatch exits non-zero.
 * On success credits.js is re-run so the menu bar shows the new values.
 */
const path = require("path");
const { execFileSync } = require("child_process");
const { getContext, acquireScraperPage, parkScraperPage, readBodyText } = require("./lib/browser");
const { parseUsageCredits, parseApiLimit } = require("./credits");

const USAGE_URL = "https://claude.ai/settings/usage";
const API_LIMIT_URL = "https://platform.claude.com/settings/spend-limits";

function parseDollars(raw) {
  const n = Number(raw);
  if (!Number.isFinite(n) || n <= 0 || n > 100000) throw new Error(`Invalid dollar amount: ${raw}`);
  return String(Math.round(n * 100) / 100);
}

async function waitForText(page, read, expected) {
  const deadline = Date.now() + 10000;
  while (Date.now() < deadline) {
    await page.waitForTimeout(700);
    if (read(await readBodyText(page)) === expected) return;
  }
  throw new Error(`Page did not show the new value (${expected}) after saving`);
}

async function usageSwitch(page, state) {
  const want = state === "on";
  const toggle = page.locator('[role="switch"][aria-label="Usage credits"]');
  await toggle.waitFor({ timeout: 15000 });
  if ((await toggle.getAttribute("aria-checked")) === String(want)) return;
  await toggle.click();
  const deadline = Date.now() + 10000;
  while (Date.now() < deadline) {
    await page.waitForTimeout(700);
    if ((await toggle.getAttribute("aria-checked")) === String(want)) return;
  }
  throw new Error(`Switch did not turn ${state}`);
}

async function usageCap(page, dollars) {
  await page.getByRole("button", { name: /^Manage$/ }).first().click();
  const input = page.getByRole("textbox", { name: "Monthly spend limit" });
  await input.fill(dollars);
  await page.getByRole("button", { name: "Set spend limit" }).click();
  await waitForText(page, (t) => String(parseUsageCredits(t).monthlyLimit), String(Number(dollars)));
}

async function apiCap(page, dollars) {
  await page.getByRole("button", { name: "Adjust limit" }).first().click();
  const dialog = page.locator('[role="dialog"]');
  await dialog.locator('input[type="text"]').first().fill(dollars);
  await dialog.getByRole("button", { name: "Update limit" }).click();
  await waitForText(page, (t) => String(parseApiLimit(t).monthlyLimit), String(Number(dollars)));
}

const ACTIONS = {
  "usage-switch": { url: USAGE_URL, run: (page, arg) => {
    if (arg !== "on" && arg !== "off") throw new Error("usage-switch needs on|off");
    return usageSwitch(page, arg);
  } },
  "usage-cap": { url: USAGE_URL, run: (page, arg) => usageCap(page, parseDollars(arg)) },
  "api-cap": { url: API_LIMIT_URL, run: (page, arg) => apiCap(page, parseDollars(arg)) },
};

async function main() {
  const [action, arg] = process.argv.slice(2);
  const spec = ACTIONS[action];
  if (!spec) {
    console.error(`Usage: credits_control.js ${Object.keys(ACTIONS).join("|")} <value>`);
    process.exit(2);
  }
  const { chromium } = require("playwright");
  const { context, browser, cleanup } = await getContext(chromium, { headless: true });
  let failure = null;
  let page = null;
  try {
    page = await acquireScraperPage(context, { browser });
    await page.goto(spec.url, { waitUntil: "domcontentloaded", timeout: 45000 });
    await page.waitForTimeout(6000);
    await spec.run(page, arg);
  } catch (e) {
    failure = e;
  } finally {
    await parkScraperPage(page);
    await cleanup();
  }
  if (failure) {
    console.error(`[credits_control] ${action} failed: ${failure.message}`);
    process.exit(1);
  }
  console.log(`[credits_control] ${action} ${arg} ok`);
  execFileSync(process.execPath, [path.join(__dirname, "credits.js")], { stdio: "inherit" });
}

if (require.main === module) {
  main().catch((e) => { console.error(e); process.exit(1); });
}
