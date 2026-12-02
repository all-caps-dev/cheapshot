#!/bin/sh
# Tests for scripts/ci-test-gate.sh: when the aggregate `test` job passes (CHE-226).
set -e
cd "$(dirname "$0")/.."

fail=0
# expect <pass|fail> <label> <needs JSON, the shape of toJSON(needs)>
expect() {
  if NEEDS="$3" sh scripts/ci-test-gate.sh >/dev/null 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "$1" ] || { echo "FAIL: $2: want $1, got $got"; fail=1; }
}
# needs_json <changes result> <code output> <test-core> <test-slow-banding> <test-slow-mask>
needs_json() {
  printf '{"changes":{"result":"%s","outputs":{"code":"%s"}},"test-core":{"result":"%s","outputs":{}},"test-slow-banding":{"result":"%s","outputs":{}},"test-slow-mask":{"result":"%s","outputs":{}}}' "$@"
}

expect pass "code PR, every job passed"        "$(needs_json success true success success success)"
# Docs-only: `changes` succeeded with code=false, so the macOS jobs skip on their if: and that counts.
expect pass "docs-only PR, every job skipped"   "$(needs_json success false skipped skipped skipped)"
# `changes` failed: the macOS jobs run anyway (fail open), so they must pass, and a skip does not count.
expect pass "changes failed, every job passed"  "$(needs_json failure '' success success success)"
expect fail "changes failed, a job skipped"     "$(needs_json failure '' success skipped success)"
expect fail "changes cancelled, a job skipped"  "$(needs_json cancelled '' skipped success success)"
# A skip on a code PR means a job did not run.
expect fail "code PR, test-core skipped"        "$(needs_json success true skipped success success)"
expect fail "code PR, a slow job skipped"       "$(needs_json success true success success skipped)"
expect fail "test-core failed"                  "$(needs_json success true failure success success)"
expect fail "banding failed"                    "$(needs_json success true success failure success)"
expect fail "mask cancelled"                    "$(needs_json success true success success cancelled)"
expect fail "docs-only, but a job failed"       "$(needs_json success false skipped failure skipped)"
expect fail "docs-only, but a job cancelled"    "$(needs_json success false skipped skipped cancelled)"
# Malformed input fails closed.
expect fail "no test jobs at all"               '{"changes":{"result":"success","outputs":{"code":"true"}}}'
expect fail "no changes entry, a job skipped"   '{"test-core":{"result":"skipped","outputs":{}}}'
expect fail "empty NEEDS"                       ''
expect fail "blank NEEDS"                       '   '
expect fail "not JSON"                          'needs'
expect fail "a job with no result"              '{"changes":{"result":"success","outputs":{"code":"true"}},"test-core":{}}'

[ "$fail" -eq 0 ] || exit 1
echo "ok: ci-test-gate passes only when every macOS test job passed, or skipped on a docs-only PR"
