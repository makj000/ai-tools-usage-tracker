#!/usr/bin/env node
'use strict';

const assert = require('assert');
const { SCRAPER_IDLE_URL, ensurePageTarget, acquireScraperPage, parkScraperPage } = require('../lib/browser.js');
const { parseUsageCredits, parseApiCredits, parseApiLimit, parseClaudeResets, parseCodexResets, parseCodexFiveHour, mergeSection } = require('../credits.js');

let passed = 0;
let failed = 0;

function test(name, fn) {
  try {
    fn();
    passed += 1;
    console.log(`  PASS  ${name}`);
  } catch (error) {
    failed += 1;
    console.log(`  FAIL  ${name}`);
    console.log(`        ${error.message}`);
  }
}

console.log('\ncredits parsing');

const USAGE_TEXT = [
  'Usage credits',
  'Turn on usage credits to keep using Claude if you hit a limit. Learn more',
  '$7.79 spent',
  'Resets Jun 1',
  '78% used',
  '$10',
  'Monthly spend limit',
  'Adjust limit',
  '$10.38',
  'Current balance·',
  'Auto-reload',
  'Off',
  'Buy usage credits',
].join('\n');

test('parses usage credits balance, spend, cap and auto-reload', () => {
  assert.deepStrictEqual(parseUsageCredits(USAGE_TEXT), {
    balance: 10.38, spent: 7.79, monthlyLimit: 10, autoReload: 'Off',
  });
});

test('usage credits returns null balance on a page without one', () => {
  assert.strictEqual(parseUsageCredits('Plan usage limits\n70% used').balance, null);
});

test('parses thousands separators', () => {
  assert.strictEqual(parseUsageCredits('$1,234.50\nCurrent balance').balance, 1234.5);
});

test('parses API credit balance in both label orders', () => {
  assert.strictEqual(parseApiCredits('Credit balance\n$12.34').balance, 12.34);
  assert.strictEqual(parseApiCredits('$5.00\nRemaining balance').balance, 5);
  assert.strictEqual(parseApiCredits('Billing\nNo data').balance, null);
});

test('failed scrape keeps the last good balance and its asOf', () => {
  const previous = { balance: 3, asOf: '2026-10-28T10:00:00.000Z', status: 'ok' };
  const merged = mergeSection(previous, { status: 'login' }, '2026-10-28T12:00:00.000Z');
  assert.deepStrictEqual(merged, { balance: 3, asOf: '2026-10-28T10:00:00.000Z', status: 'login' });
});

test('parses the current claude.ai usage page layout', () => {
  const text = [
    'Usage credits',
    'Available for any task. Promotional credits are used before purchased credits.',
    '$40.06',
    'Monthly spend limit',
    '$10.56 of $10 this month · Auto-reload off',
  ].join('\n');
  assert.deepStrictEqual(parseUsageCredits(text), {
    balance: 40.06, spent: 10.56, monthlyLimit: 10, autoReload: 'Off',
  });
});

test('parses the Console organization spend limit', () => {
  const text = 'Spend limits\nOrganization limit\n$15.55 spent\nResets Nov 1, 2026 (UTC)\n62% used\nMonthly spend limit\n$25\nAdjust limit';
  assert.deepStrictEqual(parseApiLimit(text), { spent: 15.55, monthlyLimit: 25 });
});

test('failed scrape keeps the last switch state', () => {
  const previous = { balance: 3, enabled: true, asOf: 'x', status: 'ok' };
  assert.strictEqual(mergeSection(previous, { status: 'unparsed' }, 'y').enabled, true);
});

test('parses the Console billing page with description between label and amount', () => {
  const text = 'Billing\nCredit balance\nCredits are used by the API, Claude Code, and playground.\n$3.16\nBuy credits';
  assert.strictEqual(parseApiCredits(text).balance, 3.16);
});

console.log('\nusage limit resets');

const NOW = new Date('2026-12-01T23:20:00Z');
const PST_EPOCH = (m, d, h, min) => Date.UTC(2026, m, d, h + 8, min) / 1000;

