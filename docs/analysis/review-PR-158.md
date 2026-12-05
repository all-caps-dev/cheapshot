# Advisory review: PR #158, ledger --migrate atomicity (CHE-246)

Reviewed commit: `abbf7e0c51ca550fa64994886f315761d049e0ca`, "ledger: a failed --migrate no longer double-imports on the rerun (CHE-246) (#158)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at `566127e3` (origin/main). `git log abbf7e0c..HEAD` shows no later change to `Sources/CheapshotPortable/Ledger/LedgerMigration.swift` or `Tests/CheapshotPortableTests/LedgerMigrationAtomicTests.swift`, so the line numbers below hold at both commits. `Sources/CheapshotPortable/Ledger/Ledger.swift` is also unchanged since the commit. `Sources/CheapshotCLI/Runner.swift` moved after it (CHE-65 and CHE-229), so its citations are to `566127e3` only (`:256` and `:260` were `:227` and `:231` at `abbf7e0c`). The builder's pass was a static read. The morning review compiled `Ledger.swift` and `LedgerMigration.swift` from `e6b98f94` into a throwaway harness and ran synthetic TSV folders through `migrate` (never the real ledger); the risks and gaps marked "measured" below come from that run.

## Summary

The commit moves the TSV import from decode-and-append-per-file to decode-and-parse-everything-first: `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:28-35` builds an `[LedgerEntry]`, `:36` appends it, and `:41-45` writes the once-only marker. It adds `Tests/CheapshotPortableTests/LedgerMigrationAtomicTests.swift`, one test that writes a UTF-16LE file (with an `FF FE` BOM) after a valid UTF-8 file, asserts the migrate throws with zero entries and no marker, rewrites the bad file as UTF-8, then asserts three entries import once and a rerun imports nothing.

The bug it fixes is real: before the commit, `readUTF8KeepingBOM` throws on a non-UTF-8 file (`LedgerMigration.swift:53-58`), and because the append sat inside the decode loop, the files decoded before the bad one were already in `ledger.jsonl`, while the throw skipped the marker write. The rerun then imported those rows again. The new order removes that class of double import for decode and parse failures.

It does not make the whole migrate atomic. The append loop at `:36` is still one entry at a time, and the marker is still written after it (`:41-45`), so an append failure, a process interruption, a marker write failure, or two concurrent runs can still leave rows with no marker and duplicate them on the rerun. The code comment at `:25-27` says this and points at CHE-332.

## Correctness risks

1. **A failed append still double-imports on the rerun.** `LedgerMigration.swift:36` appends entry by entry. If `append` throws at entry k (disk full, permission, a short write at `Sources/CheapshotPortable/Ledger/Ledger.swift:192-193`), entries 0 through k-1 are already in `ledger.jsonl` and the marker write at `LedgerMigration.swift:41-45` never runs. The rerun passes the marker guard at `:17` and appends every entry again, so the prefix is duplicated (measured: a ledger holding 3 migrated rows with no marker held 6 after the rerun). The full set is re-appended, so a clean failure loses no row; a short write is not clean, because it leaves a partial line behind (risk 9). The comment at `:25-27` names this as CHE-332.

2. **An interrupted migrate has the same shape as a failed append.** A kill, power loss or Ctrl-C between appends leaves a prefix in `ledger.jsonl` with no marker, and the rerun duplicates it. The window runs from the first append at `LedgerMigration.swift:36` to the marker write at `:44`. The comment at `:25-27` mentions "an append that fails part way" but not an interruption; they are the same failure class. An interruption during the marker write leaves a truncated marker, and the existence-only guard at `:17` then blocks later migrates (measured: an empty `migrated-tsv.json` makes `migrate` return 0), but every row was already appended before `:41`, so that case cannot hide rows.

3. **A marker write failure after every append double-imports every row.** The JSON write at `LedgerMigration.swift:44` can throw after the append loop has succeeded. The `createDirectory` at `:43` is close to a no-op by then: the marker sits beside the ledger (`:10`) and every `append` already created that folder (`Ledger.swift:167`). The ledger then holds all rows and no marker, and the rerun imports all of them again. The write at `:44` is not atomic (no `.atomic` option), but because it happens last, a truncated marker cannot hide rows.

