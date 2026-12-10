#!/bin/sh
# POSIX sh. Manual check, not run in CI: compares the PreToolUse schemas vendored in
# codex-plugin/tests/schema with the ones in a Codex checkout, so a Codex release that changes
# the hook wire format is noticed. Reads the checkout only; never builds or runs anything in it.
# Usage: sh scripts/codex-schema-drift.sh /path/to/openai/codex
set -u
cd "$(dirname "$0")/.." || exit 1
src=${1:-}
[ -n "$src" ] || { echo "usage: sh scripts/codex-schema-drift.sh <codex checkout>"; exit 2; }
gen="$src/codex-rs/hooks/schema/generated"
[ -d "$gen" ] || { echo "no $gen: is $src a Codex checkout?"; exit 2; }
drift=0
for n in input output; do
  f="pre-tool-use.command.$n.schema.json"
  if cmp -s "codex-plugin/tests/schema/$f" "$gen/$f"; then
    echo "same: $f"
  else
    echo "DRIFT: $f"
    diff -u "codex-plugin/tests/schema/$f" "$gen/$f"
    drift=1
  fi
done
[ "$drift" = 0 ] && echo "ok: vendored Codex schemas match $src" || echo "update codex-plugin/tests/schema (and SOURCE.md) after reading the change"
exit "$drift"
