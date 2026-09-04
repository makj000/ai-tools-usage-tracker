#!/usr/bin/env node
const assert = require("assert");
const {
  buildDaily,
  buildHourly,
  buildModels,
  buildProjects,
  buildUsageSummary,
  dateKey,
  normalizeBalancePayload,
  pickModel,
  shortProjectName,
} = require("../scripts/build.js");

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

function session(overrides = {}) {
  return {
    id: overrides.id || "s1",
    summary: overrides.summary || "test session",
    model: overrides.model || "deepseek-v4-pro",
    status: overrides.status || "completed",
    project: overrides.project || "/Users/kma/dev/ai/ai-tools-usage-tracker",
    shortProject: overrides.shortProject || shortProjectName(overrides.project || "/Users/kma/dev/ai/ai-tools-usage-tracker"),
    createTime: overrides.createTime || "2026-09-04T16:00:00.000Z",
    updateTime: overrides.updateTime || "2026-09-04T17:00:00.000Z",
    tokens: overrides.tokens ?? 1000,
    inputTokens: overrides.inputTokens ?? 800,
    outputTokens: overrides.outputTokens ?? 200,
    cachedTokens: overrides.cachedTokens ?? 700,
    requests: overrides.requests ?? 10,
    userTurns: overrides.userTurns ?? 5,
    assistantTurns: overrides.assistantTurns ?? 6,
  };
}

console.log("\ndeepseek usage");

test("shortens workspace paths to the last two segments", () => {
  assert.strictEqual(shortProjectName("/Users/kma/dev/ai/ai-tools-usage-tracker"), "ai/ai-tools-usage-tracker");
  assert.strictEqual(shortProjectName(null), "unknown");
});

test("groups sessions into projects with token totals", () => {
  const projects = buildProjects([
    session({ id: "a", project: "/w/a", tokens: 10, inputTokens: 8, outputTokens: 2 }),
    session({ id: "b", project: "/w/a", tokens: 20, inputTokens: 15, outputTokens: 5 }),
    session({ id: "c", project: "/w/b", tokens: 40, inputTokens: 30, outputTokens: 10 }),
  ]);
  assert.strictEqual(projects.length, 2);
  const top = projects[0];
  assert.strictEqual(top.shortProject, "w/b");
  assert.strictEqual(top.tokens, 40);
  assert.strictEqual(top.sessions, 1);
  assert.strictEqual(projects[1].shortProject, "w/a");
  assert.strictEqual(projects[1].tokens, 30);
});

test("groups sessions into LA-local daily buckets", () => {
  const daily = buildDaily([
    session({ id: "a", createTime: "2026-09-04T16:00:00.000Z", tokens: 100 }),
    session({ id: "b", createTime: "2026-09-04T18:00:00.000Z", tokens: 50 }),
    session({ id: "c", createTime: "2026-09-05T15:00:00.000Z", tokens: 25 }),
  ]);
  assert.strictEqual(daily.length, 2);
  assert.strictEqual(daily[0].date, "2026-09-04");
  assert.strictEqual(daily[0].tokens, 150);
  assert.strictEqual(daily[1].date, "2026-09-05");
  assert.strictEqual(daily[1].tokens, 25);
});

test("builds today/week/total usage summaries", () => {
  const now = new Date();
  const today = dateKey(now.getTime());
  const summary = buildUsageSummary([
    session({ id: "a", createTime: new Date(now.getTime()).toISOString(), tokens: 100, sessions: 1, requests: 2, userTurns: 3 }),
    session({ id: "b", createTime: new Date(now.getTime() - 8 * 86400000).toISOString(), tokens: 200, sessions: 1, requests: 4, userTurns: 5 }),
  ]);
  assert.strictEqual(summary.today.date, today);
  assert.strictEqual(summary.today.tokens, 100);
  assert.strictEqual(summary.week.tokens, 100);
  assert.strictEqual(summary.total.tokens, 300);
  assert.strictEqual(summary.total.sessions, 2);
});

test("distributes session tokens across message hours", () => {
  const nowSec = Math.floor(Date.parse("2026-09-04T20:00:00Z") / 1000);
  const hour = Math.floor(nowSec / 3600) * 3600;
  const sessions = [
    {
      messageEpochs: [hour - 3600, hour],
      tokens: 100,
    },
  ];
  const hourly = buildHourly(sessions, nowSec, 24);
  assert.strictEqual(hourly.length, 24);
  const hourBucket = hourly.find((bucket) => bucket.epoch === hour);
  const previousBucket = hourly.find((bucket) => bucket.epoch === hour - 3600);
  assert.strictEqual(hourBucket.tokens, 50);
  assert.strictEqual(previousBucket.tokens, 50);
  const total = hourly.reduce((sum, bucket) => sum + bucket.tokens, 0);
  assert.strictEqual(total, 100);
});

test("aggregates usage by model", () => {
  const models = buildModels([
    session({ id: "a", model: "deepseek-v4-pro", tokens: 100 }),
    session({ id: "b", model: "deepseek-v4-pro", tokens: 200 }),
    session({ id: "c", model: "deepseek-v4-lite", tokens: 50 }),
  ]);
  assert.strictEqual(models.length, 2);
  assert.strictEqual(models[0].model, "deepseek-v4-pro");
  assert.strictEqual(models[0].tokens, 300);
});

test("picks the heaviest model from per-model usage", () => {
  const entry = {
    usagePerModel: {
      "deepseek-v4-pro": { total_tokens: 500 },
      "deepseek-v4-lite": { total_tokens: 1200 },
    },
  };
  assert.strictEqual(pickModel(entry), "deepseek-v4-lite");
  assert.strictEqual(pickModel({ usagePerModel: {} }), "unknown");
});

test("normalizes the balance API payload", () => {
  const payload = {
    is_available: true,
    balance_infos: [
      { currency: "USD", total_balance: "1.50", granted_balance: "0.00", topped_up_balance: "1.50" },
    ],
  };
  const normalized = normalizeBalancePayload(payload);
  assert.strictEqual(normalized.isAvailable, true);
  assert.strictEqual(normalized.balances.length, 1);
  assert.strictEqual(normalized.balances[0].currency, "USD");
  assert.strictEqual(normalized.balances[0].totalBalance, "1.50");
});

console.log(`\n${passed + failed} tests: ${passed} passed, ${failed} failed\n`);
process.exit(failed ? 1 : 0);
