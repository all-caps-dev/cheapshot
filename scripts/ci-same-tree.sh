#!/bin/sh
# Decides whether a push to main needs the macOS test jobs, or whether a green pull request run
# already tested exactly this tree. After a squash merge onto an unmoved main, the pull request's
# last commit and the new commit on main hold the same tree: the same sources, tests, scripts and
# workflow file. Running the macOS jobs again on main then repeats that run and holds the Mac
# runners the next pull request is waiting for.
#
# Prints lines for $GITHUB_OUTPUT:
#   code=true                         run every job (the answer whenever anything is unclear)
#   code=false, reused_run=<run URL>  the macOS jobs may skip; the URL is the run relied on
# The reason goes to stderr. Always exits 0: a refusal is code=true, never a failed step.
#
# Trees are compared by git tree hash, never by commit message, title or pull request number.
# Every fact comes from git in this checkout or from GitHub's API about this repository; nothing
# is read from an artifact, a log, a cache or an output of the pull request run, since the pull
# request's own code writes those. code=false needs ALL of this:
#   0. This is the run's first attempt. A rerun always runs every job, so "Re-run all jobs" is the
#      way to test a commit on main in full, and a failed job on main is never rerun into a skip.
#   1. The pushed commit has one parent, and it is BEFORE, the tip of main before this push.
#   2. GitHub lists exactly one merged pull request for this commit (merge_commit_sha), into this
#      branch, from a branch of this repository. A fork's pull request never counts: its jobs ran
#      on other runners.
#   3. The pull request's last commit has the same tree hash as the pushed commit.
#   4. BEFORE is an ancestor of that last commit. A pull request run tests the merge of the pull
#      request into its base as the base was then. That base is BEFORE or an ancestor of it (the
#      runs of 6 were all created before the merge, and 5 rules out a rewound main), so the merge
#      held the tree of the pull request's last commit: the tree of 3.
#   5. Every pull request ever opened from that branch goes into this branch and never had its
#      base changed or force-pushed, so no CI run of the branch tested a merge into another base;
#      and GitHub's activity list shows no force push to this branch in the last month.
#   6. CI has pull request runs for that last commit, all from that branch of this repository,
#      all created before the merge, and every one of them finished green. The newest is the run
#      relied on, and it was created no more than MAX_AGE_DAYS ago (the Mac runners change over
#      time; a rerun does not make a run younger).
#   7. In that run, counting the latest attempt of each job, every job succeeded, none was
#      skipped, and every job named in JOBS is there once. A docs-only pull request run skipped
#      its macOS jobs, so it is no evidence.
# What this cannot see: a change to the runners, to repository variables or to macOS between the
# two runs, and a force push to main that GitHub recorded neither on the pull request nor in the
# activity list. Anyone who can push a branch here can already run code on the Mac runners (see
# ci.yml), so the checks above keep out forks and mistakes, not a committer.
#
# Env: GITHUB_REPOSITORY, GITHUB_SHA, GITHUB_REF_NAME (the branch), GITHUB_RUN_ATTEMPT, BEFORE
# (github.event.before), JOBS (job names, space separated), GH_TOKEN for gh. Optional: GITHUB_SERVER_URL,
# MAX_AGE_DAYS (default 7), CI_SAME_TREE_WAIT (seconds between tries while GitHub has not yet
# linked the commit to its pull request, default 5), CI_SAME_TREE_NOW (test clock, epoch seconds).
# Needs git, jq and gh (all on the Ubuntu runner image). Tests: scripts/test-ci-same-tree.sh.
set -u

full() { echo "ci-same-tree: full run: $*" >&2; echo "code=true"; exit 0; }
is_sha() { case "$1" in *[!0-9a-f]*) return 1 ;; esac; [ "${#1}" = 40 ] || [ "${#1}" = 64 ]; }
is_num() { case "$1" in '' | *[!0-9]*) return 1 ;; esac; return 0; }
# Every answer is taken whole and gh's exit status checked before jq reads it: in a pipeline a
# failed gh that still printed JSON would pass. `got` holds the last answer.
api() { got=$(gh api "$@" 2>/dev/null) || { got=; return 1; }; }

