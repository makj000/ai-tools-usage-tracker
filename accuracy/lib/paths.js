/**
 * Shared paths for the credits & resets refresh helpers.
 */
const os = require("os");
const path = require("path");

const ACCURACY_DIR = path.dirname(__dirname);
const REPO_ROOT = path.dirname(ACCURACY_DIR);
const SNAPSHOTS_DIR = path.join(ACCURACY_DIR, "snapshots");
const PROFILE_DIR = path.join(ACCURACY_DIR, ".browser-profile");
const CLAUDE_DIR = path.join(os.homedir(), ".claude");
const CREDITS_PATH = path.join(CLAUDE_DIR, "claude-credits.json");

module.exports = {
  ACCURACY_DIR,
  REPO_ROOT,
  SNAPSHOTS_DIR,
  PROFILE_DIR,
  CLAUDE_DIR,
  CREDITS_PATH,
};
