#!/usr/bin/env node
'use strict';

/**
 * 5h window warm-up scheduler.
 *
 * Staggers the 5-hour windows of Claude Code, Codex and Antigravity by sending
 * one tiny message per provider at a planned time each morning. The provider
 * whose previous window ended latest (worked latest last night) warms last.
 * Dry-run unless invoked with --send.
 */

const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const HOME = os.homedir();
const ROOT = path.resolve(__dirname, '..');
const STATE_PATH = path.join(__dirname, 'state.json');
const LOG_PATH = path.join(ROOT, 'logs', 'warmup.log');
const HISTORY_PATH = path.join(__dirname, 'history.jsonl');
const TABLE_PATH = path.join(__dirname, 'HISTORY.md');

const HOUR_S = 3600;
const WINDOW_S = 5 * HOUR_S;
const EARLIEST_HOUR_LA = 5;
const GAP_S = Math.round(WINDOW_S / 3);
const STALE_S = 2 * HOUR_S;
const LATE_S = 30 * 60;
const LATEST_HOUR_LA = 11;
const MAX_ATTEMPTS = 2;
const RETRY_BACKOFF_S = 2 * HOUR_S;
const TZ = 'America/Los_Angeles';

const PROVIDERS = [
  {
    name: 'claude',
    menubar: path.join(HOME, '.claude/claude-tracker-menubar.json'),
    cmd: ['claude', '-p', 'hi', '--model', 'haiku', '--no-session-persistence', '--strict-mcp-config', '--disable-slash-commands', '--tools', ''],
  },
  {
    name: 'codex',
    menubar: path.join(HOME, '.codex/codex-tracker-menubar.json'),
    cmd: ['codex', 'exec', '--ephemeral', '--skip-git-repo-check', '-s', 'read-only', 'hi'],
  },
  {
    name: 'antigravity',
    menubar: path.join(HOME, '.gemini/antigravity-cli/antigravity-tracker-menubar.json'),
    cmd: ['agy', '--mode', 'plan', '-p', 'hi'],
  },
];

function laParts(epochSec) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', hourCycle: 'h23',
  }).formatToParts(new Date(epochSec * 1000));
  const get = (t) => parts.find((p) => p.type === t).value;
  return { date: `${get('year')}-${get('month')}-${get('day')}`, hour: Number(get('hour')) };
}

function laEpoch(dateStr, hour) {
  const [y, m, d] = dateStr.split('-').map(Number);
  const base = Date.UTC(y, m - 1, d, hour) / 1000;
  for (const offsetH of [7, 8]) {
    const cand = base + offsetH * HOUR_S;
    const p = laParts(cand);
    if (p.date === dateStr && p.hour === hour) return cand;
  }
  throw new Error(`cannot resolve LA time ${dateStr} ${hour}:00`);
}

/**
 * input: [{ name, startEpoch, endEpoch, stale }] (epoch seconds, null when no window)
 * Returns [{ name, status, at }]; status is 'planned' | 'already-warm' | 'skipped-stale' | 'exhausted'.
 * exhaustedUntil (epoch s) marks a provider out of weekly/third-party quota: it takes no slot and the
 * remaining providers are spread by WINDOW_S / (number of remaining providers).
 */
function planWarmups(nowSec, input) {
  const earliestAll = laEpoch(laParts(nowSec).date, EARLIEST_HOUR_LA);
  const isExhausted = (p) => p.exhaustedUntil != null && p.exhaustedUntil > nowSec;
  const live = input.filter((p) => !p.stale);
  const usable = live.filter((p) => !isExhausted(p));
  const gap = Math.round(WINDOW_S / Math.max(1, usable.length));
  const result = [
    ...input.filter((p) => p.stale).map((p) => ({ name: p.name, status: 'skipped-stale', at: null })),
    ...live.filter(isExhausted).map((p) => ({ name: p.name, status: 'exhausted', at: null, until: p.exhaustedUntil })),
  ];

  const rows = usable.map((p) => ({
    ...p,
    earliest: Math.max(p.endEpoch || 0, earliestAll),
    active: p.endEpoch != null && p.endEpoch > nowSec,
  }));
  rows.sort((a, b) => a.earliest - b.earliest || a.name.localeCompare(b.name));

  let prev = null;
  const pending = [];
  for (const r of rows) {
    if (r.active && r.startEpoch != null && r.startEpoch >= earliestAll) {
      result.push({ name: r.name, status: 'already-warm', at: r.startEpoch });
      prev = Math.max(prev || 0, r.startEpoch);
    } else {
      pending.push(r);
    }
  }
  for (const r of pending) {
    const at = prev == null ? r.earliest : Math.max(r.earliest, prev + gap);
    result.push({ name: r.name, status: 'planned', at, gap });
    prev = at;
  }
  return result;
}