repo=${GITHUB_REPOSITORY:-}; sha=${GITHUB_SHA:-}; before=${BEFORE:-}; branch=${GITHUB_REF_NAME:-}
jobs=${JOBS:-}; max_days=${MAX_AGE_DAYS:-7}; server=${GITHUB_SERVER_URL:-https://github.com}
case "$repo" in */*/* | *[!A-Za-z0-9._/-]* | /* | */ | '') full "no usable GITHUB_REPOSITORY" ;; */*) ;; *) full "no usable GITHUB_REPOSITORY" ;; esac
case "$branch" in '' | *[!A-Za-z0-9._/-]*) full "no usable branch name" ;; esac
is_sha "$sha" || full "no usable GITHUB_SHA"
is_sha "$before" || full "no commit before this push"
case "$before" in *[!0]*) ;; *) full "no commit before this push" ;; esac
[ -n "$jobs" ] || full "JOBS is empty"
is_num "$max_days" || full "MAX_AGE_DAYS is not a number"
for tool in git jq gh; do command -v "$tool" >/dev/null 2>&1 || full "$tool is missing"; done
now=${CI_SAME_TREE_NOW:-$(date +%s)}
is_num "$now" || full "no clock"

# 0. Only a first attempt may skip.
[ "${GITHUB_RUN_ATTEMPT:-}" = 1 ] || full "this is a rerun (or the attempt is unknown), and a rerun runs every job"

# 1. One commit on top of the previous main, and it is the commit checked out here.
[ "$(git rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)" = "$sha" ] || full "the checkout is not the pushed commit"
[ "$(git rev-list --parents -n 1 "$sha" 2>/dev/null)" = "$sha $before" ] || full "the push is not one commit on top of the previous main"
tree=$(git rev-parse -q --verify "$sha^{tree}" 2>/dev/null) && is_sha "$tree" || full "cannot read this commit's tree"

# 2. The one merged pull request GitHub records for this commit. Right after a merge the link
# can be missing for a moment, so an empty list is asked for again, three times in all.
try=1
while :; do
  api "repos/$repo/commits/$sha/pulls?per_page=100" || full "cannot list the pull requests of this commit"
  prs=$got
  count=$(printf '%s' "$prs" | jq -r 'if type == "array" then length else "x" end' 2>/dev/null) && is_num "$count" || full "unreadable pull request list"
  [ "$count" -gt 0 ] && break
  [ "$try" -ge 3 ] && full "GitHub records no pull request for this commit"
  try=$((try + 1)); sleep "${CI_SAME_TREE_WAIT:-5}"
done
pr=$(printf '%s' "$prs" | jq -c --arg sha "$sha" --arg repo "$repo" --arg b "$branch" '
  [.[] | select(.merge_commit_sha == $sha)]
  | if length == 1 and (.[0] | .merged_at != null and .state == "closed" and .base.ref == $b
        and .base.repo.full_name == $repo and .head.repo.full_name == $repo)
    then .[0] | {number, head: .head.sha, ref: .head.ref, merged: .merged_at} else empty end' 2>/dev/null)
[ -n "$pr" ] || full "not exactly one merged pull request from a branch of this repository into $branch"
num=$(printf '%s' "$pr" | jq -r '.number'); head=$(printf '%s' "$pr" | jq -r '.head'); ref=$(printf '%s' "$pr" | jq -r '.ref')
merged=$(printf '%s' "$pr" | jq -r '.merged | fromdateiso8601' 2>/dev/null)
is_num "$num" && is_sha "$head" && [ -n "$ref" ] && is_num "$merged" || full "unreadable pull request record"

# 3. Same tree.
api "repos/$repo/git/commits/$head" || full "cannot read pull request #$num's last commit"
ptree=$(printf '%s' "$got" | jq -r --arg h "$head" 'select(.sha == $h) | .tree.sha // empty' 2>/dev/null)
[ -n "$ptree" ] || full "cannot read the tree of pull request #$num's last commit"
[ "$ptree" = "$tree" ] || full "pull request #$num's last commit holds another tree than this push (its branch was behind main, or the merge changed it)"

# 4. The previous main is an ancestor of the pull request's last commit.
api "repos/$repo/compare/$before...$head" || full "cannot compare the previous main with pull request #$num's last commit"
printf '%s' "$got" | jq -e --arg b "$before" '
  .base_commit.sha == $b and .behind_by == 0 and (.status == "ahead" or .status == "identical")' >/dev/null 2>&1 ||
  full "the previous main is not an ancestor of pull request #$num's last commit"

# 5. Every pull request from that branch went into this branch, base never changed, and this
# branch was not force-pushed.
api -X GET "repos/$repo/pulls" -f state=all -f "head=${repo%%/*}:$ref" -f per_page=100 || full "cannot list the pull requests of the branch"
nums=$(printf '%s' "$got" | jq -r --arg ref "$ref" --arg repo "$repo" --arg b "$branch" --argjson n "$num" '
  if type != "array" or length > 5 then "x" else [.[] | select(.head.ref == $ref and .head.repo.full_name == $repo)]
  | if any(.[]; .number == $n) and all(.[]; .base.ref == $b and .base.repo.full_name == $repo) then .[].number else "x" end end' 2>/dev/null) || full "unreadable branch pull request list"
[ -n "$nums" ] || full "the branch's pull request list does not hold #$num"
for n in $nums; do
  is_num "$n" || full "the branch has a pull request into another base, or too many pull requests to check"
  api "repos/$repo/issues/$n/events?per_page=100" || full "cannot read the events of pull request #$n"
  # The merged pull request always has a "merged" event, so a list without one is not the whole list.
  printf '%s' "$got" | jq -e --argjson merged "$([ "$n" = "$num" ] && echo true || echo false)" '
    type == "array" and length < 100 and all(.[]; (.event | type == "string") and (.event | test("base") | not))
    and (($merged | not) or any(.[]; .event == "merged"))' >/dev/null 2>&1 ||
    full "pull request #$n had its base changed or force-pushed, or its events cannot be read in full"
done
api -X GET "repos/$repo/activity" -f "ref=refs/heads/$branch" -f activity_type=force_push -f time_period=month -f per_page=100 || full "cannot read the activity of $branch"
printf '%s' "$got" | jq -e 'type == "array" and length == 0' >/dev/null 2>&1 || full "$branch was force-pushed in the last month, or its activity cannot be read"

# 6. Every pull request run of CI on that commit is green; the newest is the evidence.
api -X GET "repos/$repo/actions/workflows/ci.yml/runs" -f event=pull_request -f "head_sha=$head" -f per_page=100 || full "cannot list the CI runs of pull request #$num"
run=$(printf '%s' "$got" | jq -r --arg h "$head" --arg ref "$ref" --arg repo "$repo" --argjson now "$now" --argjson days "$max_days" --argjson merged "$merged" '
  (.workflow_runs // empty) as $r
  | if (.total_count | type) != "number" or .total_count != ($r | length) or ($r | length) == 0 then "none"
    elif all($r[]; .event == "pull_request" and .head_sha == $h and .head_branch == $ref
        and .head_repository.full_name == $repo and .repository.full_name == $repo
        and .path == ".github/workflows/ci.yml" and .status == "completed" and .conclusion == "success"
        and (.created_at | fromdateiso8601) <= $merged) | not then "bad"
    else ($r | max_by(.run_number)) | if ($now - (.created_at | fromdateiso8601)) > ($days * 86400) then "old" else "\(.id)" end end' 2>/dev/null)
case "$run" in
  none | '') full "no CI run of pull request #$num's last commit, or the run list cannot be read" ;;
  bad) full "a CI run of pull request #$num's last commit is not green, not finished, not from its branch, or newer than the merge" ;;
  old) full "the newest CI run of pull request #$num's last commit was created more than $max_days days ago" ;;
esac
is_num "$run" || full "unreadable CI run id"

# 7. Every job of that run succeeded, none skipped, and each job in JOBS is there once.
api "repos/$repo/actions/runs/$run/jobs?filter=latest&per_page=100" || full "cannot list the jobs of run $run"
printf '%s' "$got" | jq -e --arg jobs "$jobs" --arg h "$head" '
  ($jobs | split(" ") | map(select(length > 0))) as $want
  | (.jobs // empty) as $j
  | (.total_count | type) == "number" and .total_count == ($j | length) and ($j | length) > 0
    and all($j[]; .status == "completed" and .conclusion == "success" and .head_sha == $h)
    and all($want[]; . as $w | [$j[] | select(.name == $w)] | length == 1)' >/dev/null 2>&1 ||
  full "run $run of pull request #$num has a job that did not succeed or was skipped, or lacks a job in JOBS"

url="$server/$repo/actions/runs/$run"
echo "ci-same-tree: pull request #$num's run $url tested tree $tree, the tree of this push" >&2
echo "code=false"
echo "reused_run=$url"
