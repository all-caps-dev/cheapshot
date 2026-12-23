#!/bin/sh
# Tests for scripts/ci-same-tree.sh: when a push to main may skip the macOS test jobs because a
# green pull request run tested the same tree. Offline: a scratch git repository and a fake gh
# that answers each API path from a file. `full` cases must end in code=true for the reason the
# case names (a word of the script's own message), so a case cannot pass because an earlier check
# refused it; `skip` cases must end in code=false.
set -e
cd "$(dirname "$0")/.."
script=$PWD/scripts/ci-same-tree.sh
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is missing"; exit 1; }

t=$(mktemp -d "${TMPDIR:-/tmp}/test-ci-same-tree.XXXXXX")
trap 'rm -rf "${t:?}"' EXIT
mkdir "$t/bin" "$t/repo" "$t/api"
# The fake gh: `gh api [-X GET] <path> [-f key=value]...` prints $FAKE/<file> or fails. It logs
# the whole call. With $FAKE/<file>.rc it prints the file and exits with that status, as a gh
# that failed after it wrote an answer.
cat >"$t/bin/gh" <<'EOF'
#!/bin/sh
echo "$*" >>"$FAKE/calls"
[ "$1" = api ] || exit 2
shift
ep=
while [ $# -gt 0 ]; do
  case "$1" in -X | -f) shift 2 ;; *) ep=$1; shift ;; esac
