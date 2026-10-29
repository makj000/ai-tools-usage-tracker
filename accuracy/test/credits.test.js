#!/usr/bin/env node
'use strict';

const assert = require('assert');
const { parseUsageCredits, parseApiCredits, parseApiLimit, mergeSection } = require('../credits.js');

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

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
