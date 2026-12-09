#!/bin/zsh
# launchd entrypoint for the 5h window warm-up. Dry run unless WARMUP_SEND=1.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
mkdir -p "$ROOT/logs"
cd "$ROOT/warmup" || exit 1
if [[ "${WARMUP_SEND:-0}" == "1" ]]; then
  exec node warmup.js --send
fi
exec node warmup.js
