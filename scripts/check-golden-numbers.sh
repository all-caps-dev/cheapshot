#!/bin/sh
# Pre-merge check for golden case number clashes (CHE-390). Usage:
#   scripts/check-golden-numbers.sh [base-ref]      (default origin/main)
#
# Two open PRs can each add a golden case with the same NN; git merges them with no conflict, each
# PR's CI was green on its own, and testGoldenCaseNumbersAreUnique fails only on main afterwards
# (CHE-388). GitHub does not rerun a PR's CI when main moves, so this script rebuilds the file list
# the merge would produce, from the base ref as it is now plus what this branch changed since the
# merge base, and fails when one number names two different files in cases/ or expected/.
# It reads git only (no Swift build), so run it right before merging, after a fresh fetch, with the
# PR's current head checked out (it checks HEAD; from main it has nothing to compare):
#   git fetch origin main && scripts/check-golden-numbers.sh
# Exit 0: no clash this branch causes (a clash already on the base is a note). Exit 1: a clash
# (renumber this branch's case, in both folders). Exit 2: usage.
# scripts/test-check-golden-numbers.sh tests it.
set -e
cd "$(dirname "$0")/.."

base="${1:-origin/main}"
if ! git rev-parse -q --verify "$base^{commit}" >/dev/null; then
  echo "check-golden-numbers: base ref '$base' not found (fetch it first: git fetch origin main)" >&2
  exit 2
fi
mb=$(git merge-base "$base" HEAD) || { echo "check-golden-numbers: no merge base with '$base' (shallow clone? fetch more history)" >&2; exit 2; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-golden-numbers.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM

clash=0
basenote=0
for d in Tests/CheapshotPortableTests/Golden/cases Tests/CheapshotPortableTests/Golden/expected; do
  # The base ref's files now (main may have moved since this branch forked).
  # core.quotePath=false keeps non-ASCII names unquoted, so they are not dropped below (Neon N1-1).
  git -c core.quotePath=false ls-tree --name-only "$base" -- "$d/" | sed 's#.*/##' >"$tmp/base"
  # This branch's own adds and deletes since the merge base; a rename is a delete plus an add.
  # --no-color: a caller's color.diff=always would otherwise hide every A/D line (Neon N1-2).
  git -c core.quotePath=false diff --no-color --no-renames --name-status "$mb" HEAD -- "$d/" >"$tmp/diff"
  # Direct children of $d only, like ls-tree above and the Swift test's contentsOfDirectory: a file
  # in a subfolder is not a golden case and must not clash with or remove a top-level one (N1-3).
  sed -n "s#^D[[:space:]]*$d/\\([^/]*\\)\$#\\1#p" "$tmp/diff" >"$tmp/del"
  sed -n "s#^A[[:space:]]*$d/\\([^/]*\\)\$#\\1#p" "$tmp/diff" >"$tmp/add"
  # The merged list: base minus this branch's deletes, plus its adds, each name once.
  { /usr/bin/grep -vxF -f "$tmp/del" "$tmp/base" || true; cat "$tmp/add"; } | sort -u >"$tmp/merged"
  # Numbers the way testGoldenCaseNumbersAreUnique reads them: the leading digits of NN-name.txt.
  sed -n 's/^\([0-9][0-9]*\)-.*\.txt$/\1/p' "$tmp/merged" | sort | uniq -d >"$tmp/dups"
  # Clashes already on the base: GoldenTests fails on main for those, and this branch did not
  # cause them, so they are a note pointing at main, not this branch's failure (bot review).
  sed -n 's/^\([0-9][0-9]*\)-.*\.txt$/\1/p' "$tmp/base" | sort | uniq -d >"$tmp/basedups"
  while read -r num; do
    names=$(/usr/bin/grep -E "^$num-.*\\.txt\$" "$tmp/merged" | tr '\n' ' ')
    # The branch adds to the clash only when the merge has more names with that number than the
    # base: a rename inside the clash, or a case already squash-merged to main, keeps the count.
    nm=$(/usr/bin/grep -cE "^$num-.*\\.txt\$" "$tmp/merged" || true)
    nb=$(/usr/bin/grep -cE "^$num-.*\\.txt\$" "$tmp/base" || true)
    if /usr/bin/grep -qxF "$num" "$tmp/basedups" && [ "$nm" -le "$nb" ]; then
      basenote=1
      echo "check-golden-numbers: note: $d: number $num already clashes on $base ($names); fix $base, not this branch" >&2
      continue
    fi
    clash=1
    echo "check-golden-numbers: $d: number $num is used by: $names" >&2
  done <"$tmp/dups"
done

if [ "$clash" = 1 ]; then
  echo "check-golden-numbers: merging into $base would leave golden cases sharing a number;" \
    "renumber this branch's case to the next free number, in both cases/ and expected/." >&2
  exit 1
fi
if [ -z "$(git diff --name-only "$mb" HEAD -- Tests/CheapshotPortableTests/Golden/cases Tests/CheapshotPortableTests/Golden/expected)" ]; then
  # Nothing to compare: HEAD added no case since the merge base (run from main, or a stale branch).
  echo "check-golden-numbers: note: HEAD changes no golden case since $base; only $base's own list was checked"
fi
[ "$basenote" = 1 ] && echo "check-golden-numbers: $base itself has a golden number clash (see the note above)"
echo "check-golden-numbers: ok against $base ($(git rev-parse --short "$base"))"
