#!/usr/bin/env node
// Compiles the pure mood classifier with a Swift test driver and runs it.
const { execFileSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const root = path.join(__dirname, "..");
const outDir = fs.mkdtempSync(path.join(os.tmpdir(), "avatar-mood-"));
const binary = path.join(outDir, "avatar-mood-test");
execFileSync("swiftc", [
  path.join(root, "Sources", "AgentMood.swift"),
  path.join(__dirname, "avatar_mood", "main.swift"),
  "-o", binary,
], { stdio: "inherit" });
try {
  execFileSync(binary, { stdio: "inherit" });
} catch (error) {
  process.exitCode = error.status || 1;
} finally {
  fs.rmSync(outDir, { recursive: true, force: true });
}
