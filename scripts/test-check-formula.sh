#!/bin/sh
# Tests for scripts/check-formula.sh (CHE-891): the pass case and each failure arm, each run
# against a copied formula in a throwaway tree so the real repo files are never touched.
# check-formula.sh reads packaging/homebrew/cheapshot.rb and scripts/render-formula.sh relative
# to the cwd, so every case runs from a temp tree holding copies of both. PATH is cut to a bin
# dir with a ruby symlink plus /usr/bin and /bin, so brew is absent and the no-brew skip prints.
# Broken variants are made with sed from the real formula.
# See scripts/check-formula.sh for the gate itself.
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
target="$root/scripts/check-formula.sh"
formula="$root/packaging/homebrew/cheapshot.rb"
render="$root/scripts/render-formula.sh"

work=$(mktemp -d)
# Remove the temp tree on every exit; the guard stops an empty $work from reaching rm.
trap 'rm -rf "${work:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
# CDPATH would let `cd scripts/..` inside render-formula.sh print a path; keep it out of the run.
unset CDPATH
fail=0

# A PATH with no brew: a bin dir holding a symlinked ruby, then /usr/bin and /bin only.
ruby=$(command -v ruby) || { echo "FAIL: ruby not on PATH"; exit 1; }
bin="$work/bin"; mkdir -p "$bin"
ln -s "$ruby" "$bin/ruby"
path="$bin:/usr/bin:/bin"
if env PATH="$path" sh -c 'command -v brew' >/dev/null 2>&1; then
  echo "FAIL: brew is on the restricted PATH"; fail=1
fi

# tree <name> [sed-expression...]: a fresh temp tree with copies of the render script and the
# real formula, the formula edited by sed when expressions are given.
tree() {
  name=$1; shift
  d="$work/$name"
  mkdir -p "$d/packaging/homebrew" "$d/scripts"
  cp "$render" "$d/scripts/render-formula.sh"
  chmod +x "$d/scripts/render-formula.sh"
  if [ "$#" -eq 0 ]; then
    cp "$formula" "$d/packaging/homebrew/cheapshot.rb"
  else
    sed "$@" "$formula" > "$d/packaging/homebrew/cheapshot.rb"
  fi
}

# expect <pass|fail> <label> <casedir> <needle> [second needle]: runs check-formula.sh in the
# case tree under the restricted PATH and checks the exit status and the printed message.
expect() {
  want=$1; label=$2; dir=$3; needle=$4; needle2=${5:-}
  got=0
  out=$(cd "$dir" && env PATH="$path" sh "$target" 2>&1) || got=$?
  ok=1
  if [ "$want" = pass ]; then [ "$got" -eq 0 ] || ok=0; else [ "$got" -ne 0 ] || ok=0; fi
  case $out in *"$needle"*) : ;; *) ok=0 ;; esac
  if [ -n "$needle2" ]; then case $out in *"$needle2"*) : ;; *) ok=0 ;; esac; fi
  if [ "$ok" -eq 1 ]; then
    echo "ok: $label"
  else
    echo "FAIL: $label: want $want with '$needle', got exit $got: $out"
    fail=1
  fi
}

# The real formula passes, and with no brew on PATH the run takes the no-brew branch.
tree ok
expect pass "the real formula passes" "$work/ok" "ok: formula" "note: brew style skipped, brew not found"

# A url whose download version and file version differ is rejected (CHE-718's arm).
tree url-mismatch -e 's#^  url .*#  url "https://github.com/all-caps-dev/cheapshot/releases/download/v1.2.3/cheapshot-v4.5.6-macos.zip"#'
expect fail "a url whose two versions differ fails" "$work/url-mismatch" "formula url is malformed or its two versions differ"

# A second url line is rejected.
tree two-url -e '/^  url /p'
expect fail "two url lines fail" "$work/two-url" "formula must have exactly one url line"

# A license other than MIT is rejected.
tree license -e 's#^  license .*#  license "Apache-2.0"#'
expect fail "a non-MIT license fails" "$work/license" "formula license is not MIT"

# A macOS pin other than ventura is rejected.
tree macos-pin -e 's#depends_on macos: :ventura#depends_on macos: :sonoma#'
expect fail "a macos pin other than ventura fails" "$work/macos-pin" "formula must use depends_on macos: :ventura"

# A url that is not a cheapshot release zip is rejected by the shape check.
tree url-shape -e 's#^  url .*#  url "https://example.com/cheapshot.zip"#'
expect fail "a url of the wrong shape fails" "$work/url-shape" "formula url is wrong"

# A formula without depends_on "jq" is rejected.
tree no-jq -e '/^  depends_on "jq"/d'
expect fail "a formula without depends_on jq fails" "$work/no-jq" "formula must depend on jq"

# A test block that does not run --version is rejected.
tree no-version -e 's#--version#version#'
expect fail "a test block without --version fails" "$work/no-version" "formula test block must run --version"

# A formula that does not parse as Ruby is rejected before any other check.
tree broken-parse -e 's#^  def install$#  def install(#'
expect fail "a formula that does not parse fails" "$work/broken-parse" "formula does not parse"

[ "$fail" -eq 0 ] || exit 1
echo "ok: check-formula.sh passes on the real formula and fails on each broken variant"
