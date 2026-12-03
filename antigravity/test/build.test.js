#!/usr/bin/env node
const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const {
  buildDaily,
  buildMenubarData,
  buildModelSummary,
  buildProjects,
  buildWeeklySpark,
  calcTurnCost,
  parseDurationSeconds,
  parseIsoResetEpoch,
  parseUsageCommandOutput,
  readConversationStorage,
  readQuotaState,
  readTranscriptTurns,
  shouldRefreshUsage,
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

console.log("\nactivity");

test("groups prompts by project and day", () => {
  const history = [
    { display: "one", timestamp: Date.parse("2026-06-10T16:00:00Z"), workspace: "/tmp/a", conversationId: "c1" },
    { display: "two", timestamp: Date.parse("2026-06-10T17:00:00Z"), workspace: "/tmp/a", conversationId: "c1" },
    { display: "three", timestamp: Date.parse("2026-06-11T17:00:00Z"), workspace: "/tmp/b", conversationId: "c2" },
  ];
  const projects = buildProjects(history);
  const daily = buildDaily(history);
  assert.strictEqual(projects.length, 2);
  assert.strictEqual(projects[0].prompts, 2);
  assert.strictEqual(projects[0].conversationCount, 1);
  assert.strictEqual(daily.length, 2);
  assert.strictEqual(daily[0].prompts, 2);
});

console.log("\nquota");

test("parses reset durations", () => {
  assert.strictEqual(parseDurationSeconds("Resets in 103h15m12s."), 371712);
  assert.strictEqual(parseDurationSeconds("Resets in 45m2s."), 2702);
});

test("reads the latest active quota exhaustion", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "antigravity-log-"));
  const file = path.join(dir, "cli-20260611_100000.log");
  fs.writeFileSync(file, [
    "E0611 10:16:28.123005 1 log.go:398] RESOURCE_EXHAUSTED: Individual quota reached. Resets in 103h15m12s.",
    "E0611 10:16:49.055667 1 log.go:398] RESOURCE_EXHAUSTED: Individual quota reached. Resets in 103h14m51s.",
  ].join("\n"));
  const nowSec = Math.floor(new Date(2026, 5, 11, 10, 17, 0).getTime() / 1000);
  const quota = readQuotaState(dir, nowSec);
  assert.strictEqual(quota.exhausted, true);
  assert.strictEqual(quota.resetEpoch, Math.floor(new Date(2026, 5, 15, 17, 31, 40).getTime() / 1000));
});

test("parses agy /usage JSON output and treats epoch-0 reset_time as null", () => {
  const raw = JSON.stringify({
    status: "SUCCESS",
    command: {
      name: "usage",
      data: {
        groups: [
          {
            name: "Gemini Models",
            buckets: [
              { id: "gemini-weekly", name: "Weekly Limit Remaining", window: "weekly", remaining_fraction: 0.924, reset_time: "2026-12-09T01:31:45Z" },
              { id: "gemini-5h", name: "Five Hour Limit Remaining", window: "5h", remaining_fraction: 0.86, reset_time: "2026-12-03T00:30:14Z" },
            ],
          },
          {
            name: "Claude and GPT models",
            buckets: [
              { id: "3p-weekly", name: "Weekly Limit Remaining", window: "weekly", remaining_fraction: 1, reset_time: "1970-01-01T00:00:00Z" },
              { id: "3p-5h", name: "Five Hour Limit Remaining", window: "5h", remaining_fraction: 1, reset_time: "1970-01-01T00:00:00Z" },
            ],
          },
        ],
      },
    },
  });
  const parsed = parseUsageCommandOutput(`noise before json\n${raw}`, Date.parse("2026-12-02T21:30:00Z"));
  assert.ok(parsed);
  assert.strictEqual(parsed.groups.length, 2);
  assert.strictEqual(parsed.bucketsById["gemini-5h"].usedFraction, 0.14);
  assert.strictEqual(parsed.bucketsById["gemini-5h"].resetEpoch, Math.floor(Date.parse("2026-12-03T00:30:14Z") / 1000));
  assert.strictEqual(parsed.bucketsById["gemini-weekly"].usedFraction, 0.076);
  assert.strictEqual(parsed.bucketsById["3p-weekly"].resetEpoch, null);
  assert.strictEqual(parseIsoResetEpoch("1970-01-01T00:00:00Z"), null);
});