4. **Two concurrent `--migrate` runs double-import every row.** The guard at `LedgerMigration.swift:17` is a check-then-act with no lock; a grep of `Sources/CheapshotPortable/Ledger/` finds no `flock`, `NSLock` or `O_EXCL` use. Two processes can both see no marker, both decode the same files and both append every entry. The CLI repeats the same check at `Sources/CheapshotCLI/Runner.swift:256` before calling `:260`, which does not narrow the race. The runs are user-initiated, so this is unlikely, but the duplicates persist.

5. **The fix changes what a failed run leaves behind, in the safe direction but not without a visible difference.** Decoding before the first append (`LedgerMigration.swift:28-35`) means a decode failure imports nothing, where main imported the prefix of earlier files. That is the intended all-or-nothing behaviour for this class, and no row is permanently lost because the TSVs stay in place (`:12-14`). A summary run between the failure and the fix now shows zero migrated rows, where the old code showed the prefix (measured: a UTF-16LE file between two good files throws with 0 entries, no `ledger.jsonl` and no marker; after the rewrite all 4 rows import once). The CLI's "run --migrate again after restoring them" hint at `Runner.swift:262-265` prints only when `migrate` returns 0; a throw goes to the catch at `Runner.swift:301`, which prints the error and exits 1 with no hint that nothing was imported or that a rerun is safe. The behaviour is acceptable, but a user should not read the bare error as a partial import.

6. **A directory whose name ends in `.tsv` wedges `--migrate`.** The filter at `LedgerMigration.swift:18` matches any directory entry with that suffix, and `readUTF8KeepingBOM` at `:30, :53-58` then throws on it. The new order makes this fail closed before any append, which is safer than main's partial import, but a folder named `2026.tsv` makes every `--migrate` throw until it is renamed (measured: two runs both threw, with 0 entries and no marker). The filter is pre-existing; the failure mode is now clean rather than partial.

7. **Malformed lines are still dropped silently.** The guard at `LedgerMigration.swift:32` skips a line with fewer than seven columns or a non-integer numeric field. That is unchanged from main, and once the marker is written the skip is permanent. This is a scope note, not a regression from this commit.

8. **Duplicates already written by the old bug are not repaired.** `migrate` appends every parsed entry and never reads the ledger's existing rows first (`LedgerMigration.swift:36`). A user who hit the bug before this fix and later completed a migrate keeps the duplicated rows. This commit prevents new duplicates from the decode class; it does not clean up old ones.

9. **A short or torn append can hide a row, and lose one when it hits the first entry.** `append` writes one line per `write` and throws on a short write (`Ledger.swift:192-193`), leaving the partial line, with no newline, at the end of `ledger.jsonl`. The rerun's first append is glued onto it, and `entries()` silently drops the merged line (`Ledger.swift:201`, `compactMap` with `try?`). When the cut was at entry k > 0, the dropped line is a duplicate of entry 0, so nothing is lost. When the cut was at the first entry, entry 0 has no complete copy and is lost for good (measured: a torn half line, then a migrate of 3 rows, left 2 readable entries and a marker). The same gluing hits the first migrated row if any earlier `append` left a torn tail. A disk-full short write is the realistic cause; a kill between `write` calls does not tear a line.

## Test gaps

1. **No test for an append failure part way through the loop.** The new test covers only a decode failure (`Tests/CheapshotPortableTests/LedgerMigrationAtomicTests.swift:32-35`). `Ledger.append` is a concrete method on a struct (`Ledger.swift:166`) with no injection seam, so a failure on the second append is not simulated anywhere. Risks 1 and 2 are therefore unproven by tests.

2. **No test for a marker write failure after successful appends.** The marker path is derived from the ledger URL (`LedgerMigration.swift:10`), so pointing the marker at an unwritable location also affects `append`, which makes the case awkward to stage without a seam. Risk 3 is untested.

