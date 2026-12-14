#!/bin/sh
# Tests scripts/check-plugin-pin-bump.sh (CHE-736) in a throwaway git repo: a moved pin needs a
# higher plugin version in both plugin.json and marketplace.json, above both the merge base and
# the base's current tip; an unmoved pin needs nothing.
set -e
# Run from a git hook, these would point the throwaway repo's commands at the real one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/test-check-plugin-pin-bump.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM

repo="$tmp/repo"
mkdir -p "$repo/scripts" "$repo/plugin/.claude-plugin" "$repo/.claude-plugin"
cp "$here/check-plugin-pin-bump.sh" "$repo/scripts/"
cd "$repo"
git init -q -b main
git config user.email test@example.invalid
git config user.name test
git config commit.gpgsign false

write() {  # pin version, plugin version, marketplace version
  printf '{ "mcpServers": { "cheapshot": { "command": "npx", "args": ["-y", "cheapshot-mcp@%s"] } } }\n' "$1" > plugin/.mcp.json
  printf '{ "name": "cheapshot", "version": "%s" }\n' "$2" > plugin/.claude-plugin/plugin.json
  printf '{ "plugins": [ { "name": "cheapshot", "version": "%s" } ] }\n' "$3" > .claude-plugin/marketplace.json
}
write 0.1.6 0.1.7 0.1.7
git add -A && git commit -q -m base

fails=0
case_() {  # name, expected exit, pin, plugin, marketplace
  git checkout -q -B "t" main
  write "$3" "$4" "$5"
  git commit -q -am "$1" --allow-empty
  set +e; out=$(sh scripts/check-plugin-pin-bump.sh main 2>&1); code=$?; set -e
  if [ "$code" != "$2" ]; then echo "FAIL $1: exit $code, want $2"; echo "$out"; fails=$((fails + 1)); else echo "ok   $1"; fi
}

case_ "pin unchanged, no bump"                 0 0.1.6 0.1.7 0.1.7
case_ "pin unchanged, plugin bumped anyway"    0 0.1.6 0.1.8 0.1.8
case_ "pin moved, both bumped"                 0 0.1.7 0.1.8 0.1.8
case_ "pin moved, minor bump"                  0 0.1.7 0.2.0 0.2.0
case_ "pin moved, no bump"                     1 0.1.7 0.1.7 0.1.7
case_ "pin moved, plugin.json only"            1 0.1.7 0.1.8 0.1.7
case_ "pin moved, marketplace only"            1 0.1.7 0.1.7 0.1.8
case_ "pin moved, version went down"           1 0.1.7 0.1.6 0.1.6
case_ "pin moved, 0.1.10 beats 0.1.9"          0 0.1.7 0.1.10 0.1.10
case_ "pin moved, version not semver"          1 0.1.7 0.1.8-rc1 0.1.8-rc1

# Any change to the file counts, not only the version in args.
git checkout -q -B t main
sed 's/"npx"/"npx" /' plugin/.mcp.json > plugin/.mcp.json.new && mv plugin/.mcp.json.new plugin/.mcp.json
git commit -q -am "whitespace only"
set +e; sh scripts/check-plugin-pin-bump.sh main >/dev/null 2>&1; code=$?; set -e
if [ "$code" = 1 ]; then echo "ok   any change to .mcp.json needs a bump"; else echo "FAIL any change: exit $code, want 1"; fails=$((fails + 1)); fi

# Main moved on after the branch left it (PR #329 Astra review): the branch's version must beat
# main's tip too, not only the merge base. Each case branches from the old main, then main moves.
diverged() {  # name, expected exit, main's new pin, plugin, marketplace, branch pin, plugin, marketplace
  git checkout -q -B old main
  git checkout -q -B t old
  write "$6" "$7" "$8"
  git commit -q -am "$1 (branch)" --allow-empty
  git checkout -q -B moved old
  write "$3" "$4" "$5"
  git commit -q -am "$1 (main moves)" --allow-empty
  git checkout -q t
  set +e; out=$(sh scripts/check-plugin-pin-bump.sh moved 2>&1); code=$?; set -e
  if [ "$code" != "$2" ]; then echo "FAIL $1: exit $code, want $2"; echo "$out"; fails=$((fails + 1)); else echo "ok   $1"; fi
}
diverged "diverged: main bumped to the branch's version, pin unmoved on main" 1 0.1.6 0.1.8 0.1.8  0.1.7 0.1.8 0.1.8
diverged "diverged: main bumped past the branch"                              1 0.1.7 0.1.9 0.1.9  0.1.7 0.1.8 0.1.8
diverged "diverged: main bumped marketplace only"                             1 0.1.6 0.1.7 0.1.8  0.1.7 0.1.8 0.1.8
diverged "diverged: branch beats main's new version"                          0 0.1.6 0.1.8 0.1.8  0.1.7 0.1.9 0.1.9
diverged "diverged: main moved without a bump"                                0 0.1.6 0.1.7 0.1.7  0.1.7 0.1.8 0.1.8
diverged "diverged: branch leaves the pin alone"                              0 0.1.7 0.1.8 0.1.8  0.1.6 0.1.7 0.1.7
git checkout -q main

# A missing base ref is a usage error.
set +e; sh scripts/check-plugin-pin-bump.sh no-such-ref >/dev/null 2>&1; code=$?; set -e
if [ "$code" = 2 ]; then echo "ok   missing base ref is exit 2"; else echo "FAIL missing base: exit $code, want 2"; fails=$((fails + 1)); fi

# From the base itself there is nothing to compare.
git checkout -q main
if sh scripts/check-plugin-pin-bump.sh main >/dev/null 2>&1; then echo "ok   on main itself"; else echo "FAIL on main itself"; fails=$((fails + 1)); fi

[ "$fails" = 0 ] || { echo "$fails case(s) failed"; exit 1; }
echo "ok: check-plugin-pin-bump"
