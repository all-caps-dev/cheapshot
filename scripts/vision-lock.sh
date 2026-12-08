#!/bin/sh
# Runs a command while holding the Vision lock named by CHEAPSHOT_VISION_LOCK (CHE-730), so only one
# Vision-heavy test run at a time uses the Mac's Vision framework. With the variable empty or unset it
# just runs the command: GitHub's hosted runners and Windows run one job per machine and need no lock.
#
# Why: the mini's three self-hosted runners took test-core and the test-slow jobs at the same time,
# and Vision under that load failed reads ("CRImageReaderError error 1", 25 s OCR timeouts) in tests
# the diff never touched (CHE-730). ci.yml sets the variable on those jobs only on a self-hosted
# runner. Any other user on the same Mac can take the same lock for a local run:
#   CHEAPSHOT_VISION_LOCK=/Users/Shared/cheapshot-vision.lock scripts/vision-lock.sh swift test
#
# Uses macOS /usr/bin/lockf (flock(2) underneath): the lock goes when the holder exits, killed or
# not, so a cancelled job cannot leave it held. -k keeps the file, which lockf recommends when several
# processes share a lock, and lockf opens it read-only, so a file another user created still locks;
# umask 022 while lockf runs makes a new lock file 0644 (readable by all), and the command gets
# the caller's umask back.
# The command does not inherit the lock's descriptor. The waiting time counts toward the job's
# timeout-minutes. flock(2) wakes waiters in no set order (-k only keeps the file), so the wait has
# no hard bound; with three runners it is typically the test steps on the other two.
#
# Usage: scripts/vision-lock.sh <command> [args...]
[ $# -gt 0 ] || { echo "usage: $0 <command> [args...]" >&2; exit 2; }
lock="${CHEAPSHOT_VISION_LOCK:-}"
[ -n "$lock" ] || exec "$@"
[ -x /usr/bin/lockf ] || { echo "vision-lock: CHEAPSHOT_VISION_LOCK is set but /usr/bin/lockf is missing" >&2; exit 1; }
start=$(date +%s)
mask=$(umask)
umask 022
echo "vision-lock: waiting for $lock" >&2
# The inner sh prints the wait once the lock is held, restores the umask, then becomes the
# command (exec), so the command's exit status is lockf's. -- keeps a lock path that starts with -
# from reading as a flag.
exec /usr/bin/lockf -k -- "$lock" /bin/sh -c '
  echo "vision-lock: held after $(( $(date +%s) - $1 ))s" >&2
  umask "$2"
  shift 2
  exec "$@"' vision-lock "$start" "$mask" "$@"