done
case "$ep" in
  repos/o/r/commits/*/pulls*) f=commit-pulls ;;
  repos/o/r/git/commits/*) f=git-commit ;;
  repos/o/r/compare/*) f=compare ;;
  repos/o/r/pulls) f=branch-pulls ;;
  repos/o/r/issues/*/events*) n=${ep#repos/o/r/issues/}; f=events-${n%%/*} ;;
  repos/o/r/activity) f=activity ;;
  repos/o/r/actions/workflows/ci.yml/runs) f=runs ;;
  repos/o/r/actions/runs/*/jobs*) f=jobs ;;
  *) exit 1 ;;
esac
[ -f "$FAKE/$f" ] || exit 1
cat "$FAKE/$f"
[ ! -f "$FAKE/$f.rc" ] || exit "$(cat "$FAKE/$f.rc")"
EOF
chmod +x "$t/bin/gh"

g() { git -C "$t/repo" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
g init -q -b main
echo one >"$t/repo/a"; g add a; g commit -q -m before
before=$(g rev-parse HEAD)
echo two >"$t/repo/a"; g commit -q -am squash
sha=$(g rev-parse HEAD); tree=$(g rev-parse 'HEAD^{tree}')
head=1111111111111111111111111111111111111111
now=1798034400 # 2026-12-23T14:00:00Z
jobs="test-core test-portable test-slow-mask"

# The good answers. Each case below starts from these and changes one thing.
good() {
  rm -rf "${t:?}/api"; mkdir "$t/api"
  jq -n --arg sha "$sha" --arg head "$head" '[{number: 7, state: "closed", merged_at: "2026-12-23T13:55:55Z", merge_commit_sha: $sha,
    base: {ref: "main", repo: {full_name: "o/r"}}, head: {ref: "topic", sha: $head, repo: {full_name: "o/r"}}}]' >"$t/api/commit-pulls"
  jq -n --arg head "$head" --arg tree "$tree" '{sha: $head, tree: {sha: $tree}}' >"$t/api/git-commit"
  jq -n --arg b "$before" '{status: "ahead", ahead_by: 3, behind_by: 0, base_commit: {sha: $b}}' >"$t/api/compare"
  jq -n --arg head "$head" '[{number: 7, base: {ref: "main", repo: {full_name: "o/r"}}, head: {ref: "topic", sha: $head, repo: {full_name: "o/r"}}}]' >"$t/api/branch-pulls"
  echo '[{"event": "head_ref_force_pushed"}, {"event": "merged"}, {"event": "closed"}]' >"$t/api/events-7"
  echo '[]' >"$t/api/activity"
  jq -n --arg head "$head" '{total_count: 1, workflow_runs: [{id: 900, run_number: 12, event: "pull_request", head_sha: $head, head_branch: "topic",
    head_repository: {full_name: "o/r"}, repository: {full_name: "o/r"}, path: ".github/workflows/ci.yml",
    status: "completed", conclusion: "success", created_at: "2026-12-23T13:28:20Z", run_started_at: "2026-12-23T13:28:20Z"}]}' >"$t/api/runs"
  jq -n --arg head "$head" '{total_count: 5, jobs: [("changes", "test-core", "test-portable", "test-slow-mask", "test")
    | {name: ., status: "completed", conclusion: "success", head_sha: $head}]}' >"$t/api/jobs"
}
# edit <file> <jq filter>: change one good answer in place.
edit() { jq "$2" "$t/api/$1" >"$t/api/$1.new" && mv "$t/api/$1.new" "$t/api/$1"; }

fail=0
# run [VAR=value]...: prints the script's stdout; the arguments override the environment.
run() {
  ( cd "$t/repo" && env FAKE="$t/api" PATH="$t/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_SHA="$sha" GITHUB_REF_NAME=main GITHUB_RUN_ATTEMPT=1 \
      BEFORE="$before" JOBS="$jobs" GH_TOKEN=x CI_SAME_TREE_WAIT=0 CI_SAME_TREE_NOW="$now" "$@" sh "$script" 2>"$t/err" )
}
# full <words of the reason> <label> [VAR=value]...: the answers as they now stand must give
# code=true and nothing else on stdout, and the reason on stderr must hold the words.
full() {
  why=$1; label=$2; shift 2
  got=$(run "$@") || { echo "FAIL: $label: the script exited non-zero"; fail=1; return; }
  [ "$got" = "code=true" ] || { echo "FAIL: $label: want code=true, got: $got"; fail=1; }
  grep -q "^ci-same-tree: full run: .*$why" "$t/err" || { echo "FAIL: $label: want a reason with '$why', got: $(cat "$t/err")"; fail=1; }
}
want="code=false
reused_run=https://github.com/o/r/actions/runs/900"
# skip <label> [VAR=value]...: must give code=false and name run 900.
skip() {
  label=$1; shift
  got=$(run "$@") || { echo "FAIL: $label: the script exited non-zero"; fail=1; return; }
  [ "$got" = "$want" ] || { echo "FAIL: $label: want a skip on run 900, got: $got ($(cat "$t/err"))"; fail=1; }
}

good; skip "good"
grep -q "tested tree $tree" "$t/err" || { echo "FAIL: good: stderr does not name the tree"; fail=1; }
# The calls that carry the conditions: all states, the head branch, the event and commit of the
# runs, each job's latest attempt, force pushes of this branch.
for call in "api repos/o/r/commits/$sha/pulls?per_page=100" "api repos/o/r/git/commits/$head" "api repos/o/r/compare/$before...$head" \
  "api -X GET repos/o/r/pulls -f state=all -f head=o:topic -f per_page=100" "api repos/o/r/issues/7/events?per_page=100" \
  "api -X GET repos/o/r/activity -f ref=refs/heads/main -f activity_type=force_push -f time_period=month -f per_page=100" \
  "api -X GET repos/o/r/actions/workflows/ci.yml/runs -f event=pull_request -f head_sha=$head -f per_page=100" \
  "api repos/o/r/actions/runs/900/jobs?filter=latest&per_page=100"; do
  grep -qxF "$call" "$t/api/calls" || { echo "FAIL: good: no call: gh $call"; fail=1; }
done
[ "$(wc -l <"$t/api/calls" | tr -d ' ')" = 8 ] || { echo "FAIL: good: want 8 calls, got: $(cat "$t/api/calls")"; fail=1; }
# A rerun of the pull request run that went green: the job list holds each job's latest attempt.
good; edit jobs '.jobs[1].run_attempt = 2'; edit runs '.workflow_runs[0].run_attempt = 2 | .workflow_runs[0].run_started_at = "2026-12-23T13:50:00Z"'; skip "a green rerun of the pull request run"
# An older green run and a newer one, the newer listed first as GitHub lists them: the newer is named.
good; edit runs '.total_count = 2 | .workflow_runs = [(.workflow_runs[0] | .id = 901 | .run_number = 13), .workflow_runs[0]]'
[ "$(run | tail -1)" = "reused_run=https://github.com/o/r/actions/runs/901" ] || { echo "FAIL: two green runs: the newest is not the one named"; fail=1; }
good; edit runs '.total_count = 2 | .workflow_runs = [.workflow_runs[0], (.workflow_runs[0] | .id = 901 | .run_number = 13)]'
[ "$(run | tail -1)" = "reused_run=https://github.com/o/r/actions/runs/901" ] || { echo "FAIL: two green runs, oldest first: the newest is not the one named"; fail=1; }

# 0. A rerun of the run on main runs every job.
good; full "rerun" "second attempt" GITHUB_RUN_ATTEMPT=2
good; full "rerun" "no attempt number" GITHUB_RUN_ATTEMPT=

# 1. The push. The compare answer follows BEFORE here, so only the parent check can refuse.
other=2222222222222222222222222222222222222222
good; edit compare ".base_commit.sha = \"$other\""; full "not one commit on top" "BEFORE is not the parent" BEFORE=$other
good; full "no commit before" "BEFORE is all zeros" BEFORE=0000000000000000000000000000000000000000
good; full "no commit before" "BEFORE is empty" BEFORE=
good; full "no commit before" "BEFORE is a branch name" BEFORE=main
good; edit commit-pulls ".[0].merge_commit_sha = \"$before\""; full "checkout is not the pushed commit" "GITHUB_SHA is not the checkout" GITHUB_SHA="$before"
good; full "GITHUB_SHA" "GITHUB_SHA is not a hash" GITHUB_SHA='$(id)'
good; full "GITHUB_REPOSITORY" "no repository" GITHUB_REPOSITORY=
good; full "GITHUB_REPOSITORY" "odd repository" GITHUB_REPOSITORY='o/r/x'
good; full "branch name" "odd branch name" GITHUB_REF_NAME='ma in'
good; full "JOBS is empty" "JOBS is empty" JOBS=
good; full "MAX_AGE_DAYS" "MAX_AGE_DAYS is not a number" MAX_AGE_DAYS=x
# A merge commit whose first parent is BEFORE and whose tree, pull request and compare all
# answer for it: only its second parent can refuse it.
g checkout -q -b side "$before"; echo three >"$t/repo/b"; g add b; g commit -q -m side
g checkout -q main; g merge -q --no-ff -m merge side
msha=$(g rev-parse HEAD); mtree=$(g rev-parse 'HEAD^{tree}')
good; edit commit-pulls ".[0].merge_commit_sha = \"$msha\""; edit git-commit ".tree.sha = \"$mtree\""; edit compare ".base_commit.sha = \"$sha\""
full "not one commit on top" "a merge commit with two parents" GITHUB_SHA="$msha" BEFORE="$sha"
g reset -q --hard "$sha"

# 2. The pull request of the commit.
good; echo '[]' >"$t/api/commit-pulls"; full "records no pull request" "no pull request for the commit"
[ "$(grep -c 'commits/.*/pulls' "$t/api/calls")" = 3 ] || { echo "FAIL: an empty pull request list must be asked for three times"; fail=1; }
good; rm "$t/api/commit-pulls"; full "cannot list the pull requests of this commit" "the pull request list fails"
good; echo 'not json' >"$t/api/commit-pulls"; full "unreadable pull request list" "the pull request list is not JSON"
good; echo '{"message": "Not Found"}' >"$t/api/commit-pulls"; full "unreadable pull request list" "the pull request list is an error object"
for change in '. += [.[0] | .number = 8]' '.[0].merge_commit_sha = "3333333333333333333333333333333333333333"' '.[0].merged_at = null' '.[0].state = "open"' \
  '.[0].base.ref = "release"' '.[0].base.repo.full_name = "x/r"' '.[0].head.repo.full_name = "fork/r"' '.[0].head.repo = null'; do
  good; edit commit-pulls "$change"; full "not exactly one merged pull request" "pull request with $change"