function parseResetSeconds(text) {
  const m = /resets? in\s+(?:(\d+)h)?\s*(?:(\d+)m)?\s*(?:(\d+)s)?/i.exec(text || '');
  if (!m || (!m[1] && !m[2] && !m[3])) return null;
  return Number(m[1] || 0) * HOUR_S + Number(m[2] || 0) * 60 + Number(m[3] || 0);
}

function isQuotaError(text) {
  return /RESOURCE_EXHAUSTED|\b429\b|quota (reached|exceeded)/i.test(text || '');
}

function readProvider(p, nowSec) {
  try {
    const d = JSON.parse(fs.readFileSync(p.menubar, 'utf8'));
    const updated = d.updatedAt ? Date.parse(d.updatedAt) / 1000 : 0;
    return {
      name: p.name,
      startEpoch: d.primary && d.primary.startEpoch || null,
      endEpoch: d.primary && d.primary.endEpoch || null,
      exhaustedUntil: d.secondary && d.secondary.pct >= 1 && d.secondary.endEpoch > nowSec ? d.secondary.endEpoch : null,
      stale: !updated || nowSec - updated > STALE_S,
    };
  } catch (err) {
    log(`read ${p.name} failed: ${err.message}`);
    return { name: p.name, startEpoch: null, endEpoch: null, stale: true };
  }
}

function log(msg) {
  const line = `${new Date().toISOString()} [warmup] ${msg}`;
  try {
    fs.mkdirSync(path.dirname(LOG_PATH), { recursive: true });
    fs.appendFileSync(LOG_PATH, line + '\n');
  } catch (err) {
    console.error(`log write failed: ${err.message}`);
  }
}

function loadState(today) {
  let raw;
  let carriedPause = {};
  try {
    raw = fs.readFileSync(STATE_PATH, 'utf8');
  } catch (err) {
    if (err.code !== 'ENOENT') log(`state unreadable: ${err.message}`);
    return { date: today, providers: {}, planLogged: false, paused: {} };
  }
  try {
    const s = JSON.parse(raw);
    carriedPause = s.paused || {};
    if (s.date === today && s.providers) return { paused: {}, ...s };
    if (s.date && s.providers && Object.keys(s.providers).length) {
      fs.appendFileSync(HISTORY_PATH, JSON.stringify({ date: s.date, providers: s.providers }) + '\n');
    }
  } catch (err) {
    log(`state corrupt, starting fresh (may resend): ${err.message}`);
  }
  return { date: today, providers: {}, planLogged: false, paused: carriedPause };
}

