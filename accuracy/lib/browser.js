/**
 * Shared Playwright browser helpers for credits.js and credits_control.js.
 */
const { PROFILE_DIR } = require("./paths");

const BROWSER_MODE = (process.env.ACCURACY_BROWSER || "cdp").toLowerCase();
const CDP_ENDPOINT = process.env.ACCURACY_CDP_ENDPOINT || "http://127.0.0.1:9222";

async function getContext(chromium, { headless }) {
  if (BROWSER_MODE === "cdp") {
    let browser;
    try {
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
  getContext,
  looksLikeLoginWall,
  readBodyText,
};
