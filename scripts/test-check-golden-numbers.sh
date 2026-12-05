#!/bin/sh
# Tests for scripts/check-golden-numbers.sh (CHE-390): each case builds a throwaway git repo with a
# main branch and a PR branch, copies the script in, and runs it on the PR branch against main.
# No Swift build and no network needed.
set -e
cd "$(dirname "$0")/.."
script="$PWD/scripts/check-golden-numbers.sh"

work=$(mktemp -d "${TMPDIR:-/tmp}/test-check-golden-numbers.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM

g=Tests/CheapshotPortableTests/Golden
fail=0
n=0

# new_repo: a repo in $work/rN on branch main with cases 01-a and 02-b (and their expected files),
# then a branch pr forked from it. Leaves the shell in the repo, on main.
new_repo() {
  n=$((n + 1)); r="$work/r$n"
  mkdir -p "$r/scripts" "$r/$g/cases" "$r/$g/expected"
  cd "$r"
  git init -q -b main
  git config user.email test@example.invalid; git config user.name test
  git config commit.gpgsign false
  cp "$script" scripts/
  for c in 01-a 02-b; do add "$c"; done
  git add -A; git commit -qm base
  git branch pr
}
# add <name>: a case and its expected file.
add() { echo "in $1" >"$g/cases/$1.txt"; echo "out $1" >"$g/expected/$1.txt"; }
commit() { git add -A; git commit -qm "$1"; }

# expect <want exit> <label> [grep pattern for the output]: run the script on the pr branch.
expect() {
  git checkout -q pr
  set +e; out=$(sh scripts/check-golden-numbers.sh main 2>&1); got=$?; set -e
  if [ "$got" != "$1" ]; then
    echo "FAIL ($2): want exit $1, got $got"; printf '%s\n' "$out" | sed 's/^/  /'; fail=1
  elif [ -n "$3" ] && ! printf '%s\n' "$out" | /usr/bin/grep -q -- "$3"; then
    echo "FAIL ($2): output lacks '$3'"; printf '%s\n' "$out" | sed 's/^/  /'; fail=1
  fi
  cd "$OLDPWD_ROOT"
}
OLDPWD_ROOT="$PWD"

# 1. The PR takes the next free number and main has not moved: pass.
new_repo; git checkout -q pr; add 03-c; commit c
expect 0 "next free number"

# 2. The clash CHE-388 hit: main gained 03-x after the PR forked, the PR adds 03-y. Both CIs were
# green alone; the merge has two cases numbered 03.
new_repo; add 03-x; commit x; git checkout -q pr; add 03-y; commit y
expect 1 "clash with a case main gained" "03-x.txt"

# 3. Same clash, but only in expected/ (a stray expected file): still a clash.
new_repo; echo out >"$g/expected/03-x.txt"; commit x; git checkout -q pr; add 03-y; commit y
expect 1 "clash in expected/" "expected"

# 4. The PR renames an existing case and keeps its number; main did not touch it: no false clash.
new_repo; git checkout -q pr
git mv "$g/cases/02-b.txt" "$g/cases/02-bee.txt"; git mv "$g/expected/02-b.txt" "$g/expected/02-bee.txt"
commit rename
expect 0 "rename keeps its number"

# 5. Both sides added the very same file (a cherry-pick): one case after the merge, no clash.
new_repo; add 03-c; commit c; git checkout -q pr; add 03-c; commit c
expect 0 "same file on both sides"

# 6. The PR renumbers after main took 03: the fix the README asks for passes.
new_repo; add 03-x; commit x; git checkout -q pr; add 04-y; commit y
expect 0 "renumbered after main moved"

# 7. A base ref that does not exist: exit 2, not a silent pass.
new_repo; git checkout -q pr
set +e; out=$(sh scripts/check-golden-numbers.sh no-such-ref 2>&1); got=$?; set -e
cd "$OLDPWD_ROOT"
if [ "$got" != 2 ]; then echo "FAIL (missing base ref): want exit 2, got $got"; printf '%s\n' "$out"; fail=1; fi

# 8. Three-digit numbers count by their digits, like testGoldenCaseNumbersAreUnique: 100 and 100 clash.
new_repo; add 100-x; commit x; git checkout -q pr; add 100-y; commit y
expect 1 "three-digit clash" "100"

# 9. Run from a branch that adds no case (main itself, or a stale branch): passes, but says it had
# nothing to compare, so a merger on the wrong checkout is not told "ok" alone (review nit).
new_repo; add 03-x; commit x
expect 0 "no golden change on HEAD" "HEAD changes no golden case"
# And a branch that does add a case gets no such note.
new_repo; git checkout -q pr; add 03-c; commit c
git checkout -q pr; out=$(sh scripts/check-golden-numbers.sh main 2>&1); cd "$OLDPWD_ROOT"
if printf '%s\n' "$out" | /usr/bin/grep -q 'HEAD changes no golden case'; then
  echo "FAIL (note on a real change): $out"; fail=1
fi

# 10. A non-ASCII name on main still counts (git quotes such paths by default; Neon N1-1).
new_repo; add "03-caf$(printf '\303\251')"; commit x; git checkout -q pr; add 03-y; commit y
expect 1 "non-ASCII name on main" "03-y.txt"

# 11. A caller with color.diff=always still sees the branch's adds (Neon N1-2).
new_repo; add 03-x; commit x; git checkout -q pr; add 03-y; commit y; git config color.diff always
expect 1 "color.diff=always" "03-x.txt"

# 12. A file in a subfolder is not a golden case: it neither clashes with a top-level case nor
# removes one when the branch deletes it (Neon N1-3).
new_repo; mkdir -p "$g/cases/sub"; echo old >"$g/cases/sub/02-b.txt"; commit sub
git branch -f pr; git checkout -q pr; echo z >"$g/cases/sub/01-z.txt"; git rm -q "$g/cases/sub/02-b.txt"
commit nested; git checkout -q main; add 03-x; commit x
expect 0 "subfolder files ignored"
new_repo; add 03-x; commit x; git checkout -q pr; mkdir -p "$g/cases/sub"; echo y >"$g/cases/sub/03-y.txt"; commit y
expect 0 "subfolder add does not clash"

# 13. A clash already on main (the CHE-388 aftermath) does not fail a branch that adds no case
# with that number; the note points at main. A branch that adds a third one still fails (bot review).
new_repo; add 02-x; commit x; git branch -f pr; git checkout -q pr; add 03-c; commit c
expect 0 "clash only on main" "already clashes on main"
new_repo; add 02-x; commit x; git branch -f pr; git checkout -q pr; add 02-y; commit y
expect 1 "branch adds to a clash on main" "02-y.txt"

# 14. A clash on main that the branch only renames inside, or whose case main already has from a
# squash of this branch, is main's clash, not the branch's (second review).
new_repo; add 02-x; commit x; git branch -f pr; git checkout -q pr
git mv "$g/cases/02-b.txt" "$g/cases/02-bee.txt"; git mv "$g/expected/02-b.txt" "$g/expected/02-bee.txt"; commit rename
expect 0 "rename inside a clash on main" "already clashes on main"
new_repo; git checkout -q pr; add 02-y; commit y; git checkout -q main; add 02-y; commit squash
git checkout -q pr; echo more >>"$g/cases/02-y.txt"; commit edit
expect 0 "case already squash-merged into a clash on main" "already clashes on main"

[ "$fail" = 0 ] && echo "test-check-golden-numbers: ok ($n repos)"
exit "$fail"
