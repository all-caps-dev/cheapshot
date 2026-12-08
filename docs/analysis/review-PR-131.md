# Review: PR #131 tests pin Ledger and TSV migration behavior

Advisory review of merged PR #131, squash commit `9736bba`. The commit adds 280 lines of tests in three files and changes no production code. **Pinned commit: every line number in this doc is from `2f0e9d3` (#150), the main this review was written against**; check them with `git show 2f0e9d3:<path>`. Short names used below: `LedgerMigration.swift` and `Ledger.swift` are under `Sources/CheapshotPortable/Ledger/`, `Runner.swift` is `Sources/CheapshotCLI/Runner.swift`, and every test file is under `Tests/CheapshotPortableTests/`. At that commit the three test files are unchanged from `9736bba`, `LedgerMigration.swift` is unchanged too, and `Ledger.swift` already has the `via` field from #128 (it and `Runner.swift` changed between the two commits; `git show --stat 9736bba` lists only the three test files). Two later PRs rewrote `LedgerMigration.swift` and close several items below: see "Status since 2f0e9d3". The classes hold 17 tests (6, 8 and 3). It is a static read: no build or test was run for it.

## Summary

The commit adds three test classes:

- `Tests/CheapshotPortableTests/LedgerEdgeCaseTests.swift` pins tolerant ledger reads: undecodable and empty lines are dropped (`LedgerEdgeCaseTests.swift:21-32`), an empty `CHEAPSHOT_HOME` falls back to Application Support (`:34-37`), `pad` never truncates (`:39-43`), the by-mode tie-break is the mode name (`:45-65`), and an unparseable timestamp counts in the all-time summary but not in a day window (`:67-79`).
- `Tests/CheapshotPortableTests/LedgerEntryCodingTests.swift` pins the on-disk JSON: sorted key order and the derived `saved` value (`LedgerEntryCodingTests.swift:10-38`), a stored `saved` kept on decode (`:40-46`), a missing `saved` throwing (`:48-51`), the passthrough reason list (`:53-55`), the passthrough entry shape (`:57-67`), the passthrough line encoding (`:72-83`), and the timestamp helpers (`:85-99`).
- `Tests/CheapshotPortableTests/LedgerMigrationOrderTests.swift` pins the v0.4.x TSV import: file-name order rather than timestamp order (`LedgerMigrationOrderTests.swift:34-47` and `:56-75`), non-`.tsv` files and bad lines skipped (`:34-47`), `saved` recomputed and clamped (`:46`, `:74`), and the marker's location, contents and no-op effect (`:77-99`).

Focus question 1, temporary files only: yes.

- Each class builds its root as `NSTemporaryDirectory()` plus a UUID suffix and removes it in `tearDownWithError`: `LedgerEdgeCaseTests.swift:10-14` and `LedgerMigrationOrderTests.swift:15-18`, `:30`. `LedgerEntryCodingTests` uses no filesystem at all; its encoder and decoder work in memory (`LedgerEntryCodingTests.swift:13`, `:36`, `:74`).
- Every ledger is constructed with `Ledger(at:)` pointed under that temp root: `LedgerEdgeCaseTests.swift:22`, `:46`, `:58`, `:68`; `LedgerMigrationOrderTests.swift:32`. Every `migrate` call passes a directory under the same root (`LedgerMigrationOrderTests.swift:36`, `:68`, `:79`, `:97`). No test builds the default location, so nothing touches `~/Library/Application Support/cheapshot`.
- The only home-shaped assertion is a pure return value from `resolveURL` with home `"/h"` (`LedgerEdgeCaseTests.swift:34-37`); `resolveURL` only builds a URL and touches no file (`Ledger.swift:155-162`).
- The marker is asserted beside the ledger under the temp root and absent from the TSV directory (`LedgerMigrationOrderTests.swift:82-85`). The atomic writes used for fixtures land in the same temp directory.

Focus question 2, unpinned migration orders:

- Case sensitivity: the suffix filter is `hasSuffix(".tsv")` (`LedgerMigration.swift:18`), so `A.TSV` is skipped, and Swift's `sorted()` puts uppercase names before lowercase. The fixtures use lowercase single letters only (`LedgerMigrationOrderTests.swift:21-24`, `:63-65`).
- Numeric names: lexicographic sort puts `10.tsv` before `9.tsv` (`LedgerMigration.swift:18`). The fixtures use single-letter names (`LedgerMigrationOrderTests.swift:63-65`).
- Within-file order: both multi-line fixtures hold one valid and one invalid line (`LedgerMigrationOrderTests.swift:23` and `:59`). No test has two valid lines out of timestamp order in one file, so "append in body order, not sorted by timestamp" (`LedgerMigration.swift:22-25`) is unpinned.
- Marker scope: the marker gate checks existence only (`LedgerMigration.swift:17`); `from` is written (`:32`) but never read. The no-op test re-runs the same directory (`LedgerMigrationOrderTests.swift:94-98`), so a marker recorded for a different directory suppressing a later import is unpinned.
- Marker integrity: an empty or truncated `migrated-tsv.json` still suppresses import because existence is the only check (`LedgerMigration.swift:17`).

