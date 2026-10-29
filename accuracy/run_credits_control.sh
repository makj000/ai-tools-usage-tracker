#!/bin/zsh
# Menu bar entrypoint: make sure the debug Chrome is up, then run credits_control.js.
set -uo pipefail
ACC="$(cd "$(dirname "$0")" && pwd)"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export ACCURACY_BROWSER="${ACCURACY_BROWSER:-cdp}"
ACCURACY_HEADLESS=1 "$ACC/launch_chrome.sh" >/dev/null 2>&1 || true
cd "$ACC" && exec node credits_control.js "$@"
