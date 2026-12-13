#!/bin/sh
# Tests for scripts/run-mcp.sh (CHE-825): the thin-PATH launcher GUI apps use for the MCP server.
# A fake npx in a temp folder stands in for the real one, and npm is fenced offline, so nothing
# here touches the network.
# Every case runs run-mcp.sh by absolute path under /bin/sh from PATH=/usr/bin:/bin (or a folder
# with no npx for the 127 case), then checks the argv, PATH, stdin, stdout and stderr the fake
# saw, and every refusal's exit code and single stderr line.
# The fake is given to the launcher through CHEAPSHOT_MCP_PATH_PREPEND, which the launcher puts
# first on PATH, so the launcher's own PATH lookup is what finds it. Where a default prepend
# folder holds a real npx, that real npx would win over the fake and reach the network, so those
# cases are guarded and run only where the fake still wins.
# CHEAPSHOT_TEST_RUN_MCP points the tests at another launcher, which is how the red run was made.
set -u
# Network fence (Opus review fix): if a launcher under test (the red run) resolves the real npx
# instead of the fake, npm stays offline and its registry points at a closed local port, so
# nothing is downloaded or run from the network. npm reads npm_config_* case-insensitively, so the
# uppercase forms are unset first or an inherited one could win (Neon review fix).
unset NPM_CONFIG_OFFLINE NPM_CONFIG_REGISTRY NPM_CONFIG_CACHE NPM_CONFIG_UPDATE_NOTIFIER
npm_config_offline=true; export npm_config_offline
npm_config_registry=http://127.0.0.1:9/; export npm_config_registry
npm_config_update_notifier=false; export npm_config_update_notifier
root=$(cd "$(dirname "$0")/.." && pwd)
target=${CHEAPSHOT_TEST_RUN_MCP:-$root/scripts/run-mcp.sh}

# Stop here if no temp folder could be made, so nothing below writes under / (Neon review fix).
work=$(mktemp -d) || exit 1
[ -n "$work" ] && [ -d "$work" ] || exit 1
# Remove the temp tree on every exit; the guard stops an empty $work from reaching rm.
trap 'rm -rf "${work:?}"' EXIT
# An empty npm cache inside the temp tree, so an offline real npx cannot run a cached
# cheapshot-mcp from ~/.npm either (Neon review fix).
npm_config_cache=$work/npm-cache; export npm_config_cache
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
fail=0

# The fake npx. It records the PATH it was given, its argv, its stdin and its PID, then writes
# one line each to stdout and stderr so the test can prove those streams were not touched. A
# shebang script keeps the launcher's PID through exec, so the recorded PID proves the launcher
# exec'd rather than wrapped the call in a subshell.
fake=$work/fake
mkdir -p "$fake"
cat > "$fake/npx" <<'FAKE'
#!/bin/sh
# Fake npx for scripts/test-run-mcp.sh.
set -u
dir=${CHEAPSHOT_TEST_NPX_DIR:?CHEAPSHOT_TEST_NPX_DIR not set}
printf '%s\n' "$PATH" > "$dir/path"
printf '%s\n' "$$" > "$dir/pid"
: > "$dir/argv"
for arg in "$@"; do
  printf '%s\n' "$arg" >> "$dir/argv"
done
: > "$dir/stdin"
while IFS= read -r line; do
  printf '%s\n' "$line" >> "$dir/stdin"
done
printf '%s\n' 'stdout-from-npx'
printf '%s\n' 'stderr-from-npx' >&2
exit 0
FAKE
chmod 755 "$fake/npx"

# A second prepend folder that holds the fake, for the order case, and an empty one, for the
# no-npx case.
mkdir -p "$work/a" "$work/b" "$work/empty"
cp "$fake/npx" "$work/a/npx"
chmod 755 "$work/a/npx"

out=$work/out
err=$work/err