## Correctness risks

1. Silent loss of undecodable lines is pinned without a counter. `entries()` drops any line that fails to decode (`Ledger.swift:201`), and `LedgerEdgeCaseTests.swift:21-32` blesses that drop. A future `CodingKeys` change that makes a required field unreadable would silently remove those runs from every total, with no visible error. Low severity, but the test cannot distinguish "line dropped" from "line was never written".
2. A stored `saved` value is trusted and summed. Decoding is the synthesized `Codable` init over the keys at `Ledger.swift:42-48`, which bypasses the clamp in the memberwise initialiser (`Ledger.swift:55`), so `saved` comes straight from disk, and the summary sums it (`Ledger.swift:219`). `LedgerEntryCodingTests.swift:40-46` pins that a stored 99 is kept even though the tokens imply 90. A hand-edited or corrupted negative value would silently reduce totals; the pin covers only 99.
3. The migration is not atomic. It appends one entry per TSV line (`LedgerMigration.swift:20-25`) and writes the marker only after the whole loop (`:31-35`). If an append throws partway through, the earlier entries stay on disk and no marker is written, so the next `--migrate` appends them again and duplicates runs. No test exercises a mid-import failure; the no-op test only covers a complete run (`LedgerMigrationOrderTests.swift:94-98`). This is the highest-risk unpinned behaviour in the commit.
4. The marker gates by existence only, not by source directory. `migrate` returns 0 whenever the marker exists (`LedgerMigration.swift:17`), and the recorded `from` (`:32`) is never compared. A marker written by an import from directory A suppresses an import from directory B. The CLI always uses `defaultTSVDirectory` (`Runner.swift:222-229`), so this is a library-API risk rather than a CLI one, but it is unpinned.
5. A directory entry named `*.tsv` aborts the migration. The filter accepts any entry with that suffix (`LedgerMigration.swift:18`), and `readUTF8KeepingBOM` throws when `Data(contentsOf:)` cannot read the entry, as for a directory (`:44`), and for any file that is not valid UTF-8 (`:45-46`). The `try` at `:21` propagates either error out of `migrate`. One bad entry stops the whole import; no test covers it.

## Test gaps

1. Case and numeric file order. No fixture contains an uppercase name or a multi-digit name (`LedgerMigrationOrderTests.swift:21-24`, `:63-65`), so neither the case-sensitive suffix filter nor the scalar sort in `LedgerMigration.swift:18` is pinned.
2. Within-file line order. `LedgerMigrationOrderTests.swift:23` and `:59` each have one valid line and one bad line. A file whose second valid line has an earlier timestamp than its first is untested, so `LedgerMigration.swift:22-25` appending in body order is unpinned.
3. Marker from a different directory. `LedgerMigrationOrderTests.swift:94-98` re-runs the same directory. The cross-directory no-op implied by `LedgerMigration.swift:17` and `:32` is untested.
4. Corrupt marker. No test writes an empty or truncated `migrated-tsv.json`; `LedgerMigration.swift:17` treats mere existence as "already migrated".
5. Negative stored `saved` on decode. `LedgerEntryCodingTests.swift:40-46` pins 99 only. A negative or oversized stored value is accepted by `Ledger.swift:42-48` and summed by `:219`, untested.
6. Timestamp parse leniency. `LedgerEntryCodingTests.swift:89-92` pins `"garbage"` and a date-only string as nil. Trailing text such as `2026-01-01T00:00:00Zjunk` and an explicit offset such as `2026-01-01T00:00:00+05:00` are unpinned. The parser is a `DateFormatter` with format `yyyy-MM-dd'T'HH:mm:ss'Z'` in UTC and `en_US_POSIX` (`Ledger.swift:68-74`); a one-off local run of that formatter on macOS returned nil for both, but no test holds it there.
7. Unknown passthrough reason. Only the reason list is pinned (`LedgerEntryCodingTests.swift:53-55`). A line carrying a reason outside the list decodes without validation and is still treated as a passthrough by `Ledger.swift:66`.
8. Unreadable `.tsv` entries during migrate. `LedgerMigrationTests.swift:110-114` checks `readUTF8KeepingBOM` directly, not the `migrate` loop. Invalid UTF-8 or a directory named `x.tsv` aborting the whole import (`LedgerMigration.swift:18`, `:44-46`) is unpinned.

