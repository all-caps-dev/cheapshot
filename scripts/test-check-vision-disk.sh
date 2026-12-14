#!/bin/sh
# Tests for scripts/check-vision-disk.sh and its use in scripts/vision-lock.sh (CHE-393), offline.
# A fake df on PATH prints a canned `df -Pk` reading, so no real disk has to be full. Runs from
# scripts/check-workflows.sh. Model: scripts/test-run-slow-suite.sh.
set -e
cd "$(dirname "$0")/.."
unset CHEAPSHOT_VISION_MIN_FREE_GIB

d=$(mktemp -d)
# Remove the temp dir on every exit, not only the last line: set -e or a signal would leak it.
trap 'rm -rf "${d:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
fail=0

# fakedf <free KiB, or a word> [free KiB for the second and later calls]
fakedf() {
  cat >"$d/df" <<EOF2
#!/bin/sh
n=\$(cat "$d/df.calls" 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n >"$d/df.calls"
free=$1; [ \$n -gt 1 ] && [ -n "${2:-}" ] && free=${2:-}
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/disk3s1 482344960 400000000 \$free 90% /System/Volumes/Data"
EOF2
  chmod +x "$d/df"
  rm -f "$d/df.calls"
}

# check <want exit status> <label> <substring in output, or -> <command...>
check() {
  want=$1; label=$2; needle=$3; shift 3
  got=0
  out=$(PATH="$d:$PATH" "$@" 2>&1) || got=$?
  [ "$got" -eq "$want" ] || { echo "FAIL: $label: want exit $want, got $got: $out"; fail=1; }
  if [ "$needle" != "-" ]; then
    case $out in
      *"$needle"*) : ;;
      *) echo "FAIL: $label: no '$needle' in output: $out"; fail=1 ;;
    esac
  fi
}

gib=1048576
# A. 56 GiB free against the default 20 GiB floor passes and says both numbers.
fakedf $((56 * gib))
check 0 "plenty passes" "56 GiB free, floor 20 GiB" sh scripts/check-vision-disk.sh
# B. 12 GiB free (the mini on 2026-12-12) fails with 74 and names the cause.
fakedf $((12 * gib))
check 74 "nearly full fails" "12 GiB free on the volume holding ., under the 20 GiB floor" sh scripts/check-vision-disk.sh
check 74 "nearly full names the purge" "Vision's compiled models" sh scripts/check-vision-disk.sh
# C. Exactly the floor passes; one KiB under it fails.
fakedf $((20 * gib))
check 0 "at the floor passes" "20 GiB free" sh scripts/check-vision-disk.sh
fakedf $((20 * gib - 1))
check 74 "just under the floor fails" "19 GiB free" sh scripts/check-vision-disk.sh
# D. The floor comes from CHEAPSHOT_VISION_MIN_FREE_GIB; 0 turns the check off without reading df.
fakedf $((12 * gib))
check 0 "lower floor passes" "floor 10 GiB" env CHEAPSHOT_VISION_MIN_FREE_GIB=10 sh scripts/check-vision-disk.sh
rm -f "$d/df.calls"
check 0 "floor 0 is off" - env CHEAPSHOT_VISION_MIN_FREE_GIB=0 sh scripts/check-vision-disk.sh
[ ! -f "$d/df.calls" ] || { echo "FAIL: floor 0 still ran df"; fail=1; }
check 2 "bad floor exits 2" "whole GiB" env CHEAPSHOT_VISION_MIN_FREE_GIB=2.5 sh scripts/check-vision-disk.sh
# A floor too long for the shell's test exits 2, not 0 (Opus review: `[ -gt ]` errors, and `|| exit 0` turned the check off).
check 2 "huge floor exits 2" "whole GiB" env CHEAPSHOT_VISION_MIN_FREE_GIB=99999999999999999999 sh scripts/check-vision-disk.sh
# E. No reading from df fails (exit 1) rather than passing.
fakedf "-"
check 1 "no reading fails" "no free-space reading" sh scripts/check-vision-disk.sh

# F. vision-lock.sh with a lock named and a nearly full disk exits 74 before waiting, and the
# command never runs. The check comes before the lockf check, so this runs on Linux too.
fakedf $((12 * gib))
check 74 "vision-lock refuses on a full disk" "under the 20 GiB floor" env CHEAPSHOT_VISION_LOCK="$d/lock" sh scripts/vision-lock.sh touch "$d/ran"
[ ! -f "$d/ran" ] || { echo "FAIL: vision-lock ran the command on a full disk"; fail=1; }
# F2. An exported CDPATH with its own scripts/ dir must not move the disk check: `cd scripts`
# would print that dir into vision-lock.sh's path, and the check would not run (Fable review).
mkdir -p "$d/cdpath/scripts"
fakedf $((12 * gib))
check 74 "CDPATH does not move the disk check" "under the 20 GiB floor" env CDPATH="$d/cdpath" CHEAPSHOT_VISION_LOCK="$d/lock" sh scripts/vision-lock.sh touch "$d/ran"
[ ! -f "$d/ran" ] || { echo "FAIL: vision-lock ran the command with CDPATH set"; fail=1; }
# G. With no lock named (GitHub's hosted runners) the disk is not checked.
rm -f "$d/df.calls"
check 0 "no lock, no check" - env CHEAPSHOT_VISION_LOCK= sh scripts/vision-lock.sh true
[ ! -f "$d/df.calls" ] || { echo "FAIL: vision-lock checked the disk with no lock named"; fail=1; }

# H and I need lockf (macOS). H: plenty of disk, the command runs under the lock.
# I: the disk fills while waiting (second df reading low): 74 once held, and the command never runs.
if [ -x /usr/bin/lockf ]; then
  fakedf $((56 * gib))
  check 0 "vision-lock runs the command" - env CHEAPSHOT_VISION_LOCK="$d/lock" sh scripts/vision-lock.sh touch "$d/ran"
  [ -f "$d/ran" ] || { echo "FAIL: vision-lock did not run the command"; fail=1; }
  rm -f "$d/ran"
  fakedf $((56 * gib)) $((12 * gib))
  check 74 "vision-lock rechecks once held" "under the 20 GiB floor" env CHEAPSHOT_VISION_LOCK="$d/lock" sh scripts/vision-lock.sh touch "$d/ran"
  [ ! -f "$d/ran" ] || { echo "FAIL: vision-lock ran the command after the disk filled"; fail=1; }
elif [ "$(uname)" = Darwin ]; then
  # test-core runs this on macOS to cover H and I; a silent skip there would undo that (bot review).
  echo "FAIL: /usr/bin/lockf missing on macOS, cases H and I did not run"; fail=1
fi

[ "$fail" -eq 0 ] || exit 1
echo "test-check-vision-disk.sh: ok"