# run <PATH> <CHEAPSHOT_MCP_PATH_PREPEND|UNSET> <stdin-text> <launcher args...>
# Launches run-mcp.sh with the given environment. UNSET leaves CHEAPSHOT_MCP_PATH_PREPEND unset;
# any other value, including empty, is exported. The launching shell records its own PID first,
# then execs the launcher, so a case can compare it with the fake's PID to prove exec replaced
# the process. An empty <stdin-text> means /dev/null.
# shellcheck disable=SC2016
run() {
  r_path=$1
  r_prepend=$2
  r_stdin=$3
  shift 3
  rm -f "$work/path" "$work/pid" "$work/argv" "$work/stdin" "$work/shellpid"
  if [ -n "$r_stdin" ]; then
    printf '%s\n' "$r_stdin" | (
      PATH=$r_path; export PATH
      if [ "$r_prepend" = UNSET ]; then
        unset CHEAPSHOT_MCP_PATH_PREPEND
      else
        CHEAPSHOT_MCP_PATH_PREPEND=$r_prepend; export CHEAPSHOT_MCP_PATH_PREPEND
      fi
      CHEAPSHOT_TEST_NPX_DIR=$work; export CHEAPSHOT_TEST_NPX_DIR
      CHEAPSHOT_TEST_PIDFILE=$work/shellpid; export CHEAPSHOT_TEST_PIDFILE
      /bin/sh -c 'printf "%s\n" "$$" > "$CHEAPSHOT_TEST_PIDFILE"; t=$1; shift; exec /bin/sh "$t" "$@"' sh "$target" "$@"
    ) >"$out" 2>"$err"
  else
    (
      PATH=$r_path; export PATH
      if [ "$r_prepend" = UNSET ]; then
        unset CHEAPSHOT_MCP_PATH_PREPEND
      else
        CHEAPSHOT_MCP_PATH_PREPEND=$r_prepend; export CHEAPSHOT_MCP_PATH_PREPEND
      fi
      CHEAPSHOT_TEST_NPX_DIR=$work; export CHEAPSHOT_TEST_NPX_DIR
      CHEAPSHOT_TEST_PIDFILE=$work/shellpid; export CHEAPSHOT_TEST_PIDFILE
      /bin/sh -c 'printf "%s\n" "$$" > "$CHEAPSHOT_TEST_PIDFILE"; t=$1; shift; exec /bin/sh "$t" "$@"' sh "$target" "$@" </dev/null
    ) >"$out" 2>"$err"
  fi
}

# check <label> <want> <got>: prints ok or FAIL and records a failure.
check() {
  if [ "$3" = "$2" ]; then
    printf 'ok: %s\n' "$1"
  else
    printf 'FAIL: %s: want %s, got %s\n' "$1" "$2" "$3"
    fail=1
  fi
}

# check_one_line <label> <needle>: the file $err holds exactly one line and that line names
# <needle>.
check_one_line() {
  n=$(awk 'END { print NR }' "$err")
  if [ "$n" -ne 1 ]; then
    printf 'FAIL: %s: want one stderr line, got %s\n' "$1" "$n"
    fail=1
    return
  fi
  case $(cat "$err") in
    *"$2"*) printf 'ok: %s\n' "$1" ;;
    *)
      printf 'FAIL: %s: stderr does not name %s: %s\n' "$1" "$2" "$(cat "$err")"
      fail=1
      ;;
  esac
}

# check_no_dupes <label> <colon-path>: fails when a folder repeats in the PATH the fake saw.
check_no_dupes() {
  dup=$(printf '%s\n' "$2" | tr ':' '\n' | sort | uniq -d)
  if [ -z "$dup" ]; then
    printf 'ok: %s\n' "$1"
  else
    printf 'FAIL: %s: duplicated PATH entries: %s\n' "$1" "$dup"
    fail=1
  fi
}

# refuse <label> <args...>: the launcher must exit 2, print one stderr line naming the pin, and
# never run the fake (no argv file). The fake folder is on PATH, so a launcher that skipped the
# check would run it and leave a record.
refuse() {
  label=$1
  shift 1
  run "/usr/bin:/bin" "$fake" "" "$@"
  status=$?
  check "$label exits 2" 2 "$status"
  if [ -e "$work/argv" ]; then
    printf 'FAIL: %s: npx ran but should not have\n' "$label"
    fail=1
  else
    printf 'ok: %s does not run npx\n' "$label"
  fi
  check_one_line "$label stderr" 'cheapshot-mcp@'
}