## Follow-ups

1. Add case and numeric order cases to `LedgerMigrationOrderTests`: `B.tsv` against `a.tsv`, and `10.tsv` against `2.tsv`. If case-insensitive import is wanted, that is a source change on its own card, not a test change.
2. Pin within-file order with a fixture whose second valid line carries an earlier timestamp, and pin the cross-directory marker no-op.
3. Pin a corrupt marker, a negative stored `saved`, a timestamp with trailing text, a timestamp with an explicit offset, and an unknown passthrough reason on decode.
4. Source card: make `migrate` atomic or dedupe on rerun after a partial failure (risk 3). The test commit cannot fix this.
5. Source card: skip unreadable `.tsv` entries instead of aborting the whole import (risk 5), or add a test that pins the abort deliberately.
6. Source card: compare the marker's `from` with the requested directory, or document that one marker locks every directory (risk 4).
7. No production-code action for risks 1 and 2: both are intended pins and are already documented in the test comments. The negative stored `saved` test is tracked in follow-up 3.

## Status since 2f0e9d3

Two source PRs after the pinned commit change the migration this review describes. Checked against main at `81e0e64` (#235); this branch changes only this doc. Paths below are relative to `Sources/CheapshotPortable/Ledger/` and `Tests/CheapshotPortableTests/` at that commit:

- CHE-246 (#158, `abbf7e0`): `migrate` decodes and parses every file before the first write (`abbf7e0:…/LedgerMigration.swift:28-35`, ahead of the append at `:36`), so a decode failure leaves nothing imported. CHE-332 (#171, `7b9b980`) then moved the body into `migrateReport` (`migrate` now returns `migrateReport(...).imported`, `LedgerMigration.swift:35-36`), appends in one `append(contentsOf:)` (`:98`), and skips rows the ledger already holds on a rerun. This closes risk 3 and follow-up 4; `LedgerMigrationResumeTests` pins it (`testMarkerWriteThatFailsLeavesNoDuplicateOnTheRerun`, `testPartialImportIsFinishedNotRepeated`, `testShortWriteIsResumedWithoutRepeats`) (`LedgerMigrationResumeTests.swift:29`, `:53`, `:76`), and `LedgerMigrationAtomicTests.swift:23` pins the decode failure.
- CHE-332 (#171): the marker lists every imported directory and `isMigrated(from:)` (`LedgerMigration.swift:16`) compares the requested directory with it; `migrateReport` gates on it (`:53`) and the CLI uses the same check (`Sources/CheapshotCLI/Runner.swift:262`). This closes risk 4, test gap 3 and follow-up 6, and supersedes the cross-directory half of follow-up 2 (`testMarkerFromAnotherDirectoryDoesNotBlockAnImport`, `LedgerMigrationResumeTests.swift:156`). An unreadable marker still blocks every directory on purpose, now pinned by `testUnreadableMarkerStillBlocks` (`LedgerMigrationResumeTests.swift:182`), which closes test gap 4 and the corrupt-marker part of follow-up 3.
- CHE-332 (#171): directories named `*.tsv` are skipped (`testADirectoryNamedTSVIsSkipped`, `LedgerMigrationResumeTests.swift:126`). Invalid UTF-8 and a dangling `.tsv` symlink still throw, deliberately, with nothing written and no marker (`testUTF16FileLeavesNothingImportedAndARerunAfterTheFixDoesNotDuplicate`, `LedgerMigrationAtomicTests.swift:23`; `testDanglingTSVSymlinkThrowsAndWritesNoMarker`, `LedgerMigrationResumeTests.swift:134`). This closes risk 5, test gap 8 and follow-up 5: making those entries skip would bring back the lock-out CHE-332 avoided.

Still open at `81e0e64`: test gaps 1, 2, 5, 6 and 7, follow-up 1, the within-file half of follow-up 2, and the non-marker parts of follow-up 3.

## Verdict

sound with follow-ups

No production code changed (`git show --stat 9736bba`). On a static read, with no build or test run, every pin matches the source at `2f0e9d3`, no existing expected output was edited, and the tests write only under unique temporary directories that they remove. The redaction and masking paths are untouched. The gaps are edge cases in the migration order and failure handling, not false pins; the failure-handling ones have since been fixed (see "Status since 2f0e9d3").
