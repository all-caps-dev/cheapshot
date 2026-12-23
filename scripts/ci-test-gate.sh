#!/bin/sh
# The aggregate `test` job's verdict (CHE-226): passes only when every macOS test job it needs
# (test-core, test-portable, test-mask-render, test-mask-e2e and each test-slow-* job) succeeded, or skipped on a docs-only pull request,
# or on a push to main whose tree a green pull request run already tested (scripts/ci-same-tree.sh).
# Reads NEEDS, the job's toJSON(needs). A skip counts as passing only when `changes` succeeded and
# printed code=false, the one case the macOS jobs' if: skips on; any other skip, a failure or a
# cancel fails, and so does input that is not a needs object with at least one test job. When
# `changes` named the pull request run it relied on (reused_run), each skip line shows it.
# Needs jq (on the Ubuntu runner image). Tests: scripts/test-ci-test-gate.sh.
out=$(printf '%s' "${NEEDS:-}" | jq -r '
  if type != "object" then "FAIL: NEEDS is not a JSON object" else
    (.changes.result == "success" and .changes.outputs.code == "false") as $docs
    | (.changes.outputs.reused_run // "" | tostring) as $run
    | [to_entries[] | select(.key != "changes")] as $jobs
    | if ($jobs | length) == 0 then "FAIL: no test jobs in needs"
      else $jobs[] | (.value.result // "missing") as $r
        | if $r == "success" then "ok \(.key): \($r)"
          elif $r == "skipped" and $docs then "ok \(.key): skipped\(if $run != "" then " (same tree as green pull request run \($run))" else " (docs-only pull request)" end)"
          else "FAIL \(.key): \($r)\(if $r == "skipped" then " (`changes` did not allow a skip)" else "" end)" end
      end
  end' 2>&1) || { echo "FAIL: could not read NEEDS as JSON"; exit 1; }
# jq prints nothing for empty or blank input; that is a failure, not a pass.
[ -n "$out" ] || { echo "FAIL: NEEDS is empty"; exit 1; }
printf '%s\n' "$out"
case "$out" in FAIL*|*"
FAIL"*) exit 1 ;; esac
echo 'ok: every macOS test job passed, or skipped where the changes job allowed it'