# Acceptance 1: a missing argument, an extra one, a tag, ranges, another package and wrong part
# counts all exit 2 before npx runs.
refuse "no argument"
refuse "two arguments" cheapshot-mcp@0.1.7 cheapshot-mcp@0.1.7
refuse "@latest" cheapshot-mcp@latest
refuse "caret range" cheapshot-mcp@^0.1.7
refuse "tilde range" cheapshot-mcp@~0.1.7
refuse "x range" cheapshot-mcp@0.1.x
refuse "comparison range" cheapshot-mcp@\>=0.1.7
refuse "two-part version" cheapshot-mcp@0.1
refuse "four-part version" cheapshot-mcp@0.1.7.1
refuse "prerelease tag" cheapshot-mcp@0.1.7-beta
refuse "empty version" cheapshot-mcp@
refuse "other package" other-mcp@0.1.7
refuse "unpinned package" cheapshot@0.1.7
refuse "bare version" 0.1.7
refuse "oversized part (npm reads it as a tag)" cheapshot-mcp@99999999999999999999.0.0
refuse "ten-digit part" cheapshot-mcp@1234567890.0.0
refuse "leading zero" cheapshot-mcp@00.1.7
refuse "leading zero in the last part" cheapshot-mcp@0.1.07
# A pin holding a newline must still give one stderr line (Neon review fix).
refuse "newline in pin" "$(printf 'cheapshot-mcp@0.1.7\nextra')"

# Acceptance 3: a valid pin runs the fake with argv "-y <pin>", the prepend folder first on PATH,
# the rest of PATH after it in its original order, stdin passed through untouched, and stdout and
# stderr reaching the caller unchanged. The fake's PID must equal the launching shell's PID, which
# only holds when the launcher execs instead of wrapping the call.
run "/usr/bin:/bin" "$fake" "hello-stdin" cheapshot-mcp@0.1.7
check "valid pin exits 0" 0 "$?"
check "argv is -y and the pin" "$(printf '%s\n%s' '-y' 'cheapshot-mcp@0.1.7')" "$(cat "$work/argv")"
check "PATH has the prepend folder first" "$fake:/usr/bin:/bin" "$(cat "$work/path")"
check "stdin reaches npx unchanged" "hello-stdin" "$(cat "$work/stdin")"
check "stdout reaches the caller unchanged" "stdout-from-npx" "$(cat "$out")"
check "stderr reaches the caller unchanged" "stderr-from-npx" "$(cat "$err")"
check "exec replaced the launcher shell" "$(cat "$work/shellpid")" "$(cat "$work/pid")"

# Acceptance 2a: a folder already on PATH, and not first, is not added again; PATH stays exactly
# as it was. Only $work/a, which holds a copy of the fake, sits ahead of $fake, so a real npx in
# /usr/bin (a distro Node) can never win here and reach the network (pre-push review fix).
run "$work/a:$fake:/usr/bin:/bin" "$fake" "" cheapshot-mcp@0.1.7
check "already-on-PATH folder exits 0" 0 "$?"
check "already-on-PATH folder is not duplicated" "$work/a:$fake:/usr/bin:/bin" "$(cat "$work/path")"
check "already-on-PATH argv" "$(printf '%s\n%s' '-y' 'cheapshot-mcp@0.1.7')" "$(cat "$work/argv")"

# Acceptance 2b: a folder listed twice, and one already on PATH, are added at most once each;
# only the not-yet-present folder moves to the front.
run "/usr/bin:/bin" "$fake:/usr/bin:$fake" "" cheapshot-mcp@0.1.7
check "dedupe exits 0" 0 "$?"
check "duplicates in the prepend list are dropped" "$fake:/usr/bin:/bin" "$(cat "$work/path")"
check_no_dupes "prepend list has no duplicate folders" "$(cat "$work/path")"

# Acceptance 2c: several prepend folders keep their given order ahead of the original PATH.
run "/usr/bin:/bin" "$work/a:$work/b" "" cheapshot-mcp@0.1.7
check "multi-folder exits 0" 0 "$?"
check "prepend order is kept" "$work/a:$work/b:/usr/bin:/bin" "$(cat "$work/path")"
check "multi-folder argv" "$(printf '%s\n%s' '-y' 'cheapshot-mcp@0.1.7')" "$(cat "$work/argv")"