const CLAUDE_RESETS_TEXT = [
  'This week', 'Resets Friday 11:00 PM', '61% used',
  'Limit resets', '3 available', 'Full reset · 3', '', 'All expire Dec 15, 8:59 PM PST', 'Reset for free',
  'Claude Duet credit', 'This week', '$500 in promotional credit each week until December 31, 2026 at 11:59 PM PST. Unused credit expires each week.',
  'Usage credits', '$10.57',
].join('\n');

const CODEX_RESETS_TEXT = [
  'Weekly limit', 'Resets in 1d 3h', '34% left',
  'Usage limit resets', 'Use a reset to restore your 5-hour limit, weekly limit, or both', 'Available', '2', 'History',
  'Full reset (Weekly + 5 hr)', 'Expires Dec 12, 1:23 PM PST', 'Use reset',
  'Full reset (Weekly + 5 hr)', 'Expires Dec 25, 9:53 PM PST', 'Use reset',
  'Credits', '0 credits remaining', 'Expires Jan 3, 1:00 PM PST',
].join('\n');

test('parses the Claude limit resets count and expiry from the usage page', () => {
  assert.deepStrictEqual(parseClaudeResets(CLAUDE_RESETS_TEXT, NOW), {
    available: 3, expiries: [PST_EPOCH(11, 15, 20, 59)],
  });
});

test('Claude page with no resets reports zero available', () => {
  const text = 'Limit resets\n\nNo resets right now\n\nWhen you get one, it shows up here with its expiry date.\nCloud session credits';
  assert.deepStrictEqual(parseClaudeResets(text, NOW), { available: 0, expiries: [] });
});

test('Claude page without a limit resets section reports unknown, not zero', () => {
  assert.strictEqual(parseClaudeResets('This week\n61% used', NOW).available, null);
});

test('parses the Codex resets count and every expiry, ignoring text after the Credits section', () => {
  assert.deepStrictEqual(parseCodexResets(CODEX_RESETS_TEXT, NOW), {
    available: 2, expiries: [PST_EPOCH(11, 12, 13, 23), PST_EPOCH(11, 25, 21, 53)],
  });
});

test('Codex page without a resets section reports unknown, not zero', () => {
  assert.strictEqual(parseCodexResets('5-hour limit\n51% left', NOW).available, null);
});

test('parses the Codex 5-hour countdown into a reset time', () => {
  const text = '5-hour limit\nResets in 1h 28m\n100% left\nWeekly limit\nResets in 4d 15h\n16% left';
  assert.deepStrictEqual(parseCodexFiveHour(text, NOW), {
    pct: 100, isRemaining: true, resetEpoch: Math.floor(NOW.getTime() / 1000) + 88 * 60,
  });
  assert.strictEqual(parseCodexFiveHour('5-hour limit\n51% left', NOW), null);
});

test('infers next year for an expiry date that already passed', () => {
  const text = 'Usage limit resets\nAvailable\n1\nExpires Jan 3, 1:00 PM PST\nCredits';
  assert.deepStrictEqual(parseCodexResets(text, NOW).expiries, [Date.UTC(2027, 0, 3, 21, 0) / 1000]);
});

test('failed resets scrape keeps the last good count and its asOf', () => {
  const previous = { available: 2, expiries: [1], asOf: '2026-12-01T10:00:00.000Z', status: 'ok' };
  assert.deepStrictEqual(
    mergeSection(previous, { status: 'login' }, '2026-12-01T12:00:00.000Z'),
    { available: 2, expiries: [1], asOf: '2026-12-01T10:00:00.000Z', status: 'login' }
  );
});

async function asyncTest(name, fn) {
  try {
    await fn();
    passed += 1;
    console.log(`  PASS  ${name}`);
  } catch (error) {
    failed += 1;
    console.log(`  FAIL  ${name}`);
    console.log(`        ${error.message}`);
  }
}

function fakeFetch(targets, { failPut = false } = {}) {
  const calls = [];
  const fn = async (url, opts = {}) => {
    const method = opts.method || 'GET';
    calls.push(`${method} ${url}`);
    const ok = !(failPut && method === 'PUT');
    return { ok, status: ok ? 200 : 500, json: async () => targets };
  };
  return { fn, calls };
}

