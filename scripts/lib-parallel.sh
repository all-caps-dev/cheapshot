# POSIX sh, sourced. Runs test scripts side by side and reports them in the order they were started.
# The hook suites spend most of their time in fixed waits (a 5 s lock wait, a slow fake binary), so
# side by side they take as long as the longest one. Each keeps its own temp root.
#
#   start <label> <command> [arg]...   run it in the background, its output kept in a file
#   finish                             wait for all, print each log in start order, return 1 unless every one exited 0
par_dir=$(mktemp -d "${TMPDIR:-/tmp}/cheapshot-parallel.XXXXXX") || exit 1
par_n=0
start() {
  # A label with no command would "pass" with nothing run.
  [ "$#" -ge 2 ] || { echo "start: want a label and a command, got: $*" >&2; rm -rf "${par_dir:?}"; exit 2; }
  par_n=$((par_n + 1))
  printf '%s\n' "$1" >"$par_dir/$par_n.label"; shift
  ( rc=0; "$@" >"$par_dir/$par_n.log" 2>&1 || rc=$?; echo "$rc" >"$par_dir/$par_n.rc" ) &
  echo "$!" >"$par_dir/$par_n.pid"
}
finish() {
  par_bad=0; par_i=0
  while [ "$par_i" -lt "$par_n" ]; do
    par_i=$((par_i + 1))
    # The name comes before the wait, so a run that hangs is the last one named.
    echo "== $(cat "$par_dir/$par_i.label")"
    wait "$(cat "$par_dir/$par_i.pid")" 2>/dev/null || :
    [ ! -f "$par_dir/$par_i.log" ] || cat "$par_dir/$par_i.log"
    # No status file means the run was cut off, which is a failure too.
    par_rc=$(cat "$par_dir/$par_i.rc" 2>/dev/null) || par_rc=none
    [ "$par_rc" = 0 ] || { echo "FAIL: $(cat "$par_dir/$par_i.label") ended with status $par_rc"; par_bad=1; }
  done
  rm -rf "${par_dir:?}"; par_n=0
  return "$par_bad"
}
