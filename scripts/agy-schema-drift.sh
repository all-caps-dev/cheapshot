#!/bin/sh
# Manual check, not run in CI: has the installed agy's hook doc changed since agy-plugin was
# written? Compares the sha256 of agy's bundled hooks.md with the one recorded in
# agy-plugin/tests/SOURCE.md, prints both agy versions, then runs `agy plugin validate --strict`.
# Read-only: it writes nothing, under ~/.gemini or anywhere else. Exit 1 on drift or a failed
# validate, 2 when agy or its docs are not installed.
set -u
cd "$(dirname "$0")/.." || exit 1
src=agy-plugin/tests/SOURCE.md
doc=${AGY_HOOKS_DOC:-$HOME/.gemini/antigravity-cli/builtin/skills/agy-customizations/docs/hooks.md}
command -v agy >/dev/null 2>&1 || { echo "agy is not on PATH"; exit 2; }
test -f "$doc" || { echo "agy hooks doc not found: $doc"; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq is required (brew install jq)"; exit 2; }

# shellcheck disable=SC2016 # the backticks are literal markdown, not a command
want=$(sed -n 's/^- sha256 of `hooks.md`: `\([0-9a-f]\{64\}\)`$/\1/p' "$src")
had=$(sed -n 's/^- agy version: \([^ ]*\) .*/\1/p' "$src")
have=$(shasum -a 256 "$doc" | cut -d' ' -f1)
now=$(agy --version 2>/dev/null | head -1)
echo "recorded: agy $had, hooks.md $want"
echo "installed: $now, hooks.md $have"
drift=0
if [ "$want" = "$have" ]; then
  echo "ok: hooks.md unchanged"
else
  echo "DRIFT: hooks.md changed. Re-read the lines in $src, then update it, the fixtures and the hooks."
  drift=1
fi
if v=$(agy plugin validate --strict --json ./agy-plugin 2>&1) && printf '%s' "$v" | jq -e '.findings == []' >/dev/null 2>&1; then
  echo "ok: agy plugin validate --strict"
else
  printf '%s\n' "$v"
  echo "FAIL: agy plugin validate --strict"
  drift=1
fi
exit "$drift"
