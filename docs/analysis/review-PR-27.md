# PR #27 review: CS-18 masked copies are 0600, refuse an unsafe default folder, sweep old copies

Squash commit `c55b48ea` (PR #27, "CS-18: mask writes its copy 0600 (default folder and --out),
refuses a default folder that is a symlink, foreign-owned or not 0700, and each run without --out
deletes copies there older than 1 hour. Help text and CHANGELOG updated."). Citations marked
"current" are at the current tree at cb45f325.

## Summary

The PR changes three things in `Sources/CheapshotCLI/Runner.swift`: mask now writes its copy
with `writePrivateFile` (mode 0600, O_EXCL, O_NOFOLLOW; allow already did) instead of a plain
`Data.write`, the default masked-copy folder goes through `ensurePrivateDir` (plain directory,
owned by this user, mode 0700, now with the fix command in the error), and each mask run without
`--out` sweeps regular files in that folder older than 1 hour before writing the new copy. `--out`
is never swept and its folder is never mode-checked, by design: the caller owns it. Tests in
`Tests/CheapshotCLITests/MaskTests.swift` (commit lines 209-359, current 309-450) cover the
0600 modes, the sweep's regular/old-file-only rule and target-safety, the default-folder-only
sweep (an explicit `--out` folder is left alone), the planted-symlink refusal and the loose-folder
refusal with the fix command.

## Correctness risks

1. TOCTOU between the sweep's check and its unlink (commit c55b48ea Runner.swift ~line 273-281,
   current Sources/CheapshotCLI/Runner.swift:416-428). `sweepStale` lists entries, lstat-checks
   each one (typeRegular, older than the cutoff) and then calls `unlink(p)`. If the entry is
   swapped after the lstat: a directory cannot be deleted (unlink fails), but a symlink swapped
   in can be: `unlink` removes the symlink itself, not the target. So the sweep can delete a
   symlink the sweep never wrote (the comment at Runner.swift:424-425 already says a swapped
   symlink is removed, not followed). Same-user $TMPDIR (or the shared `/tmp/cheapshot-masked`
   when `TMPDIR` is unset, scratchURL at Runner.swift:483-485) is the only exposure, so this is
   a low-severity race, not a security boundary break. The unlink-vs-removeItem choice is
   otherwise the right call.

2. TOCTOU between `ensurePrivateDir` and the sweep it guards (commit c55b48ea Runner.swift
   ~line 239-261, current Runner.swift:374-399). The ownership/mode check passes, then the
   sweep and a later write go through the same path. Only the same user can swap the folder
   between the check and the sweep (no other user can: the folder is 0700 and theirs, and /tmp
   is sticky), for example a concurrent run of their own. The
   structural fix is refusing to sweep or write if the folder's identity (lstat, st_dev/st_ino)
   changes after the check, or carrying the checked directory through as an fd. The PR cannot
   solve this with lstat alone; noted as residual, not as a blocker.

3. chmod follows a symlink on the create path (commit c55b48ea Runner.swift ~line 248,
   current Runner.swift:383). When the folder was just mkdir'd, the code lstat's it and,
   only if it is a directory owned by this user, calls `chmod(dir.path, 0o700)` and rewrites
   the in-memory `st_mode` as if the chmod had happened. Between the lstat and the chmod, a
   same-user swap could turn the path into a symlink (to another folder), and chmod follows
   symlinks, so the target folder would be chmod'd to 0700 instead of the planted folder. Again
   low severity in the same-user model; the fix is chmod'ing through the directory fd or using
   fchmodat with AT_SYMLINK_NOFOLLOW.

4. Stale copies are deleted before the new copy is written (commit c55b48ea Runner.swift
   ~lines 376-381, current Runner.swift:519-525). Anything between the sweep and the successful
   `writePrivateFile` that fails (e.g. the allow entry, which removes the new copy and reports
   a failure) leaves the folder with fewer files than the last successful run left. The 1-hour
   age means only copies whose 5-minute allow entries have expired are removed, so no live
   entry is stranded, but the side effect is unconditional: a mask that fails late still deletes
   1-hour-old copies. Low severity; noting so a future change does not treat the sweep as a
   transaction.

5. `--out` folders are never checked (commit c55b48ea Runner.swift ~line 386-397, current
   Runner.swift:529-532). Only the masked-copy folder is owned/mode-checked; an explicit `--out`
   folder keeps whatever mode it already has (only the leaf is created 0700 when it does not
   exist) and is never swept. The file is still written 0600 regardless (writePrivateFile,
   current Runner.swift:403-412), so the copy itself stays private, and the asymmetry is
   documented and tested, but a loose or foreign-owned `--out` folder is left as the caller
   left it and errors at open time. Acceptable by design; worth keeping as a deliberate trade.

6. Sweep uses `attributesOfItem` modification date (current Runner.swift:423). A copy landing
   exactly at the 1-hour boundary may or may not be swept, which is fine for a stale-copy
   cleanup with no correctness edge at the cutoff. Very low severity.

## Test gaps

1. No test states the relationship between the sweep age and the allow window. The allow entry
   lives 5 minutes (`allowSeconds`, Runner.swift:316; `maskSweepAge`, Runner.swift:479); the
   sweep deletes copies older than 3600 s. The test for the sweep uses an explicit
   `olderThan: 3600` (commit c55b48ea MaskTests ~line 258, current MaskTests.swift:347).
   ScratchPathTests.swift:59-60 pins both values, so a change to either already fails; only the
   relationship (`maskSweepAge` well above `allowSeconds`) is unstated.

2. No test pins an existing `--out` folder with a loose mode (leaf exists, owned by the user).
   `MaskTests.swift:311-314` writes `--out` into the existing test temp folder, which is never
   mode-checked, so the path runs, but no test asserts the loose-mode case explicitly, so a
   future refactor of `ensurePrivateDir` could start refusing it unnoticed.

## Follow-ups

1. Optionally state the sweep-age relationship in a comment or a small assertion next to
   ScratchPathTests.swift:59-60 (both constants are already pinned; current Runner.swift:479).
2. In the sweep, prefer the fd-based variant of the check-and-delete: `lstat`, `unlink` through
   the fd from an `openat` on the folder (or `rename` the entry aside then `unlink`) so a
   swapped symlink is not deleted. Not a blocker; the same-user exposure is low.
3. `ensurePrivateDir`'s create path: chmod the folder through the fd it opened, not through the
   path, to close the symlink-following chmod in risk 3.
4. Consider running the sweep only on success, or accepting and documenting that a failed mask
   still deletes stale copies (current Runner.swift:519-525, commit c55b48ea ~lines 376-381).
5. Keep the `--out` asymmetry (no mode check, no sweep) documented in the help text; the help
   text already says the copy is 0600 and does not claim the `--out` folder is checked.

## Verdict

sound with follow-ups. The PR closes the two realistic holes in the masked-copy path (mode 0600
everywhere, a refused default folder, a stale sweep with no delete-of-target cases), and the sweep
refuses the planted-symlink case and never follows symlinks for its targets. The residuals are a
documented TOCTOU race in the sweep and the `ensurePrivateDir`-to-sweep window; none of these is a
security boundary in its same-user, single-process threat model. Do not block the merge.