test("decides when to refresh cached /usage data", () => {
  const nowMs = Date.parse("2026-12-02T21:35:00Z");
  const freshCache = {
    fetchedAtMs: nowMs - 20_000,
    bucketsById: {
      "gemini-5h": { usedFraction: 0.14, resetEpoch: Math.floor(nowMs / 1000) + 3600 },
    },
  };
  assert.strictEqual(shouldRefreshUsage(freshCache, { nowMs, latestTranscriptMtimeMs: nowMs - 10_000 }), false);
  assert.strictEqual(shouldRefreshUsage(freshCache, { nowMs, forceUsage: true }), true);

  const activeCache = { ...freshCache, fetchedAtMs: nowMs - 45_000 };
  assert.strictEqual(shouldRefreshUsage(activeCache, { nowMs, latestTranscriptMtimeMs: nowMs - 10_000 }), true);
  assert.strictEqual(shouldRefreshUsage(activeCache, { nowMs, latestTranscriptMtimeMs: nowMs - 60_000 }), false);

  const expiredResetCache = {
    fetchedAtMs: nowMs - 10_000,
    bucketsById: {
      "gemini-5h": { usedFraction: 0.5, resetEpoch: Math.floor(nowMs / 1000) - 5 },
    },
  };
  assert.strictEqual(shouldRefreshUsage(expiredResetCache, { nowMs }), true);
});

console.log("\nbuildMenubarData");

test("builds 5h, weekly, cycle, and sparkline from live Pro quotas and transcripts", () => {
  const nowSec = Math.floor(Date.parse("2026-12-02T21:30:00Z") / 1000);
  const fiveHourReset = Math.floor(Date.parse("2026-12-03T00:30:14Z") / 1000);
  const weeklyReset = Math.floor(Date.parse("2026-12-09T01:31:45Z") / 1000);
  const liveUsage = {
    bucketsById: {
      "gemini-5h": { id: "gemini-5h", window: "5h", remainingFraction: 0.8593, usedFraction: 0.1407, resetEpoch: fiveHourReset },
      "gemini-weekly": { id: "gemini-weekly", window: "weekly", remainingFraction: 0.9244, usedFraction: 0.0756, resetEpoch: weeklyReset },
      "3p-weekly": { id: "3p-weekly", window: "weekly", remainingFraction: 1, usedFraction: 0, resetEpoch: null },
    },
  };
  const turns = [
    { tsMs: Date.parse("2026-12-02T20:15:00Z"), model: "gemini-4-neon-high", inputTokens: 10000, cacheReadTokens: 20000, outputTokens: 1000, totalTokens: 31000, estCost: 0.036 },
  ];
  const data = buildMenubarData({ exhausted: false, resetEpoch: null, hitEpochs: [] }, { liveUsage, turns, nowSec });

  assert.strictEqual(data.primaryLabel, "5h used");
  assert.strictEqual(data.secondaryLabel, "Week used");
  assert.strictEqual(data.primary.usageDisplay, "14% used");
  assert.strictEqual(data.primary.pct, 0.1407);
  assert.strictEqual(data.primary.startEpoch, fiveHourReset - 5 * 3600);
  assert.strictEqual(data.primary.endEpoch, fiveHourReset);
  assert.strictEqual(data.primary.isRemaining, false);

  assert.strictEqual(data.secondary.usageDisplay, "8% used");
  assert.strictEqual(data.secondary.pct, 0.0756);
  assert.strictEqual(data.secondary.endEpoch, weeklyReset);
  assert.strictEqual(data.tertiary, null);
  assert.strictEqual(data.weeklyCycle.totalDots, 7);
  assert.strictEqual(data.weeklyCycle.resetEpoch, weeklyReset);
  assert.ok(data.weeklySpark);
  assert.strictEqual(data.weeklySpark.windowEndEpoch, weeklyReset);
  assert.ok(data.weeklySpark.hourly.some((h) => h.cost > 0));
});

