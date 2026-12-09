#!/usr/bin/env node
'use strict';

const assert = require('assert');
const { planWarmups, renderTable, parseResetSeconds, isQuotaError, laEpoch, GAP_S } = require('../warmup.js');

const H = 3600;
const d = '2026-12-09';
const at = (h, m = 0) => laEpoch(d, h) + m * 60;
const byName = (plan) => Object.fromEntries(plan.map((p) => [p.name, p]));
let failed = 0;

function test(name, fn) {
  try { fn(); console.log(`ok - ${name}`); } catch (e) { failed++; console.log(`FAIL - ${name}\n${e.stack}`); }
}

test('latest-working agent warms last, others from 05:00 with gaps', () => {
  const now = at(5);
  const plan = byName(planWarmups(now, [
    { name: 'a', startEpoch: at(2) - 2 * H, endEpoch: at(7), stale: false },
    { name: 'b', startEpoch: at(18), endEpoch: at(23) - 24 * H, stale: false },
    { name: 'c', startEpoch: null, endEpoch: null, stale: false },
  ]));
  assert.strictEqual(plan.b.at, at(5));
  assert.strictEqual(plan.c.at, at(5) + GAP_S);
  assert.strictEqual(plan.a.at, Math.max(at(7), at(5) + 2 * GAP_S));
});

test('never earlier than 05:00 LA even if windows ended at midnight', () => {
  const plan = byName(planWarmups(at(1), [{ name: 'a', startEpoch: null, endEpoch: at(0), stale: false }]));
  assert.strictEqual(plan.a.at, at(5));
});

test('active window started after 05:00 counts as already warm and shifts the rest', () => {
  const plan = byName(planWarmups(at(8), [
    { name: 'a', startEpoch: at(6), endEpoch: at(11), stale: false },
    { name: 'b', startEpoch: null, endEpoch: null, stale: false },
  ]));
  assert.strictEqual(plan.a.status, 'already-warm');
  assert.strictEqual(plan.b.at, at(6) + 5 * H / 2);
});

test('stale provider data is skipped, not planned', () => {
  const plan = byName(planWarmups(at(6), [{ name: 'a', startEpoch: null, endEpoch: null, stale: true }]));
  assert.strictEqual(plan.a.status, 'skipped-stale');
});

test('provider mid-window from last night waits for its window to end', () => {
  const plan = byName(planWarmups(at(3), [{ name: 'a', startEpoch: at(0), endEpoch: at(5), stale: false }]));
  assert.strictEqual(plan.a.status, 'planned');
  assert.strictEqual(plan.a.at, at(5));
});

test('exhausted provider takes no slot and the rest spread by 5h/2', () => {
  const plan = byName(planWarmups(at(5), [
    { name: 'a', startEpoch: null, endEpoch: null, stale: false, exhaustedUntil: at(5) + 100 * H },
    { name: 'b', startEpoch: null, endEpoch: null, stale: false },
    { name: 'c', startEpoch: null, endEpoch: null, stale: false },
  ]));
  assert.strictEqual(plan.a.status, 'exhausted');
  assert.strictEqual(plan.b.at, at(5));
  assert.strictEqual(plan.c.at, at(5) + 5 * H / 2);
});

test('exhausted provider whose reset has passed is planned again', () => {
  const plan = byName(planWarmups(at(5), [{ name: 'a', startEpoch: null, endEpoch: null, stale: false, exhaustedUntil: at(4) }]));
  assert.strictEqual(plan.a.status, 'planned');
});

test('parses 429 reset text', () => {
  assert.strictEqual(parseResetSeconds('Resets in 138h36m36s'), 138 * H + 36 * 60 + 36);
  assert.strictEqual(parseResetSeconds('resets in 45m'), 45 * 60);
  assert.strictEqual(parseResetSeconds('nothing here'), null);
  assert.ok(isQuotaError('RESOURCE_EXHAUSTED (429): Third-party quota reached'));
  assert.ok(!isQuotaError('network timeout'));
});

test('history table shows exhausted in the kick-off column', () => {
  const t = renderTable([{ date: d, providers: { agy: { exhaustedUntil: at(5) + 100 * H, attempts: 0 } } }]);
  assert.ok(t.includes('exhausted'));
});

test('history table has one aligned row per day and agent', () => {
  const t = renderTable([{ date: d, providers: { claude: { prevStart: at(0), prevEnd: at(5), plannedAt: at(6), sentAt: at(6), winStart: at(6), winEnd: at(11), attempts: 1 } } }]);
  const lines = t.trim().split('\n');
  assert.strictEqual(lines.length, 3);
  assert.ok(lines[2].includes('00:00-05:00') && lines[2].includes('06:00') && lines[2].includes('11:00'));
  assert.strictEqual(new Set(lines.map((l) => l.length)).size, 1);
});

process.exit(failed ? 1 : 0);