3. **No test for two concurrent migrates.** `Tests/CheapshotPortableTests/LedgerTests.swift:36-38` proves concurrent appends do not interleave, but nothing runs two migrates on one path. Risk 4 is untested.

4. **No test for a middle file failing.** The new fixture's bad file is named `20260909.tsv` and sorts after the good `20260908.tsv` (`LedgerMigrationAtomicTests.swift:24, :29`), so it proves "a later file fails" but not "a file between two good ones fails". A three-file fixture with the bad file in the middle would pin the all-or-nothing claim across both sides of the failure.

5. **No test for an unreadable file.** A file that fails on permissions reaches the same throw at `LedgerMigration.swift:30`, but only the decode path is tested.

6. **The new test's doc comment overstates the guarantee.** `LedgerMigrationAtomicTests.swift:4-7` says "the import is all or nothing". That holds for decode and parse failures only; append and marker failures still leave a prefix. Either narrow the comment to decoding or widen the test once a seam exists.

7. **The failed-run test does not assert that `ledger.jsonl` was never created.** It asserts zero entries at `LedgerMigrationAtomicTests.swift:33`, which `entries()` returns for an absent file (`Ledger.swift:198`). Because `append` creates the parent directory (`Ledger.swift:167`) only when it is reached, and the throw is before `LedgerMigration.swift:36`, no file should exist. An explicit `fileExists` assertion would make that visible.

## Follow-ups

1. **Close CHE-332 with an idempotent or locked migrate.** The simplest shape is an exclusive lock around the whole migrate plus a marker that records which files were imported (name, size and modification time, or a per-file marker), so a rerun skips files already recorded instead of re-appending everything. A marker written before the appends would lose rows on an append failure, so the marker must still come after, with the lock and the per-file record providing the idempotency. The current marker stores only a count (`LedgerMigration.swift:42`), which a rerun cannot use to tell a partial import from a complete one.

2. **Decide whether to repair existing duplicates.** A one-time dedupe on the exact JSON line would collapse rows the old bug doubled, and would also collapse two genuinely identical runs. That is a history change, so it should be an explicit choice, not a silent rewrite.

3. **Narrow or widen the test's doc comment.** See test gap 6. The comment should describe the decode case it actually proves.

4. **Skip non-regular files in the directory filter.** A directory named `x.tsv` should not wedge `--migrate`; checking `isDirectory` at `LedgerMigration.swift:18` would do it.

5. **Write the marker atomically.** `JSONSerialization.data(...).write(to:)` at `LedgerMigration.swift:44` can leave a truncated file on a crash. The guard only checks existence, so the content does not matter today, but an atomic write makes the recorded count trustworthy for any future reader.

6. **Add the missing tests once an append or marker seam exists.** Risks 1 through 4 and 9 are the ones worth pinning first.

7. **Make a torn tail harmless.** Before its first write, `append` (or `migrate`) could check that `ledger.jsonl` ends in a newline and add one if not, so a partial line from a short write stays on its own and costs only itself (risk 9).

8. **Add a CHANGELOG entry.** The commit changes what a failed `--migrate` leaves behind but touches no `CHANGELOG.md` line; the file names neither CHE-246 nor CHE-332.

## Verdict

sound with follow-ups.

The reported bug, a decode failure that left earlier files' rows in the ledger and then duplicated them on the rerun, is fixed, and the new test genuinely writes UTF-16LE bytes and proves that nothing is imported, no marker is written, and the rerun after the fix imports exactly three rows once. The change only moves work earlier and adds no new way to lose rows. The remaining double-import class (append failure, interruption, marker failure, concurrent run) is real, is documented in the code at `LedgerMigration.swift:25-27`, and is tracked as CHE-332; the PR title's "a failed --migrate" is therefore broader than what the code fixes, and the code comment is the accurate scope. One narrow row-loss path remains outside CHE-332's wording: a short write on the first append, then a rerun (risk 9). The follow-ups are the lock and per-file marker for CHE-332, a newline guard for a torn tail, the dedupe decision, a CHANGELOG entry, and the missing append and marker tests.