done
good; edit commit-pulls '.[0].head.sha = "main"'; full "unreadable pull request record" "the head is not a hash"
good; edit commit-pulls '.[0].merged_at = "yesterday"'; full "unreadable pull request record" "the merge time is not a time"

# 3. The tree.
good; edit git-commit '.tree.sha = "4444444444444444444444444444444444444444"'; full "another tree" "another tree"
good; edit git-commit '.sha = "5555555555555555555555555555555555555555"'; full "cannot read the tree" "the answer is about another commit"
good; rm "$t/api/git-commit"; full "cannot read pull request #7's last commit" "the commit cannot be read"

# 4. The ancestor.
good; edit compare '.behind_by = 1'; full "not an ancestor" "behind by one, status ahead"
good; edit compare '.status = "diverged"'; full "not an ancestor" "diverged with behind_by 0"
good; edit compare '.status = "behind"'; full "not an ancestor" "behind"
good; edit compare '.base_commit.sha = "6666666666666666666666666666666666666666"'; full "not an ancestor" "compared against another base"
good; rm "$t/api/compare"; full "cannot compare" "the compare fails"

# 5. Other pull requests of the branch, base changes, force pushes.
good; edit branch-pulls '. += [.[0] | .number = 9 | .base.ref = "other"]'; echo '[]' >"$t/api/events-9"; full "another base" "the branch also had a pull request into another base"
good; edit branch-pulls '. += [.[0] | .number = 9 | .base.repo.full_name = "x/r"]'; echo '[]' >"$t/api/events-9"; full "another base" "the branch also had a pull request into another repository"
good; edit branch-pulls '.[0].number = 9'; full "another base" "the branch list lacks the pull request"
good; edit branch-pulls '[.[0], .[0], .[0], .[0], .[0], .[0]]'; full "too many" "too many pull requests on the branch"
# A pull request of another branch or a fork in the answer is not this branch's and does not count.
good; edit branch-pulls '. += [.[0] | .number = 9 | .base.ref = "other" | .head.ref = "topic2"]'; skip "another branch's pull request in the answer"
good; edit branch-pulls '. += [.[0] | .number = 9 | .base.ref = "other" | .head.repo.full_name = "fork/r"]'; skip "a fork's pull request in the answer"
for ev in base_ref_changed base_ref_force_pushed automatic_base_change_succeeded; do
  good; echo "[{\"event\": \"merged\"}, {\"event\": \"$ev\"}]" >"$t/api/events-7"; full "base changed" "event $ev"
