#!/bin/sh
# Tests for scripts/t3-install-helper.sh (CHE-826): the dry-run plan for a T3 Code
# install, its argument errors and exit codes, and proof that it writes nothing.
# Every case runs the helper against a fake T3 home in a temp folder, then compares a
# manifest of that home before and after the run. Runs under sh and dash.
set -u

here=$(cd "$(dirname "$0")" && pwd)
helper="$here/t3-install-helper.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/t3-install-helper-test.XXXXXX") || exit 1
# chmod first: the unreadable-provider case leaves a mode 000 folder behind on failure.
trap 'chmod -R u+rwx "${tmp:?}" 2>/dev/null; rm -rf "${tmp:?}"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

fail=0

ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# manifest <dir>: every path and every file's checksum, sorted. Compared before and
# after each run to prove the helper writes nothing.
manifest() {
  dir=$1
  echo "paths:"
  # stderr dropped: the unreadable-provider fixture makes find warn, the same way twice.
  find "$dir" -print 2>/dev/null | LC_ALL=C sort
  echo "files:"
  find "$dir" -type f -exec cksum {} + 2>/dev/null | LC_ALL=C sort
}

# The fake T3 home: one agy provider with a plugins.json (extend), one agy provider
# without (write), a codex instance with its shadow home, one whose shadow T3 has not
# made yet, and a folder named codex (the default instance, which the helper skips).
home="$tmp/home"
mkdir -p "$home/providers/antigravity/agy-1/config"
mkdir -p "$home/providers/antigravity/agy-2"
mkdir -p "$home/providers/codex/cdx-1/shadow"
mkdir -p "$home/providers/codex/cdx-2"
mkdir -p "$home/providers/codex/codex/shadow"
printf '{}\n' > "$home/providers/antigravity/agy-1/config/plugins.json"

# A T3 root with no provider folders, and a file that is not a folder.
empty="$tmp/empty"
mkdir -p "$empty"
# A T3 root with no provider folders whose name carries a backslash escape.
bs_empty="$tmp/a\\cb"
mkdir -p "$bs_empty"
mkdir -p "$tmp/nope-parent"
# The file sits in its own parent so the manifest covers the file the helper is pointed at.
mkdir -p "$tmp/file-parent"
notafolder="$tmp/file-parent/notafolder"
printf 'not a directory\n' > "$notafolder"
# A T3 root whose providers/codex and providers/antigravity cannot be listed.
locked="$tmp/locked"
mkdir -p "$locked/providers/codex/cdx-1/shadow" "$locked/providers/antigravity/agy-1/config"
printf '{}\n' > "$locked/providers/antigravity/agy-1/config/plugins.json"

# check_run <shell> <label> <fixture> <want-exit> [helper args...]
# Runs the helper, checks the exit status and that the fixture is byte-identical.
check_run() {
  rs=$1
  label=$2
  fixture=$3
  want=$4
  shift 4
  manifest "$fixture" > "$tmp/before"
  "$rs" "$helper" "$@" > "$tmp/out" 2> "$tmp/err"
  rc=$?
  manifest "$fixture" > "$tmp/after"
  if [ "$rc" -eq "$want" ]; then
    ok "$label: exit $want"
  else
    bad "$label: exit want $want, got $rc"
  fi
  if cmp -s "$tmp/before" "$tmp/after"; then
    ok "$label: writes nothing"
  else
    bad "$label: fake home changed"
  fi
}

# expect_usage <label>: one usage line on stderr, nothing on stdout.
expect_usage() {
  label=$1
  if [ -s "$tmp/out" ]; then
    bad "$label: unexpected stdout"
  else
    ok "$label: no stdout"
  fi
  lines=$(wc -l < "$tmp/err" | tr -d ' ')
  if [ "$lines" -eq 1 ] && grep -q '^usage: t3-install-helper.sh ' "$tmp/err"; then
    ok "$label: one usage line"
  else
    bad "$label: want one usage line, got $lines"
  fi
}

