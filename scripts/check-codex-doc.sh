#!/bin/sh
# The Codex page carries the setup that keeps pixels out: the image setting off,
# both timeouts, and one cheapshot-mcp pin. The pin is bumped in the mcp release
# PR, so this check fails on purpose until mcp/package.json reaches that version.
set -e
cd "$(dirname "$0")/.."
f=site/src/content/docs/codex.md
test -f "$f" || { echo "$f missing"; exit 1; }
for s in 'view_image = false' 'startup_timeout_sec' 'tool_timeout_sec' 'cheapshot-mcp@'; do
  grep -q "$s" "$f" || { echo "codex.md lacks $s"; exit 1; }
done
# One version, not two: the page must not send some hosts to a different pin.
pins=$(grep -o 'cheapshot-mcp@[0-9][0-9.]*' "$f" | sed 's/^cheapshot-mcp@//' | sort -u)
test -n "$pins" || { echo "codex.md has no versioned cheapshot-mcp pin"; exit 1; }
test "$(printf '%s\n' "$pins" | wc -l | tr -d '[:space:]')" = "1" \
  || { echo "codex.md pins more than one cheapshot-mcp version: $(echo $pins)"; exit 1; }
# The page's pin must be the version mcp/package.json publishes, or npx asks npm
# for a version that is not there yet.
pkg=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' mcp/package.json | head -1)
test -n "$pkg" || { echo "mcp/package.json has no version"; exit 1; }
test "$pins" = "$pkg" || { echo "codex.md pins cheapshot-mcp $pins but mcp/package.json is $pkg"; exit 1; }
echo "ok: codex page config and cheapshot-mcp pin $pins"