done
good; jq -n '[{event: "merged"}, (range(99) | {event: "labeled"})]' >"$t/api/events-7"; full "in full" "a full page of events"
good; echo '[{"event": "merged"}, {"event": null}]' >"$t/api/events-7"; full "in full" "an event with no name"
good; echo '[]' >"$t/api/events-7"; full "in full" "an empty event list for the merged pull request"
good; echo '[{"event": "closed"}]' >"$t/api/events-7"; full "in full" "no merged event for the merged pull request"
good; rm "$t/api/events-7"; full "cannot read the events of pull request #7" "the events cannot be read"
good; edit branch-pulls '. += [.[0] | .number = 9]'; full "cannot read the events of pull request #9" "a second pull request whose events cannot be read"
# An earlier, closed pull request of the branch into main has no merged event, and that is fine.
good; edit branch-pulls '. += [.[0] | .number = 9]'; echo '[{"event": "closed"}]' >"$t/api/events-9"; skip "an earlier closed pull request of the branch"
good; edit branch-pulls '. += [.[0] | .number = 9]'; echo '[{"event": "base_ref_changed"}]' >"$t/api/events-9"; full "#9 had its base changed" "an earlier pull request was retargeted"
good; echo '[{"activity_type": "force_push"}]' >"$t/api/activity"; full "force-pushed in the last month" "main was force-pushed"
good; echo '{"message": "Not Found"}' >"$t/api/activity"; full "force-pushed in the last month" "the activity answer is an error object"
good; rm "$t/api/activity"; full "cannot read the activity" "the activity cannot be read"