function saveState(state) {
  const tmp = `${STATE_PATH}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(state, null, 2));
  fs.renameSync(tmp, STATE_PATH);
}

function fmt(epochSec) {
  return new Date(epochSec * 1000).toLocaleString('en-US', { timeZone: TZ });
}

function observe(state, inputs, plan, nowSec) {
  for (const inp of inputs) {
    if (inp.stale) continue;
    const rec = state.providers[inp.name] || { attempts: 0 };
    state.providers[inp.name] = rec;
    if (rec.prevEnd === undefined) {
      rec.prevStart = inp.startEpoch;
      rec.prevEnd = inp.endEpoch;
    }
    const item = plan.find((i) => i.name === inp.name);
    if (item && item.at) rec.plannedAt = rec.plannedAt || item.at;
    if (item && item.status === 'exhausted') rec.exhaustedUntil = item.until;
    const isNewWindow = inp.startEpoch != null && inp.startEpoch > (rec.prevStart || 0) + 30 * 60 && inp.startEpoch <= nowSec;
    if (isNewWindow && !rec.winStart) {
      rec.winStart = inp.startEpoch;
      rec.winEnd = inp.endEpoch;
    }
  }
}

function hm(epochSec) {
  if (!epochSec) return '-';
  return new Date(epochSec * 1000).toLocaleTimeString('en-GB', { timeZone: TZ, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
}

function renderTable(days) {
  const head = ['Date', 'Agent', 'Last night window (start-end)', 'Planned kick-off', 'Kicked off', 'Today window start', 'Today window end'];
  const rows = [];
  for (const day of days) {
    for (const [name, r] of Object.entries(day.providers)) {
      rows.push([day.date, name, `${hm(r.prevStart)}-${hm(r.prevEnd)}`, hm(r.plannedAt), r.sentAt ? hm(r.sentAt) : r.exhaustedUntil ? 'exhausted' : (r.attempts ? 'not sent' : '-'), hm(r.winStart), hm(r.winEnd)]);
    }
  }
  const widths = head.map((h, i) => Math.max(h.length, ...rows.map((r) => r[i].length)));
  const line = (cells) => '| ' + cells.map((c, i) => c.padEnd(widths[i])).join(' | ') + ' |';
  return [line(head), '|' + widths.map((w) => '-'.repeat(w + 2)).join('|') + '|', ...rows.map(line)].join('\n') + '\n';
}

function writeTable(state) {
  let days = [];
  try {
    days = fs.readFileSync(HISTORY_PATH, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
  } catch (err) {
    if (err.code !== 'ENOENT') log(`history unreadable: ${err.message}`);
  }
  days.push({ date: state.date, providers: state.providers });
  const header = '# Warm-up history (America/Los_Angeles, HH:MM)\n\nLast night window = the window that was running at the first check of the day (proxy for how late each agent was used). Generated by warmup.js; do not edit.\n\n';
  fs.writeFileSync(TABLE_PATH, header + renderTable(days.slice(-60)));
}

function main() {
  const send = process.argv.includes('--send');
  const nowSec = Math.floor(Date.now() / 1000);
  const { date: today, hour } = laParts(nowSec);
  const state = loadState(today);

  const inputs = PROVIDERS.map((p) => {
    const inp = readProvider(p, nowSec);
    const pausedUntil = state.paused[p.name];
    if (pausedUntil > nowSec && !(inp.exhaustedUntil > pausedUntil)) inp.exhaustedUntil = pausedUntil;
    return inp;
  });
  const plan = planWarmups(nowSec, inputs);
  observe(state, inputs, plan, nowSec);
  if (!state.planLogged) {
    log(`plan: ${plan.map((i) => `${i.name} ${i.status}${i.at ? ' ' + fmt(i.at) : ''}`).join('; ')}`);
    state.planLogged = true;
  }

  for (const item of plan) {
    if (item.status !== 'planned' || item.at > nowSec) continue;
    const rec = state.providers[item.name] || { attempts: 0 };
    if (rec.sentAt) continue;
    if (nowSec - item.at > LATE_S || hour >= LATEST_HOUR_LA) {
      if (!rec.missedLogged) {
        log(`${item.name}: missed planned ${fmt(item.at)}, skipping today`);
        rec.missedLogged = true;
        state.providers[item.name] = rec;
      }
      continue;
    }
    if (rec.attempts >= MAX_ATTEMPTS || (rec.lastAttempt && nowSec - rec.lastAttempt < RETRY_BACKOFF_S)) continue;
    const lastOtherSend = Math.max(0, ...Object.entries(state.providers).filter(([n]) => n !== item.name).map(([, r]) => r.sentAt || 0));
    if (nowSec - lastOtherSend < Math.min(item.gap || GAP_S, GAP_S)) continue;
    if (!send) { log(`${item.name}: DUE, dry run, not sending`); rec.attempts = MAX_ATTEMPTS; state.providers[item.name] = rec; continue; }

    rec.attempts += 1;
    rec.lastAttempt = nowSec;
    state.providers[item.name] = rec;
    saveState(state);
    const spec = PROVIDERS.find((p) => p.name === item.name);
    const r = spawnSync(spec.cmd[0], spec.cmd.slice(1), { cwd: os.tmpdir(), timeout: 120000, encoding: 'utf8' });
    if (r.status === 0) {
      rec.sentAt = nowSec;
      log(`${item.name}: warm-up sent, output: ${(r.stdout || '').trim().slice(0, 200)}`);
    } else {
      const detail = `${r.stderr || ''} ${r.stdout || ''} ${r.error ? r.error.message : ''}`.trim().slice(0, 300);
      const text = `${r.stderr || ''} ${r.stdout || ''}`;
      const resetS = parseResetSeconds(text);
      if (isQuotaError(text) && resetS) {
        state.paused[item.name] = nowSec + resetS;
        log(`${item.name}: quota exhausted, paused until ${fmt(state.paused[item.name])}`);
        rec.attempts = MAX_ATTEMPTS;
      }
      log(`${item.name}: warm-up FAILED attempt ${rec.attempts}/${MAX_ATTEMPTS} status=${r.status} ${detail}${rec.attempts >= MAX_ATTEMPTS ? ' GIVING UP for today' : ''}`);
    }
    saveState(state);
  }
  saveState(state);
  writeTable(state);
}

if (require.main === module) main();

module.exports = { renderTable, planWarmups, parseResetSeconds, isQuotaError, laEpoch, laParts, GAP_S };
