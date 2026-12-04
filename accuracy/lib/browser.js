/**
 * Shared Playwright browser helpers for credits.js and credits_control.js.
 */
const { PROFILE_DIR } = require("./paths");

const BROWSER_MODE = (process.env.ACCURACY_BROWSER || "cdp").toLowerCase();
const CDP_ENDPOINT = process.env.ACCURACY_CDP_ENDPOINT || "http://127.0.0.1:9222";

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
    return { context, cleanup: async () => { try { await browser.close(); } catch {} } };
  }
  const context = await chromium.launchPersistentContext(PROFILE_DIR, {
    headless,
    viewport: { width: 1280, height: 1400 },
  });
  return { context, cleanup: async () => { try { await context.close(); } catch {} } };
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
  ensurePageTarget,
  getContext,
  looksLikeLoginWall,
  readBodyText,
};
