#!/bin/sh
# Fails fast when the volume a Vision test run uses is nearly full (CHE-393).
#
# Why: on 2026-12-12 the mini's data volume reached 98% full (12 GiB free of 460). macOS's cache
# purge (the `deleted` daemon) then ran at its highest urgency and kept deleting caches, the Neural
# Engine's compiled text-recognition models among them, so every Vision client recompiled them and
# Vision degraded for every user on the machine. Reads came back short with no error (7 of 12 slow
# tests failed, and mask left four token rows unpainted), then failed with CRImageReaderError. The
# test steps reported 171 scattered failures that named nothing about the disk. This check names it
# before the step starts. CheapshotCoreTests/VisionWarmUp.swift saw the same purge on 2026-12-08
# with the disk 97% full.
#
# scripts/vision-lock.sh runs it whenever CHEAPSHOT_VISION_LOCK names a lock (the self-hosted Mac
# runners and local runs that share their lock), before waiting for the lock and again once it is
# held. GitHub's hosted runners set no lock and are not checked: their disks are sized by GitHub.
#
# Usage: scripts/check-vision-disk.sh [dir]   (default: the current directory)
# CHEAPSHOT_VISION_MIN_FREE_GIB: the floor in whole GiB (up to six digits), default 20; 0 turns the check off.
# Exit 0 when the volume holding dir has at least the floor free, 74 when it has less (the
# message names both numbers), 2 on a bad floor, 1 when df gives no reading.
floor="${CHEAPSHOT_VISION_MIN_FREE_GIB:-20}"
# Six digits at most: a longer number overflows the shell's test, which would turn the check off.
case $floor in ''|*[!0-9]*|???????*) echo "check-vision-disk: CHEAPSHOT_VISION_MIN_FREE_GIB must be whole GiB, got '$floor'" >&2; exit 2 ;; esac
[ "$floor" -gt 0 ] || exit 0
dir="${1:-.}"
# -P: one POSIX line per volume, so column 4 is the free space in 1024-byte blocks on macOS and Linux.
kb=$(df -Pk -- "$dir" 2>/dev/null | awk 'NR == 2 { print $4 }')
case $kb in ''|*[!0-9]*) echo "check-vision-disk: df gave no free-space reading for $dir" >&2; exit 1 ;; esac
gib=$((kb / 1048576))
if [ "$gib" -lt "$floor" ]; then
  echo "check-vision-disk: FAIL: $gib GiB free on the volume holding $dir, under the $floor GiB floor." >&2
  echo "check-vision-disk: macOS purges caches on a nearly full disk, Vision's compiled models with them, and Vision then returns short reads or CRImageReaderError (CHE-393). Free disk space, then rerun; the Vision tests did not run." >&2
  exit 74
fi
echo "check-vision-disk: $gib GiB free, floor $floor GiB" >&2