# 6. The runs.
good; echo '{"total_count": 0, "workflow_runs": []}' >"$t/api/runs"; full "no CI run" "no run"
good; rm "$t/api/runs"; full "cannot list the CI runs" "the run list fails"
good; edit runs '.total_count = 2'; full "no CI run" "the run list is cut off"
for change in '.conclusion = "failure"' '.conclusion = "cancelled"' '.conclusion = "skipped"' '.conclusion = null | .status = "in_progress"' '.status = "in_progress"' \
  '.event = "push"' '.event = "workflow_dispatch"' '.head_branch = "other"' '.head_repository.full_name = "fork/r"' '.head_repository = null' \
  '.repository.full_name = "x/r"' '.head_sha = "7777777777777777777777777777777777777777"' '.path = ".github/workflows/other.yml"' \
  '.created_at = "2026-12-23T13:56:00Z"'; do
  good; edit runs ".workflow_runs[0] |= ($change)"; full "is not green, not finished" "run with $change"
  # The same, as an older run beside a green newer one: every run of the commit must be green.
  good; edit runs ".total_count = 2 | .workflow_runs += [.workflow_runs[0] | .id = 899 | .run_number = 11 | $change]"; full "is not green, not finished" "older run with $change"
done
# Age counts from when the run was created: a rerun today does not make an old run young.
good; edit runs '.workflow_runs[0].created_at = "2026-12-15T13:00:00Z"'; full "more than 7 days ago" "a run created eight days ago, rerun today"
good; edit runs '.workflow_runs[0].created_at = "2026-12-15T13:00:00Z"'; skip "MAX_AGE_DAYS=30 and an eight-day-old run" MAX_AGE_DAYS=30
good; edit runs '.workflow_runs[0].created_at = null'; full "no CI run" "a run with no creation time"
good; edit runs '.workflow_runs[0].id = "900; id"'; full "unreadable CI run id" "a run id that is not a number"

# 7. The jobs.
for change in '.conclusion = "skipped"' '.conclusion = "failure"' '.conclusion = "cancelled"' '.status = "in_progress" | .conclusion = null' '.status = "in_progress"' \
  '.head_sha = "7777777777777777777777777777777777777777"' '.name = "test-core-renamed"'; do
  good; edit jobs ".jobs[1] |= ($change)"; full "did not succeed or was skipped" "test-core with $change"
done
good; edit jobs '.jobs[0].conclusion = "skipped"'; full "did not succeed or was skipped" "a job outside JOBS was skipped"
good; edit jobs '.jobs += [.jobs[1]] | .total_count = 6'; full "did not succeed or was skipped" "test-core twice"
good; edit jobs '.total_count = 9'; full "did not succeed or was skipped" "the job list is cut off"
good; echo '{"total_count": 0, "jobs": []}' >"$t/api/jobs"; full "did not succeed or was skipped" "no jobs"
good; rm "$t/api/jobs"; full "cannot list the jobs" "the job list fails"
good; full "did not succeed or was skipped" "JOBS names a job the run lacks" JOBS="$jobs test-slow-redact"

# A gh that printed a good answer and then failed is a failed call, for every call.
for f in commit-pulls git-commit compare branch-pulls events-7 activity runs jobs; do
  good; echo 1 >"$t/api/$f.rc"; full "cannot" "gh failed after answering $f"
done

# Missing tools refuse too.
good; mkdir "$t/nogh"; for tool in git jq sh env cat date sleep; do ln -s "$(command -v $tool)" "$t/nogh/$tool"; done
got=$( cd "$t/repo" && env FAKE="$t/api" PATH="$t/nogh" GITHUB_REPOSITORY=o/r GITHUB_SHA="$sha" GITHUB_REF_NAME=main GITHUB_RUN_ATTEMPT=1 BEFORE="$before" JOBS="$jobs" sh "$script" 2>"$t/err" )
[ "$got" = "code=true" ] && grep -q 'gh is missing' "$t/err" || { echo "FAIL: without gh: got: $got"; fail=1; }

[ "$fail" -eq 0 ] || exit 1
echo "ok: ci-same-tree.sh skips only on a green pull request run of the same tree"