(async () => {
  console.log('\nbrowser attach');

  await asyncTest('opens a blank tab when Chrome has no open window', async () => {
    const { fn, calls } = fakeFetch([{ type: 'service_worker' }]);
    assert.strictEqual(await ensurePageTarget('http://x:9222', fn), true);
    assert.deepStrictEqual(calls, ['GET http://x:9222/json/list', 'PUT http://x:9222/json/new?about:blank']);
  });

  await asyncTest('leaves Chrome alone when a page is already open', async () => {
    const { fn, calls } = fakeFetch([{ type: 'page' }]);
    assert.strictEqual(await ensurePageTarget('http://x:9222', fn), false);
    assert.deepStrictEqual(calls, ['GET http://x:9222/json/list']);
  });

  await asyncTest('reports a failed tab creation instead of claiming success', async () => {
    const { fn } = fakeFetch([], { failPut: true });
    await assert.rejects(ensurePageTarget('http://x:9222', fn), /returned HTTP 500/);
  });

  function fakePage(url, { closed = false } = {}) {
    const navs = [];
    return {
      url: () => url,
      isClosed: () => closed,
      goto: async (u) => { navs.push(u); url = u; },
      navs,
    };
  }

  await asyncTest('acquireScraperPage reuses the existing dedicated scraper tab over user or blank tabs', async () => {
    const userTab = fakePage('https://mail.google.com/');
    const blankTab = fakePage('about:blank');
    const scraperTab = fakePage(SCRAPER_IDLE_URL);
    let newPageCalled = false;
    const context = {
      pages: () => [userTab, blankTab, scraperTab],
      newPage: async () => { newPageCalled = true; return fakePage('about:blank'); },
    };
    const picked = await acquireScraperPage(context);
    assert.strictEqual(picked, scraperTab);
    assert.strictEqual(newPageCalled, false);
  });

  await asyncTest('acquireScraperPage reuses a bare about:blank tab when no dedicated tab exists', async () => {
    const userTab = fakePage('https://docs.google.com/spreadsheets/d/1');
    const blankTab = fakePage('about:blank');
    const context = {
      pages: () => [userTab, blankTab],
      newPage: async () => { throw new Error('should not call newPage'); },
    };
    const picked = await acquireScraperPage(context);
    assert.strictEqual(picked, blankTab);
  });

  await asyncTest('acquireScraperPage opens a background tab over CDP instead of hijacking user tabs', async () => {
    const userTab = fakePage('https://claude.ai/artifact/abc');
    const created = fakePage(SCRAPER_IDLE_URL);
    const cdpCalls = [];
    let detached = false;
    let resolveWait;
    const context = {
      pages: () => [userTab],
      waitForEvent: (ev) => {
        assert.strictEqual(ev, 'page');
        return new Promise((r) => { resolveWait = r; });
      },
      newPage: async () => { throw new Error('should not call foreground newPage in CDP mode'); },
    };
    const browser = {
      newBrowserCDPSession: async () => ({
        send: async (method, params) => {
          cdpCalls.push({ method, params });
          resolveWait(created);
        },
        detach: async () => { detached = true; },
      }),
    };
    const picked = await acquireScraperPage(context, { browser });
    assert.strictEqual(picked, created);
    assert.deepStrictEqual(cdpCalls, [{
      method: 'Target.createTarget',
      params: { url: SCRAPER_IDLE_URL, background: true },
    }]);
    assert.strictEqual(detached, true);
  });

  await asyncTest('acquireScraperPage falls back to context.newPage when not using CDP', async () => {
    const created = fakePage('about:blank');
    const context = {
      pages: () => [fakePage('https://example.com/')],
      newPage: async () => created,
    };
    const picked = await acquireScraperPage(context, { browser: null });
    assert.strictEqual(picked, created);
  });

  await asyncTest('parkScraperPage navigates an open page to SCRAPER_IDLE_URL and ignores closed/null pages', async () => {
    const p = fakePage('https://chatgpt.com/settings/usage?tab=overview');
    await parkScraperPage(p);
    assert.deepStrictEqual(p.navs, [SCRAPER_IDLE_URL]);
    const closed = fakePage('https://claude.ai/settings/usage', { closed: true });
    await parkScraperPage(closed);
    assert.deepStrictEqual(closed.navs, []);
    await parkScraperPage(null);
  });

  console.log(`\n${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