# Acceptance 2d: with CHEAPSHOT_MCP_PATH_PREPEND unset the default folders are prepended, but only
# the ones not already on PATH, and the original order stays after them. A real npx in a default
# folder would beat the fake and reach the network, so the cases that move a default folder run
# only when that folder holds no npx.
#
# Unset with both default folders already on PATH: nothing is added, the fake (first) runs.
run "$fake:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" UNSET "" cheapshot-mcp@0.1.7
check "unset prepend exits 0" 0 "$?"
check "default folders already on PATH are not duplicated" "$fake:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" "$(cat "$work/path")"

# Unset with /usr/local/bin absent: that default folder leads PATH and the rest keeps its order.
if [ ! -x /usr/local/bin/npx ]; then
  run "$fake:/opt/homebrew/bin:/usr/bin:/bin" UNSET "" cheapshot-mcp@0.1.7
  check "unset prepend exits 0 (usr-local absent)" 0 "$?"
  check "unset prepend adds the absent default folder" "/usr/local/bin:$fake:/opt/homebrew/bin:/usr/bin:/bin" "$(cat "$work/path")"
else
  printf 'SKIP: unset prepend adds the absent default folder (a real npx in /usr/local/bin would win)\n'
fi

# An empty CHEAPSHOT_MCP_PATH_PREPEND takes the same default.
if [ ! -x /usr/local/bin/npx ]; then
  run "$fake:/opt/homebrew/bin:/usr/bin:/bin" "" "" cheapshot-mcp@0.1.7
  check "empty prepend exits 0" 0 "$?"
  check "empty prepend takes the default" "/usr/local/bin:$fake:/opt/homebrew/bin:/usr/bin:/bin" "$(cat "$work/path")"
else
  printf 'SKIP: empty prepend takes the default (a real npx in /usr/local/bin would win)\n'
fi

# Unset with /opt/homebrew/bin absent: that default folder leads PATH too.
if [ ! -x /opt/homebrew/bin/npx ]; then
  run "$fake:/usr/local/bin:/usr/bin:/bin" UNSET "" cheapshot-mcp@0.1.7
  check "unset prepend exits 0 (homebrew absent)" 0 "$?"
  check "unset prepend adds the other absent default folder" "/opt/homebrew/bin:$fake:/usr/local/bin:/usr/bin:/bin" "$(cat "$work/path")"
else
  printf 'SKIP: unset prepend adds the other absent default folder (a real npx in /opt/homebrew/bin would win)\n'
fi

# Unset with both default folders absent: both lead PATH in the default order, /opt/homebrew/bin
# first (Neon review fix). Runs only where neither default folder holds a real npx.
if [ ! -x /opt/homebrew/bin/npx ] && [ ! -x /usr/local/bin/npx ]; then
  run "$fake:/usr/bin:/bin" UNSET "" cheapshot-mcp@0.1.7
  check "unset prepend exits 0 (both absent)" 0 "$?"
  check "unset prepend adds both default folders in order" "/opt/homebrew/bin:/usr/local/bin:$fake:/usr/bin:/bin" "$(cat "$work/path")"
else
  printf 'SKIP: unset prepend adds both default folders in order (a real npx in a default folder would win)\n'
fi

# Acceptance 4: no npx on the final PATH prints one stderr line naming `brew install node` and
# exits 127. The PATH is an empty folder plus the empty prepend folder, so no host can supply an
# npx by accident.
run "$work/empty" "$work/empty" "" cheapshot-mcp@0.1.7
check "no npx exits 127" 127 "$?"
check_one_line "no npx stderr names brew install node" 'brew install node'
if [ -e "$work/argv" ]; then
  printf 'FAIL: no npx: the fake ran anyway\n'
  fail=1
else
  printf 'ok: no npx: nothing ran\n'
fi

[ "$fail" -eq 0 ] || exit 1
printf 'ok: run-mcp.sh validates the pin, prepends Homebrew folders once, execs npx, and refuses with 2 or 127\n'
