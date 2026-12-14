#!/bin/sh
# Runs a command while holding the Vision lock named by CHEAPSHOT_VISION_LOCK (CHE-730), so only one
# Vision-heavy test run at a time uses the Mac's Vision framework. With the variable empty or unset it
# just runs the command: GitHub's hosted runners and Windows run one job per machine and need no lock.
#
# Why: the mini's self-hosted runners took test-core and the test-slow jobs at the same time,
# and Vision under that load failed reads ("CRImageReaderError error 1", 25 s OCR timeouts) in tests
# the diff never touched (CHE-730). ci.yml sets the variable on those jobs only on a self-hosted
# runner. Once MACOS_VISION_RUNNER selects three runners, a waiter has at most two CI peers.
# Skip local Vision suites while Mac CI is queued or running. When idle, use the same lock:
#   CHEAPSHOT_VISION_LOCK=/Users/Shared/cheapshot-vision.lock scripts/vision-lock.sh swift test
#
# CI first, lanes wait: before a local Vision suite, a lane checks cheapshot's
# CI runs for macOS jobs with
#   gh run list -R all-caps-dev/cheapshot --status queued
#   gh run list -R all-caps-dev/cheapshot --status in_progress
# and looks at those runs' jobs for a macOS runs-on label (a queued job has no runner name yet).
# When any macOS CI job is queued or running, the lane skips its local Vision suites, lets CI run
# them and reports them as not run locally; its own Vision changes are checked only when its own CI
# run reaches them. The CI jobs take this same lock on the self-hosted runners, so a local run in
# that window only competes with them (overnight CI starved local runs, and local runs made CI time
# out). Touched non-Vision suites still run locally.
#
# Uses macOS /usr/bin/lockf (flock(2) underneath): the lock goes when the holder exits, killed or
# not, so a cancelled job cannot leave it held. -k keeps the file, which lockf recommends when several
# processes share a lock, and lockf opens it read-only, so a file another user created still locks;
# umask 022 while lockf runs makes a new lock file 0644 (readable by all), and the command gets
# the caller's umask back.
# The command does not inherit the lock's descriptor. The waiting time counts toward the job's
# timeout-minutes. flock(2) wakes waiters in no set order (-k only keeps the file), so lockf -t caps
# the wait: CHEAPSHOT_VISION_LOCK_WAIT seconds, default 2400 (40 min, under every Mac job's timeout).
# A waiter that runs out exits 75 (lockf's EX_TEMPFAIL) and fails its step. The cap matters because a
# cancelled job's waiter can outlive the job (seen on #264: the runner did not kill run-slow-suite.sh's
# subshell, which kept waiting under launchd and later took the lock), and because a hung holder
# would otherwise stall every other Mac job until its own timeout.
#
# A cancelled job's processes outlive it (CHE-738): on cancel the Actions runner sends SIGINT, then
# SIGTERM, to the step's shell only, and skips its process-tree kill once that shell exits
# (actions/runner src/Runner.Sdk/ProcessInvoker.cs, CancelAndKillProcessTree), so lockf, swift test
# and xctest carried on under launchd, waiting for the lock or holding it. So this script notes its
# callers (every ancestor process up to launchd) before it waits. Once the lock is held it starts the
# command only if they are all still running, and while the command runs it checks every 5 s; when
# one is gone, it stops the command and everything under it (TERM, then KILL 5 s later).
#
# A nearly full disk breaks Vision for the whole machine (CHE-393), so with a lock named this runs
# scripts/check-vision-disk.sh before waiting and again once the lock is held, and exits 74 without
# starting the command when the volume is under its floor (CHEAPSHOT_VISION_MIN_FREE_GIB, default 20).
#
# Usage: scripts/vision-lock.sh <command> [args...]
[ $# -gt 0 ] || { echo "usage: $0 <command> [args...]" >&2; exit 2; }
lock="${CHEAPSHOT_VISION_LOCK:-}"
[ -n "$lock" ] || exec "$@"
# CDPATH= so an exported CDPATH cannot make cd print a directory into $disk (Neon review).
disk="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/check-vision-disk.sh"
sh "$disk" || exit $?
[ -x /usr/bin/lockf ] || { echo "vision-lock: CHEAPSHOT_VISION_LOCK is set but /usr/bin/lockf is missing" >&2; exit 1; }
wait="${CHEAPSHOT_VISION_LOCK_WAIT:-2400}"
case $wait in ''|*[!0-9]*) echo "vision-lock: CHEAPSHOT_VISION_LOCK_WAIT must be whole seconds, got '$wait'" >&2; exit 2;; esac
start=$(date +%s)
mask=$(umask)
# The callers, nearest first, as a comma list for ps -p; launchd (pid 1) is left out.
callers=""
p=$PPID
while [ "${p:-1}" -gt 1 ]; do
  callers="${callers:+$callers,}$p"
  p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
done
umask 022
echo "vision-lock: waiting up to ${wait}s for $lock" >&2
# The inner sh prints the wait once the lock is held, restores the umask, checks that the callers
# are still there, runs the command in the background (stdin passed on through fd 3) and watches
# both; its exit status is the command's, so the step's is lockf's. -- keeps a lock path that
# starts with - from reading as a flag.
exec /usr/bin/lockf -k -t "$wait" -- "$lock" /bin/sh -c '
  echo "vision-lock: held after $(( $(date +%s) - $1 ))s" >&2
  umask "$2"
  callers=$3
  # The disk may have filled during the wait (CHE-393).
  sh "$4" || exit $?
  shift 4
  gone() {
    [ -n "$callers" ] || return 1
    [ "$(ps -p "$callers" -o pid= 2>/dev/null | wc -l)" -lt "$(echo "$callers" | tr , "\n" | wc -l)" ]
  }
  stop() {
    # The command and every process under it, from one ps listing: signal $1 first, KILL 5 s later.
    tree=$(ps -axo pid=,ppid= | awk -v root="$cmd" "{ par[\$1] = \$2 }
      END { want[root] = 1; more = 1
            while (more) { more = 0; for (p in par) if (!(p in want) && (par[p] in want)) { want[p] = 1; more = 1 } }
            for (p in want) print p }")
    kill -"$1" $tree 2>/dev/null
    sleep 5
    kill -KILL $tree 2>/dev/null
  }
  if gone; then
    echo "vision-lock: the job that asked for the lock is gone, so the command was not started" >&2
    exit 1
  fi
  exec 3<&0
  "$@" 0<&3 3<&- &
  cmd=$!
  exec 3<&-
  # The command started with SIGPIPE at its default; this sh ignores it from here, so a message to
  # a pipe whose reader is gone (tee, once the job ends) cannot kill the watcher.
  trap "" PIPE
  # An async list starts with SIGINT ignored, so a Ctrl-C reaches the command only through this
  # trap: INT first (exit 130 as before), TERM for anything else.
  trap "stop INT; exit 130" INT
  trap "stop TERM; exit 143" TERM HUP
  while kill -0 "$cmd" 2>/dev/null; do
    if gone; then
      stop TERM
      echo "vision-lock: the job that asked for the lock is gone, so the command was stopped" >&2
      break
    fi
    # wait, not a bare sleep, so a trap runs at once rather than when the sleep ends.
    sleep 5 & wait $!
  done
  wait "$cmd"' vision-lock "$start" "$mask" "$callers" "$disk" "$@"
