# 2026-12-03 — Usage-limit resets in the menu bar, credits scrape fixes

## Requests and decisions
- Kejia asked to find how many usage resets are left on the Claude Code and Codex usage pages and show them in the menu bar ("你能在 Claude Code 和 Codex 的 Usage 页面下找到 Reset 还有几次吗？... 这个我也想写在 Menu Bar 里面").
- Approved: headed debug Chrome for the hourly job (window pops up if Chrome was quit), auto-open a blank tab before CDP attach, fix the hourly job, reinstall the accuracy launch agent.

## Findings
- Playwright's CDP attach fails when the debug Chrome has no open window.
- Headless Chrome fails claude.ai's Cloudflare check and signs the profile out (Keychain cookies can't be decrypted).
- The hourly accuracy job had not run since 2026-10-29: plist not installed, and run_inspect.sh resolved node before setting PATH.

## Result
- Commit 9fa1d0a (v3.124.0). Accuracy launch agent installed; first launchd run returned usage/api/resets all ok.
- Live data: Claude 2 resets (expire Dec 15, 8:59 PM PST); Codex 2 resets (expire Dec 12 and Dec 25).

## Open
- Cold-start path (Chrome quit, then launchd run) not yet observed live.
- Keep the debug Chrome window open (minimized is fine); re-sign-in there if status turns `login`.
