#!/usr/bin/env node
'use strict';

const assert = require('assert');
const {
  applyVerdictGuards,
  shouldSkipCalmProviders,
  usedFraction,
} = require('../advisor.js');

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

console.log('\nadvisor guards');

test('normalizes remaining metrics to used fractions', () => {
  assert(Math.abs(usedFraction({ pct: 0.94, isRemaining: true }) - 0.06) < 0.000001);
  assert.strictEqual(usedFraction({ pct: 0.06, isRemaining: false }), 0.06);
});

test('suppresses stale 100% used notification when menu-bar data says active tools are calm', () => {
  const verdict = {
    action: 'notify',
    notification_title: 'Claude Code 100% used',
    notification_body: 'Switch to Codex',
    urgency: 'critical',
    reasoning: 'Claude Code exhausted',
  };
  const guarded = applyVerdictGuards(verdict, {
    providers: [
      { name: 'Claude Code', sessionActive: true, windowUsedPct: 0.06 },
      { name: 'Codex', sessionActive: true, windowUsedPct: 0.09 },
    ],
  });

  assert.strictEqual(shouldSkipCalmProviders([
    { sessionActive: true, windowUsedPct: 0.06 },
    { sessionActive: true, windowUsedPct: 0.09 },
  ]), true);
  assert.strictEqual(guarded.action, 'skip');
  assert.strictEqual(guarded.urgency, 'info');
  assert.strictEqual(guarded.notification_title, undefined);
});

test('keeps notification when an active provider is actually above threshold', () => {
  const verdict = {
    action: 'notify',
    notification_title: 'Claude Code 82% used',
    notification_body: 'Switch to Codex',
    urgency: 'warning',
    reasoning: 'Claude Code is ahead',
  };
  const guarded = applyVerdictGuards(verdict, {
    providers: [
      { name: 'Claude Code', sessionActive: true, windowUsedPct: 0.82 },
      { name: 'Codex', sessionActive: true, windowUsedPct: 0.09 },
    ],
  });

  assert.strictEqual(guarded, verdict);
});

console.log(`\n${passed + failed} tests: ${passed} passed, ${failed} failed\n`);
process.exit(failed ? 1 : 0);
