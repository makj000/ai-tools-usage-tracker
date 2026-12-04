#!/usr/bin/env node
// Compiles the pure wave-bar helpers with a Swift test driver and runs it.
const { execFileSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const root = path.join(__dirname, "..");
const outDir = fs.mkdtempSync(path.join(os.tmpdir(), "pace-bar-"));
const binary = path.join(outDir, "pace-bar-test");
execFileSync("swiftc", [
  path.join(root, "Sources", "PaceBar.swift"),
  path.join(__dirname, "pace_bar", "main.swift"),
  "-o", binary,
], { stdio: "inherit" });
try {
  execFileSync(binary, { stdio: "inherit" });
} catch (error) {
  process.exitCode = error.status || 1;
} finally {
  fs.rmSync(outDir, { recursive: true, force: true });
}
