#!/bin/sh
# The aggregate `test` job's verdict (CHE-226): passes only when every macOS test job it needs
# (test-core, test-portable, test-mask-render, test-mask-e2e and each test-slow-* job) succeeded, or skipped on a docs-only pull request.
# Reads NEEDS, the job's toJSON(needs). A skip counts as passing only when `changes` succeeded and
# printed code=false, the one case the macOS jobs' if: skips on; any other skip, a failure or a
# cancel fails, and so does input that is not a needs object with at least one test job.
# Needs jq (on the Ubuntu runner image). Tests: scripts/test-ci-test-gate.sh.
out=$(printf '%s' "${NEEDS:-}" | jq -r '
  if type != "object" then "FAIL: NEEDS is not a JSON object" else
    (.changes.result == "success" and .changes.outputs.code == "false") as $docs
    | [to_entries[] | select(.key != "changes")] as $jobs
    | if ($jobs | length) == 0 then "FAIL: no test jobs in needs"
      else $jobs[] | (.value.result // "missing") as $r
        | if $r == "success" or ($r == "skipped" and $docs) then "ok \(.key): \($r)"
          else "FAIL \(.key): \($r)\(if $r == "skipped" then " (not a docs-only pull request)" else "" end)" end
      end
  end' 2>&1) || { echo "FAIL: could not read NEEDS as JSON"; exit 1; }
# jq prints nothing for empty or blank input; that is a failure, not a pass.
[ -n "$out" ] || { echo "FAIL: NEEDS is empty"; exit 1; }
printf '%s\n' "$out"
case "$out" in FAIL*|*"
FAIL"*) exit 1 ;; esac
echo "ok: every macOS test job passed, or skipped on a docs-only pull request"
