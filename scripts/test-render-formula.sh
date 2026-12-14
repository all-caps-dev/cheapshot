#!/bin/sh
# Tests for scripts/render-formula.sh (CHE-886): a valid tag and sha256 render the formula with
# only its url and sha256 lines changed; a prerelease tag is accepted; a bad tag, a bad sha256 or
# missing arguments are refused. Offline, POSIX sh, temp folder only: it never writes in the repo.
# Usage: sh scripts/test-render-formula.sh
set -u
# CDPATH could make `cd` print a path or land in another tree; clear it before the first cd.
unset CDPATH
cd "$(dirname "$0")/.." || exit 1
f=packaging/homebrew/cheapshot.rb
sha=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
d="$(mktemp -d "${TMPDIR:-/tmp}/render-formula.XXXXXX")" || { echo "FAIL: mktemp"; exit 1; }
trap 'rm -rf "${d:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
cp "$f" "$d/formula.orig" || { echo "FAIL: cannot copy $f"; exit 1; }
fail=0

ok() { printf 'ok: %s\n' "$1"; }
bad() { printf 'FAIL: %s: %s\n' "$1" "$2"; fail=1; }

# expect_rc <case> <want> <stderr text> <args...>: runs render-formula.sh with those arguments and
# checks the exit status, that stderr names the refusal (so the right check ran, not a shell error
# that also exits 2) and that no formula text reached stdout.
expect_rc() {
  name=$1; want=$2; needle=$3; shift 3
  rc=0
  sh scripts/render-formula.sh "$@" > "$d/out" 2> "$d/err" || rc=$?
  if [ "$rc" != "$want" ]; then
    bad "$name" "exited $rc, want $want: $(cat "$d/err")"
  elif ! grep -qF -- "$needle" "$d/err"; then
    bad "$name" "stderr lacks '$needle': $(cat "$d/err")"
  elif [ -s "$d/out" ]; then
    bad "$name" "printed formula text before refusing"
  else
    ok "$name"
  fi
}

# expect_usage <case> <args...>: the ${1:?} / ${2:?} usage guard must refuse the call. Its exit
# status depends on the shell (bash 3.2 as macOS /bin/sh exits 1, dash on Linux exits 2), so the
# test pins the guard by its message on stderr and requires a non-zero status, not one number.
expect_usage() {
  name=$1; shift
  rc=0
  sh scripts/render-formula.sh "$@" > "$d/out" 2> "$d/err" || rc=$?
  if [ "$rc" -eq 0 ]; then
    bad "$name" "exited 0, want a refusal"
  elif ! grep -qF 'usage: render-formula.sh' "$d/err"; then
    bad "$name" "exited $rc without the usage message: $(cat "$d/err")"
  else
    ok "$name"
  fi
}

# A valid render: exactly the url and sha256 lines change, so the diff holds 4 lines (one < and
# one > for each), and the rest of the formula (license, jq dependency, test block) survives.
if sh scripts/render-formula.sh v9.8.7 "$sha" > "$d/valid.rb" 2> "$d/err"; then
  n="$(diff "$f" "$d/valid.rb" | grep -c '^[<>]')" || true
  if [ "$n" != 4 ]; then
    bad valid-render "changed $n lines against $f, want 4"
  elif ! grep -qF 'url "https://github.com/all-caps-dev/cheapshot/releases/download/v9.8.7/cheapshot-v9.8.7-macos.zip"' "$d/valid.rb"; then
    bad valid-render "url line is wrong"
  elif ! grep -qF "sha256 \"$sha\"" "$d/valid.rb"; then
    bad valid-render "sha256 line is wrong"
  elif ! grep -qF 'depends_on "jq"' "$d/valid.rb"; then
    bad valid-render "rendered formula lost depends_on \"jq\""
  else
    ok valid-render
  fi
else
  rc=$?
  bad valid-render "exited $rc: $(cat "$d/err")"
fi

# A prerelease tag is a shape release.yml tags carry, so it must be accepted and land in the url.
if sh scripts/render-formula.sh v1.2.3-rc.1 "$sha" > "$d/pre.rb" 2> "$d/err"; then
  if grep -qF 'url "https://github.com/all-caps-dev/cheapshot/releases/download/v1.2.3-rc.1/cheapshot-v1.2.3-rc.1-macos.zip"' "$d/pre.rb"; then
    ok prerelease-tag
  else
    bad prerelease-tag "prerelease tag did not reach the url line"
  fi
else
  rc=$?
  bad prerelease-tag "exited $rc: $(cat "$d/err")"
fi

# Bad tags: the tag goes into a URL and a sed replacement, so a tag that reaches the shape check
# is refused with 2. An empty tag is caught earlier by the ${1:?} usage guard, whose status is
# shell-dependent (see expect_usage), so that one is pinned by the usage message, not by 2.
expect_rc bad-tag-no-leading-v 2 'render-formula: bad tag:' 1.2.3 "$sha"
expect_rc bad-tag-pipe 2 'render-formula: bad tag:' 'v1.0.0|x' "$sha"
expect_usage bad-tag-empty '' "$sha"

# Bad sha256: 64 lowercase hex only. Short, uppercase and non-hex values are refused with 2.
expect_rc bad-sha-short 2 'render-formula: bad sha256:' v1.2.3 abc
expect_rc bad-sha-uppercase 2 'render-formula: bad sha256:' v1.2.3 "$(printf '%s' "$sha" | tr 'a-f' 'A-F')"
z8=zzzzzzzz
expect_rc bad-sha-non-hex 2 'render-formula: bad sha256:' v1.2.3 "$z8$z8$z8$z8$z8$z8$z8$z8"

# Missing arguments: the usage guard refuses both the empty call and a tag with no sha256.
expect_usage missing-all-arguments
expect_usage missing-sha256-argument v1.2.3

# render-formula.sh only reads the formula; prove the repo file is byte-identical afterwards.
if diff -q "$f" "$d/formula.orig" >/dev/null 2>&1; then
  ok repo-untouched
else
  bad repo-untouched "$f changed during the test"
fi

[ "$fail" -eq 0 ] || exit 1
