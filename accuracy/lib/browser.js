/**
 * Shared Playwright browser helpers for credits.js and credits_control.js.
 */
const { PROFILE_DIR } = require("./paths");

const BROWSER_MODE = (process.env.ACCURACY_BROWSER || "cdp").toLowerCase();
const CDP_ENDPOINT = process.env.ACCURACY_CDP_ENDPOINT || "http://127.0.0.1:9222";
const SCRAPER_IDLE_URL = "about:blank#ai-tools-usage-tracker";

// Chrome refuses Playwright's attach ("Browser context management is not
// supported") while it has no open window, e.g. after the user closes it.
async function ensurePageTarget(endpoint, fetchFn = fetch) {
  const call = async (url, opts = {}) => {
    const res = await fetchFn(url, { ...opts, signal: AbortSignal.timeout(5000) });
    if (!res.ok) throw new Error(`${opts.method || "GET"} ${url} returned HTTP ${res.status}`);
    return res;
  };
  const targets = await (await call(`${endpoint}/json/list`)).json();
  if (targets.some((t) => t.type === "page")) return false;
  await call(`${endpoint}/json/new?about:blank`, { method: "PUT" });
  return true;
}

async function getContext(chromium, { headless }) {
  if (BROWSER_MODE === "cdp") {
    let browser;
    try {
      await ensurePageTarget(CDP_ENDPOINT);
      browser = await chromium.connectOverCDP(CDP_ENDPOINT);
    } catch (e) {
      throw new Error(
        `Could not attach to Chrome at ${CDP_ENDPOINT} (${e.message}).\n` +
        `Start it first:  ./accuracy/launch_chrome.sh\n` +
        `(or set ACCURACY_BROWSER=bundled to use Playwright's own browser).`
      );
    }
    const contexts = browser.contexts();
    const context = contexts.length ? contexts[0] : await browser.newContext();
    return { context, browser, cleanup: async () => { try { await browser.close(); } catch {} } };
  }
  const context = await chromium.launchPersistentContext(PROFILE_DIR, {
    headless,
    viewport: { width: 1280, height: 1400 },
  });
  return { context, browser: null, cleanup: async () => { try { await context.close(); } catch {} } };
}

// Reuse a dedicated scraper tab (or bare about:blank) so we never hijack a
// user's open tabs or steal focus with foreground context.newPage() popups.
// If none exists in CDP mode, open one in the background via Target.createTarget.
async function acquireScraperPage(context, { browser = null, idleUrl = SCRAPER_IDLE_URL } = {}) {
  const openPages = context.pages().filter((p) => !p.isClosed());
  const dedicated = openPages.find((p) => p.url() === idleUrl);
  if (dedicated) return dedicated;
  const blank = openPages.find((p) => p.url() === "about:blank");
  if (blank) return blank;

  if (browser && typeof browser.newBrowserCDPSession === "function") {
    const cdp = await browser.newBrowserCDPSession();
    try {
      const pagePromise = context.waitForEvent("page", { timeout: 5000 });
      await cdp.send("Target.createTarget", { url: idleUrl, background: true });
      return await pagePromise;
    } finally {
      await cdp.detach().catch(() => {});
    }
  }
  return context.newPage();
}

async function parkScraperPage(page, { idleUrl = SCRAPER_IDLE_URL } = {}) {
  if (!page || page.isClosed()) return;
  try {
    await page.goto(idleUrl, { waitUntil: "domcontentloaded", timeout: 10000 });
  } catch {}
}

function looksLikeLoginWall(url, text) {
  const u = (url || "").toLowerCase();
  if (/\/(login|auth|signin|sign-in)\b/.test(u)) return true;
  const t = (text || "").toLowerCase();
  const asksLogin = /(log in|sign in|continue with google|welcome back)/.test(t);
  const hasUsage = /%|usage|limit|reset/.test(t);
  return asksLogin && !hasUsage;
}

async function readBodyText(page) {
  try { return await page.evaluate(() => (document.body ? document.body.innerText : "")); }
  catch { return ""; }
}

module.exports = {
  SCRAPER_IDLE_URL,
  ensurePageTarget,
  getContext,
  acquireScraperPage,
  parkScraperPage,
  looksLikeLoginWall,
  readBodyText,
};
