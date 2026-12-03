#!/bin/zsh
# launchd entrypoint for hourly credit balances & usage-limit resets refresh.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ACC="$ROOT/accuracy"
NODE_BIN="$(command -v node || echo /usr/local/bin/node)"

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

export ACCURACY_BROWSER="${ACCURACY_BROWSER:-cdp}"
if [[ "$ACCURACY_BROWSER" == "cdp" ]]; then
  ACCURACY_HEADLESS=1 "$ACC/launch_chrome.sh" >/dev/null 2>&1 || true
fi

mkdir -p "$ROOT/logs"
cd "$ACC" || exit 1
exec "$NODE_BIN" credits.js >>"$ROOT/logs/credits.log" 2>&1