# expect_out <label> <line>...: stdout is exactly these lines, stderr is empty.
expect_out() {
  label=$1
  shift
  : > "$tmp/expected"
  for line in "$@"; do
    printf '%s\n' "$line" >> "$tmp/expected"
  done
  LC_ALL=C sort "$tmp/expected" > "$tmp/expected.sorted"
  LC_ALL=C sort "$tmp/out" > "$tmp/out.sorted"
  if cmp -s "$tmp/expected.sorted" "$tmp/out.sorted"; then
    ok "$label: output"
  else
    bad "$label: output differs"
    diff -u "$tmp/expected.sorted" "$tmp/out.sorted"
  fi
  if [ -s "$tmp/err" ]; then
    bad "$label: unexpected stderr"
  else
    ok "$label: no stderr"
  fi
}

agy_ext="agy: would extend $home/providers/antigravity/agy-1/config/plugins.json with entries [{\"path\": \"~/.gemini/config/plugins\"}]"
agy_write="agy: would write $home/providers/antigravity/agy-2/config/plugins.json with entries [{\"path\": \"~/.gemini/config/plugins\"}]"
codex_default="codex: the default instance (id codex) reads ~/.codex, or the home path T3 is given for it; install there as for the CLI"
codex_home="codex: instance cdx-1 runs with CODEX_HOME=$home/providers/codex/cdx-1/shadow, an auth overlay over the shared home; whether config is read there waits on CHE-797"
codex_noshadow="codex: instance cdx-2 will run with CODEX_HOME=$home/providers/codex/cdx-2/shadow, not created yet (T3 makes it when the instance first runs), an auth overlay over the shared home; whether config is read there waits on CHE-797"
apply_line="--apply is not built yet: it waits on the live T3 check (CHE-800 agy, CHE-797 Codex); nothing written."

