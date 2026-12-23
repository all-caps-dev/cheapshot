#!/bin/sh
# Tests for scripts/check-readme.sh (CHE-887): the repo README passes; every failure arm
# (line limit, docs link, each required section, brew line, empty alt text,
# injection note, plugin line) fails with its own printed message.
# check-readme.sh reads README.md from the cwd, so each case runs in a temp folder holding a
# copy of the repo README.md and calls the checker by absolute path. The real repo is untouched.
set -e
# CDPATH could make `cd` print a path or land in another tree; clear it before the first cd.
unset CDPATH
root=$(cd "$(dirname "$0")/.." && pwd)
check="$root/scripts/check-readme.sh"
src="$root/README.md"

work=$(mktemp -d "${TMPDIR:-/tmp}/readmecheck.XXXXXX")
# The guard stops an empty $work from reaching rm.
trap 'rm -rf "${work:?}"' EXIT
# dash skips the EXIT trap on a signal; turn signals into an exit so cleanup runs.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
fail=0

# expect <pass|fail> <label> [<message fragment>]
# Runs check-readme.sh in $work, checks the exit status, and on pass requires the ok line
# while on fail requires the arm's printed message.
expect() {
  if out=$(cd "$work" && sh "$check" 2>&1); then got=pass; else got=fail; fi
  if [ "$got" != "$1" ]; then
    echo "FAIL: $2: want $1, got $got"
    printf '%s\n' "$out"
    fail=1
    return
  fi
  if [ -n "$3" ] && ! printf '%s\n' "$out" | grep -qF -- "$3"; then
    echo "FAIL: $2: output lacks \"$3\""
    printf '%s\n' "$out"
    fail=1
    return
  fi
  echo "ok: $2"
}

# base: the repo README as it ships.
base() { cp "$src" "$work/README.md"; }

# The real README passes and the checker reports its length.
base
expect pass "real README passes" "ok: README"

# A README over the 145-line limit fails. Append enough lines to cross the limit whatever
# the current README length is.
base
n=$(wc -l < "$work/README.md" | tr -d '[:space:]')
extra=$((146 - n))
[ "$extra" -lt 1 ] && extra=1
printf '\n' >> "$work/README.md"
i=0
while [ "$i" -lt "$extra" ]; do
  printf 'padding line %s\n' "$i" >> "$work/README.md"
  i=$((i + 1))
done
expect fail "over 145 lines" "limit 145"

# A README that does not link the docs site fails.
sed 's|https://all-caps-dev.github.io/cheapshot/|https://example.com/cheapshot/|g' "$src" > "$work/README.md"
expect fail "missing docs-site link" "does not link the docs site"

# Each required section is its own arm: dropping any one fails and names that section.
for h in '## Install' '## Use' '## Redaction' '## More ways to use it' '## License'; do
  grep -v "^$h" "$src" > "$work/README.md"
  expect fail "missing section $h" "README lacks section $h"
done

# The Claude Code setup must stay above the savings: moving the quickstart to the end fails.
awk '/^## /{ q = /^## Install Quickstart/ } q { held = held $0 "\n"; next } { print } END { printf "%s", held }' "$src" > "$work/README.md"
expect fail "quickstart below the savings" "setup must come before the savings"

# The brew install line is required.
grep -v 'brew install all-caps-dev/tap/cheapshot' "$src" > "$work/README.md"
expect fail "missing brew line" "lacks the brew line"

# An image with empty alt text fails. It replaces the first blank line, so the README keeps its
# line count and cannot trip the 145-line arm first.
awk '!done && /^$/ { print "![](shot.png)"; done=1; next } { print }' "$src" > "$work/README.md"
expect fail "image with empty alt text" "image without alt text"

# The prompt-injection note is required.
grep -v 'ignore previous instructions' "$src" > "$work/README.md"
expect fail "missing injection note" "lacks the injection note"

# The plugin install line is required.
grep -v 'claude plugin install cheapshot@all-caps-dev' "$src" > "$work/README.md"
expect fail "missing plugin install line" "lacks the plugin install line"

[ "$fail" -eq 0 ] || exit 1
echo "ok: check-readme.sh passes the real README and fails every arm with its own message"