test("surfaces active 3P (Claude/GPT) usage as tertiary metric", () => {
  const nowSec = Math.floor(Date.parse("2026-12-02T21:30:00Z") / 1000);
  const reset3p = nowSec + 3600;
  const liveUsage = {
    bucketsById: {
      "gemini-5h": { id: "gemini-5h", window: "5h", remainingFraction: 1, usedFraction: 0, resetEpoch: null },
      "gemini-weekly": { id: "gemini-weekly", window: "weekly", remainingFraction: 0.95, usedFraction: 0.05, resetEpoch: nowSec + 5 * 86400 },
      "3p-5h": { id: "3p-5h", window: "5h", remainingFraction: 0.72, usedFraction: 0.28, resetEpoch: reset3p },
      "3p-weekly": { id: "3p-weekly", window: "weekly", remainingFraction: 0.90, usedFraction: 0.10, resetEpoch: nowSec + 6 * 86400 },
    },
  };
  const data = buildMenubarData({ exhausted: false, resetEpoch: null }, { liveUsage, nowSec });
  assert.strictEqual(data.tertiaryLabel, "Claude/GPT 5h");
  assert.strictEqual(data.tertiary.usageDisplay, "28% used");
  assert.strictEqual(data.tertiary.endEpoch, reset3p);
});

test("shows weekly reset and omits 5h metric for weekly-only legacy exhaustion", () => {
  const resetEpoch = Math.floor(new Date(2026, 5, 15, 17, 31, 40).getTime() / 1000);
  const data = buildMenubarData({
    exhausted: true,
    resetEpoch,
    observedAt: Math.floor(new Date(2026, 5, 11, 10, 16, 49).getTime() / 1000),
  });

  assert.strictEqual(data.primaryLabel, null);
  assert.strictEqual(data.primary, null);
  assert.strictEqual(data.secondaryLabel, "weekly");
  assert.strictEqual(data.secondary.usageDisplay, "100% used");
  assert.strictEqual(data.secondary.pct, 1);
  assert.strictEqual(data.secondary.endEpoch, resetEpoch);
  assert.strictEqual(data.secondary.isRemaining, false);
  assert.deepStrictEqual(data.secondary, data.weekly);
});

test("shows no weekly metric before a quota reset is known", () => {
  const data = buildMenubarData({ exhausted: false, resetEpoch: null, observedAt: null });
  assert.strictEqual(data.primary, null);
  assert.strictEqual(data.secondary, null);
  assert.strictEqual(data.weekly, null);
});

console.log("\ntranscripts");

test("reads PLANNER_RESPONSE token usage from brain transcripts and builds sparkline", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "antigravity-brain-"));
  const logDir = path.join(dir, "conv-1", ".system_generated", "logs");
  fs.mkdirSync(logDir, { recursive: true });
  fs.writeFileSync(path.join(logDir, "transcript.jsonl"), [
    JSON.stringify({ type: "USER_INPUT", created_at: "2026-12-02T20:00:00Z", content: "hi" }),
    JSON.stringify({ type: "PLANNER_RESPONSE", created_at: "2026-12-02T20:05:00Z", model: "gemini-4-neon-high", input_tokens: 10000, cache_read_tokens: 50000, output_tokens: 500 }),
    JSON.stringify({ type: "PLANNER_RESPONSE", created_at: "2026-12-02T21:10:00Z", model: "gemini-4-hydrogen-high", input_tokens: 5000, cache_read_tokens: 0, output_tokens: 200 }),
  ].join("\n"));

  const { turns } = readTranscriptTurns(dir);
  assert.strictEqual(turns.length, 2);
  assert.ok(calcTurnCost(turns[0]) > calcTurnCost(turns[1]));

  const models = buildModelSummary(turns);
  assert.strictEqual(models.length, 2);
  assert.strictEqual(models[0].model, "gemini-4-neon-high");

  const nowSec = Math.floor(Date.parse("2026-12-02T22:00:00Z") / 1000);
  const weeklyReset = nowSec + 5 * 86400;
  const spark = buildWeeklySpark(turns, weeklyReset, nowSec);
  assert.ok(spark);
  assert.strictEqual(spark.hourly.filter((b) => b.cost > 0).length, 2);
});

console.log("\nstorage");

test("counts conversation databases", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "antigravity-db-"));
  fs.writeFileSync(path.join(dir, "a.db"), "1234");
  fs.writeFileSync(path.join(dir, "b.db"), "12");
  fs.writeFileSync(path.join(dir, "ignore.txt"), "x");
  assert.deepStrictEqual(readConversationStorage(dir), { databaseCount: 2, totalBytes: 6 });
});

console.log(`\n${passed + failed} tests: ${passed} passed, ${failed} failed\n`);
process.exit(failed ? 1 : 0);
