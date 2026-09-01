#!/bin/zsh
# Entrypoint for the menu bar's "Debug Issue" button (menubar/Sources/main.swift).
# Runs one on-demand debug cycle in the background — no terminal window shown.
# Usage: run_debug.sh [--description "what's wrong"]
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NODE_BIN="$(command -v node || echo /usr/local/bin/node)"

# Put Homebrew + the user's PATH ahead so `node`, `claude`, and `codex` resolve
# the same way they do interactively (a Process() launch starts with a minimal PATH).
export PATH="/opt/homebrew/bin:$HOME/.local/bin:/usr/local/bin:$PATH"

cd "$ROOT/debug" || exit 1
exec "$NODE_BIN" inspect.js "$@"
