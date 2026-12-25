#!/bin/sh
# Renders the fake settings page that scripts/check-mask.sh masks, in headless Chrome at 2x, POSIX sh.
# check-mask.sh runs this itself on a Mac. In CI the test-mask-render job runs it on ubuntu-latest,
# because Chrome crashes on a self-hosted Mac runner with no GUI session, and test-mask-e2e masks
# the uploaded image. So CI's image is not a macOS rendering: text that only fails when macOS draws it
# shows up in a local run of check-mask.sh, not in CI.
#
# Usage: scripts/render-mask-page.sh <output.png>
# Needs Google Chrome: the macOS app, or google-chrome on PATH (it ships on GitHub's Ubuntu image).
set -u
out="${1:-}"
[ -n "$out" ] || { echo "usage: $0 <output.png>" >&2; exit 2; }
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$chrome" ] || chrome=$(command -v google-chrome) || { echo "Google Chrome not found" >&2; exit 2; }
W=$(mktemp -d) || exit 1
trap 'rm -rf "${W:?}"' EXIT

# The fake token is assembled in the page's script so no whole token sits in this file. It is not
# a real credential. Large monospace text, like a terminal or a settings pane: Menlo on macOS,
# Liberation Mono on Linux, which Chrome's own package depends on (fonts-liberation).
cat > "$W/page.html" <<'HTML'
<!doctype html><meta charset="utf-8">
<style>body{font:28px Menlo,"Liberation Mono",monospace;margin:40px;background:#fff;color:#222} p{margin:0 0 28px}</style>
<p>Account settings</p>
<p>Display name: Demo User</p>
<p id="t"></p>
<p>Phone: (212) 555-0147</p>
<p>Theme: Dark</p>
<script>document.getElementById('t').textContent = 'API token: ' + 'ghp_' + 'Fake1234Test5678' + 'Demo9012Abcd';</script>
HTML

# Burst run, no server: a throwaway profile, one screenshot, exit. The mock keychain and no
# background networking or component updates keep Chrome from leaving state in the login
# keychain or ~/Library.
"$chrome" --headless=new --disable-gpu --no-first-run --user-data-dir="$W/profile" \
  --use-mock-keychain --disable-background-networking --disable-component-update \
  --force-device-scale-factor=2 --window-size=1000,520 --screenshot="$W/page.png" "file://$W/page.html" >"$W/chrome.log" 2>&1
[ -s "$W/page.png" ] || { cat "$W/chrome.log" >&2; echo "Chrome wrote no screenshot" >&2; exit 1; }
cp "$W/page.png" "$out"