for sh_bin in sh dash; do
  if ! command -v "$sh_bin" >/dev/null 2>&1; then
    echo "skip: $sh_bin not found"
    continue
  fi
  echo "== $sh_bin"

  check_run "$sh_bin" "$sh_bin: no args" "$empty" 2
  expect_usage "$sh_bin: no args"

  check_run "$sh_bin" "$sh_bin: no t3-home" "$empty" 2 --host agy
  expect_usage "$sh_bin: no t3-home"

  check_run "$sh_bin" "$sh_bin: no host" "$home" 2 --t3-home "$home"
  expect_usage "$sh_bin: no host"

  check_run "$sh_bin" "$sh_bin: unknown host" "$home" 2 --host foo --t3-home "$home"
  expect_usage "$sh_bin: unknown host"

  check_run "$sh_bin" "$sh_bin: t3-home is a file" "$tmp/file-parent" 2 --host agy --t3-home "$notafolder"
  expect_usage "$sh_bin: t3-home is a file"

  check_run "$sh_bin" "$sh_bin: t3-home is missing" "$tmp/nope-parent" 2 --host agy --t3-home "$tmp/nope-parent/nope"
  expect_usage "$sh_bin: t3-home is missing"

  check_run "$sh_bin" "$sh_bin: agy plan" "$home" 0 --host agy --t3-home "$home"
  expect_out "$sh_bin: agy plan" "$agy_ext" "$agy_write"

  check_run "$sh_bin" "$sh_bin: agy no providers" "$empty" 1 --host agy --t3-home "$empty"
  expect_out "$sh_bin: agy no providers" "no provider folders found under $empty/providers/antigravity"

  check_run "$sh_bin" "$sh_bin: codex plan" "$home" 0 --host codex --t3-home "$home"
  # The folder named codex is skipped, and cdx-2's missing shadow is stated, not claimed.
  expect_out "$sh_bin: codex plan" "$codex_default" "$codex_home" "$codex_noshadow"

  # Trailing slashes are dropped, so no "//" lands in a printed path.
  check_run "$sh_bin" "$sh_bin: codex trailing slash" "$home" 0 --host codex --t3-home "$home//"
  expect_out "$sh_bin: codex trailing slash" "$codex_default" "$codex_home" "$codex_noshadow"

  check_run "$sh_bin" "$sh_bin: agy trailing slash" "$home" 0 --host agy --t3-home "$home/"
  expect_out "$sh_bin: agy trailing slash" "$agy_ext" "$agy_write"

  # "/" itself stays "/", not "" (only when the real root has no providers folder).
  if [ ! -e /providers ]; then
    check_run "$sh_bin" "$sh_bin: root t3-home" "$empty" 1 --host agy --t3-home /
    expect_out "$sh_bin: root t3-home" "no provider folders found under /providers/antigravity"
  fi

  # An unreadable provider folder fails on stderr instead of looking empty. Skipped when
  # mode 000 still reads (root).
  chmod 000 "$locked/providers/codex" "$locked/providers/antigravity"
  if [ -r "$locked/providers/codex" ]; then
    echo "skip: $sh_bin: unreadable provider (running as root)"
  else
    for h in codex agy; do
      [ "$h" = agy ] && pdir=antigravity || pdir=codex
      check_run "$sh_bin" "$sh_bin: $h unreadable provider" "$locked" 1 --host "$h" --t3-home "$locked"
      if [ ! -s "$tmp/out" ] && [ "$(cat "$tmp/err")" = "cannot read $locked/providers/$pdir: check its permissions" ]; then
        ok "$sh_bin: $h unreadable provider: error on stderr"
      else
        bad "$sh_bin: $h unreadable provider: want one error line on stderr"
      fi
    done
  fi
  chmod 755 "$locked/providers/codex" "$locked/providers/antigravity"

  # An unreadable instance folder, or agy's config/ under it, fails the same way instead of
  # giving "would write" over an existing plugins.json or "not created yet" for an existing
  # shadow home (bot review fix).
  for lk in codex/cdx-1 antigravity/agy-1 antigravity/agy-1/config; do
    chmod 000 "$locked/providers/$lk"
    if [ -r "$locked/providers/$lk" ]; then
      echo "skip: $sh_bin: unreadable $lk (running as root)"
    else
      case $lk in codex/*) h=codex ;; *) h=agy ;; esac
      check_run "$sh_bin" "$sh_bin: unreadable $lk" "$locked" 1 --host "$h" --t3-home "$locked"
      if [ "$(cat "$tmp/err")" = "cannot read $locked/providers/$lk: check its permissions" ]; then
        ok "$sh_bin: unreadable $lk: error on stderr"
      else
        bad "$sh_bin: unreadable $lk: want one error line on stderr"
      fi
    fi
    chmod 755 "$locked/providers/$lk"
  done

  # T3's default Codex instance has no providers folder, so an empty root still has a plan
  # (Opus review fix: the old helper exited 1 here on a real T3 home).
  check_run "$sh_bin" "$sh_bin: codex default only" "$empty" 0 --host codex --t3-home "$empty"
  expect_out "$sh_bin: codex default only" "$codex_default"

  check_run "$sh_bin" "$sh_bin: apply refused" "$home" 3 --host agy --t3-home "$home" --apply
  expect_out "$sh_bin: apply refused" "$apply_line"

  # A backslash in a path is printed as is: dash's echo would read \c as "stop output" and cut the
  # plan line (pre-push review fix).
  check_run "$sh_bin" "$sh_bin: backslash path" "$bs_empty" 1 --host agy --t3-home "$bs_empty"
  expect_out "$sh_bin: backslash path" "no provider folders found under $bs_empty/providers/antigravity"
done

if [ "$fail" -eq 0 ]; then
  echo "ok: t3-install-helper.sh prints the plan, refuses --apply, and writes nothing"
else
  exit 1
fi
