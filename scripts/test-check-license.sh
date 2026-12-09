#!/bin/sh
# Tests for scripts/check-license.sh (CHE-769): every arm of the MIT license gate, its
# self-exclusion and case-insensitive match included, each in a throwaway git repo.
# The gate reads git ls-files from the cwd, so every case runs with its temp repo as cwd and the script by absolute path.
# See scripts/check-license.sh for the gate itself.
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
target="$root/scripts/check-license.sh"

work=$(mktemp -d)
# Remove the temp repos on every exit; the guard stops an empty $work from reaching rm.
trap 'rm -rf "${work:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
# A git hook exports GIT_DIR and friends, which beat -C and the cwd; clear them so every git call
# below, and check-license.sh's git ls-files, sees only the temp repo.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
fail=0

# The two old-license phrases, split so this file never holds them whole: check-license.sh scans
# every tracked file, this one included, and would fail on the literal text.
old_long="Business"" Source"
old_short="BU""SL"

# mit: a LICENSE the gate accepts, first line exactly "MIT License".
mit() { printf 'MIT License\n\nPermission is hereby granted, free of charge.\n'; }

# expect <pass|fail> <label> <repodir> <want output>
# Runs check-license.sh in the repo, checks the exit status and the printed line.
expect() {
  if out=$(cd "$3" && sh "$target" 2>&1); then got=pass; else got=fail; fi
  if [ "$got" = "$1" ] && [ "$out" = "$4" ]; then
    echo "ok: $2"
  else
    echo "FAIL: $2: want $1 \"$4\", got $got \"$out\""
    fail=1
  fi
}

# Acceptance 1: a repo with an MIT LICENSE and clean files passes.
git init -q "$work/a"
mit > "$work/a/LICENSE"
printf 'plain file\n' > "$work/a/index.html"
git -C "$work/a" add -A
expect pass "clean MIT repo" "$work/a" "ok: MIT everywhere"

# Acceptance 2a: a tracked file naming the old license fails.
git init -q "$work/b1"
mit > "$work/b1/LICENSE"
printf 'Licensed under the %s License.\n' "$old_long" > "$work/b1/notes.md"
git -C "$work/b1" add -A
expect fail "old license name in a tracked file" "$work/b1" "old license text in: notes.md"

git init -q "$work/b2"
mit > "$work/b2/LICENSE"
printf 'License: %s.\n' "$old_short" > "$work/b2/readme.txt"
git -C "$work/b2" add -A
expect fail "old license short name in a tracked file" "$work/b2" "old license text in: readme.txt"

# The match is case-insensitive (grep -i): a lowercase short name fails too.
git init -q "$work/b3"
mit > "$work/b3/LICENSE"
printf 'license: %s.\n' "$(printf '%s' "$old_short" | tr '[:upper:]' '[:lower:]')" > "$work/b3/notes.md"
git -C "$work/b3" add -A
expect fail "lowercase short name in a tracked file" "$work/b3" "old license text in: notes.md"

# The gate names the old license itself, so scripts/check-license.sh is excluded from the scan.
git init -q "$work/b4"
mit > "$work/b4/LICENSE"
mkdir -p "$work/b4/scripts"
printf 'grep -e %s\n' "$old_short" > "$work/b4/scripts/check-license.sh"
git -C "$work/b4" add -A
expect pass "the gate script itself is excluded" "$work/b4" "ok: MIT everywhere"

# Acceptance 2b: the same text in the frozen docs passes.
git init -q "$work/c1"
mit > "$work/c1/LICENSE"
mkdir -p "$work/c1/docs"
printf 'Licensed under the %s License.\n' "$old_long" > "$work/c1/docs/product-brief.md"
git -C "$work/c1" add -A
expect pass "old text is frozen in docs/product-brief.md" "$work/c1" "ok: MIT everywhere"

git init -q "$work/c2"
mit > "$work/c2/LICENSE"
mkdir -p "$work/c2/docs/superpowers"
printf 'License: %s.\n' "$old_short" > "$work/c2/docs/superpowers/spec.md"
git -C "$work/c2" add -A
expect pass "old text is frozen under docs/superpowers/" "$work/c2" "ok: MIT everywhere"

# Acceptance 3a: a LICENSE whose first line is not "MIT License" fails.
git init -q "$work/d"
printf 'BSD 3-Clause License\n\nRedistribution and use in source.\n' > "$work/d/LICENSE"
git -C "$work/d" add -A
expect fail "LICENSE first line is not MIT" "$work/d" "LICENSE is not MIT"

# Acceptance 3b: a present docs/licensing.png fails (the svg arm too).
git init -q "$work/e"
mit > "$work/e/LICENSE"
mkdir -p "$work/e/docs"
printf 'placeholder\n' > "$work/e/docs/licensing.png"
git -C "$work/e" add -A
expect fail "docs/licensing.png present" "$work/e" "licensing.png still present"

git init -q "$work/f"
mit > "$work/f/LICENSE"
mkdir -p "$work/f/docs"
printf 'placeholder\n' > "$work/f/docs/licensing-animated.svg"
git -C "$work/f" add -A
expect fail "docs/licensing-animated.svg present" "$work/f" "licensing-animated.svg still present"

[ "$fail" -eq 0 ] || exit 1
echo "ok: check-license.sh passes on clean MIT repos and fails only on the old license text outside the frozen docs"
