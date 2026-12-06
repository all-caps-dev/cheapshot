# Test gaps: Ledger and LedgerMigration

Read-only analysis of `Sources/CheapshotPortable/Ledger/Ledger.swift` and
`Sources/CheapshotPortable/Ledger/LedgerMigration.swift` at main 6f0ac742. Coverage was matched
by reading the sources and grepping `Tests/CheapshotPortableTests` and `Tests/CheapshotCLITests`.
No source or test file was changed and no test was run. Scope: built on main 6f0ac742 and
checked by the review against the current tree origin/main 6f0ac742 (no reviewed commit; the
branch adds only this doc).

## Summary

The Ledger and LedgerMigration surface is unusually well covered for a portable module: 34 of
its 36 public declarations have at least one reaching test, including every summary, table and
migration path, the Windows path-rule helpers (tested on macOS through an explicit platform
argument), and the TSV import resume and dedupe logic.

Two public declarations are never named by a test: `LedgerEntry.viaValues`
(`Sources/CheapshotPortable/Ledger/Ledger.swift:40`; its four values are exercised only through
`--via` parsing, gap 6) and `Ledger.Platform.current`
(`Ledger.swift:190`). Of the 15 throw sites, 6 are reached by a test and 9 are not (the
builder's counts; the review checked each gap below but did not recount these totals). The three
highest-risk gaps are all read/write failure paths on platform-neutral code:

1. `entries()` throwing on a ledger that is not valid UTF-8 (`Ledger.swift:361`).
2. `appendBytes` throwing when the POSIX open fails, for example when the ledger path is a
   directory (`Ledger.swift:352`).
3. `migrateReport` throwing when the TSV directory cannot be listed (`LedgerMigration.swift:57`).

Every gap below is ranked by the damage a silent regression could do, with the source line, the
grep that found no match, and a one-line test idea.

## Covered

Each row names a public declaration or a behaviour-bearing internal path, the source line, and a
test that reaches it. Tests are cited as `file:line`; the test names are in those files.

| Declaration or path | Source | Reaching test |
|---|---|---|
| `LedgerEntry` encode/decode, key names, sorted output | `Ledger.swift:6` | `LedgerEntryCodingTests.swift:10`, `:40`, `:72` |
| `LedgerEntry.init` clamps `saved` at 0 | `Ledger.swift:55` | `LedgerTests.swift:138`, `LedgerMigrationOrderTests.swift:56` |
| `LedgerEntry.init` drops empty `session`/`via` | `Ledger.swift:57` | `LedgerTests.swift:211`, `:222`, `:365`, `:378` |
| `LedgerEntry.passthroughReasons` | `Ledger.swift:37` | `LedgerEntryCodingTests.swift:53` |
| `LedgerEntry.passthrough(reason:ts:)` | `Ledger.swift:62` | `LedgerEntryCodingTests.swift:57`, `:72` |
| `LedgerEntry.now()` | `Ledger.swift:76` | `LedgerEntryCodingTests.swift:95` |
| `LedgerEntry.date` timestamp parse | `Ledger.swift:77` | `LedgerEntryCodingTests.swift:85` |
| `LedgerSummary` fields and `init` | `Ledger.swift:80` | `LedgerTests.swift:322`, `:388`; `LedgerViaTests.swift:151`, `:185` |
| `LedgerModeSummary` and its real split | `Ledger.swift:117` | `LedgerTests.swift:165`, `:197`; `LedgerEdgeCaseTests.swift:45`, `:57` |
| `LedgerSessionSummary`, `label` | `Ledger.swift:141` | `LedgerTests.swift:235`, `:267`, `:277`, `:293` |
| `LedgerError.description` | `Ledger.swift:163` | `LedgerTests.swift:56` |
| `Ledger.fileName`, `init(at:)` | `Ledger.swift:171` | `LedgerTests.swift:129` |
| `Ledger.resolveURL` | `Ledger.swift:178` | `LedgerTests.swift:12`, `:17`; `LedgerEdgeCaseTests.swift:34` |
| `Ledger.Platform` cases used as arguments | `Ledger.swift:188` | `LedgerTests.swift:25`, `:32`, `:39`, `:47` |
| `Ledger.location` macOS rule | `Ledger.swift:209` | `LedgerTests.swift:25`, `:32`, `:39` |
| `Ledger.location` Windows rule and both errors | `Ledger.swift:220` | `LedgerTests.swift:35`, `:47`, `:55`, `:60` |
| `Ledger.windowsJoin` | `Ledger.swift:234` | `LedgerTests.swift:39`, `:47`, `:51` |
| `Ledger.windowsExtended` | `Ledger.swift:249` | `LedgerTests.swift:77`, `:96`, `:116` |
| `Ledger.windowsNormalized` | `Ledger.swift:261` | `LedgerTests.swift:77`, `:87` |
| `Ledger.append(_:)` | `Ledger.swift:288` | `LedgerTests.swift:129`, `:143` |
| `Ledger.append(contentsOf:)` | `Ledger.swift:304` | `LedgerMigrationResumeTests.swift:113`, `:121`, `:65` |
| `Ledger.lastByte` newline guard | `Ledger.swift:316` | `LedgerMigrationResumeTests.swift:65` |
| `Ledger.entries()` tolerant read | `Ledger.swift:359` | `LedgerEdgeCaseTests.swift:21`; `LedgerTests.swift:334` |
| `Ledger.entriesSkippingUndecodable` | `Ledger.swift:370` | `LedgerMigrationResumeTests.swift:93`, `:100` |
| `Ledger.entries(days:)` window filter | `Ledger.swift:378` | `LedgerEdgeCaseTests.swift:67` |
| `Ledger.summary(days:)` | `Ledger.swift:385` | `LedgerTests.swift:153`, `:316`, `:339`; `LedgerEdgeCaseTests.swift:67` |
| `Ledger.realSplit` | `Ledger.swift:412` | `LedgerTests.swift:388`; `LedgerViaTests.swift:252` |
| `Ledger.summaryByMode` | `Ledger.swift:421` | `LedgerTests.swift:165`, `:185`, `:193`; `LedgerEdgeCaseTests.swift:45`, `:57` |
| `Ledger.summaryBySession` | `Ledger.swift:442` | `LedgerTests.swift:235`, `:255`, `:267`, `:277` |
| `Ledger.pad` | `Ledger.swift:464` | `LedgerEdgeCaseTests.swift:39` |
| `Ledger.summaryTextByMode` | `Ledger.swift:469` | `LedgerTests.swift:197`, `:421` |
| `Ledger.displayLabel` control and separator escaping | `Ledger.swift:492` | `LedgerTests.swift:289`, `:303` |
| `Ledger.summaryTextBySession` | `Ledger.swift:501` | `LedgerTests.swift:293`, `:303`, `:421` |
| `Ledger.promptHookLine` | `Ledger.swift:523` | `LedgerTests.swift:402`, `:421` |
| `Ledger.summaryText` | `Ledger.swift:527` | `LedgerTests.swift:321`, `:353`; `LedgerViaTests.swift:212`, `:232` |
| `Ledger.defaultTSVDirectory` | `LedgerMigration.swift:5` | `LedgerMigrationTests.swift:130` |
| `Ledger.migrationMarker` | `LedgerMigration.swift:11` | `LedgerMigrationOrderTests.swift:81` |
| `Ledger.isMigrated` | `LedgerMigration.swift:16` | `LedgerMigrationResumeTests.swift:49`, `:156`, `:171`, `:182` |
| `markedSources` unreadable marker returns nil | `LedgerMigration.swift:23` | `LedgerMigrationResumeTests.swift:182` |
| `Ledger.migrate(fromTSVDirectory:)` | `LedgerMigration.swift:35` | `LedgerMigrationTests.swift:12`; `LedgerMigrateResumeCLITests.swift:25` |
| `Ledger.MigrationReport` and its `init` | `LedgerMigration.swift:43` | `LedgerMigrationResumeTests.swift:84`, `:99` |
| `Ledger.migrateReport` | `LedgerMigration.swift:50` | `LedgerMigrationResumeTests.swift:45`, `:83`, `:150`; `LedgerMigrateResumeCLITests.swift:25`, `:47`, `:63` |
| missing TSV directory returns an empty report | `LedgerMigration.swift:52` | `LedgerMigrationTests.swift:125` |
| already-migrated directory returns an empty report | `LedgerMigration.swift:53` | `LedgerMigrationTests.swift:25` |
| `readUTF8KeepingBOM` invalid UTF-8 throws | `LedgerMigration.swift:114` | `LedgerMigrationTests.swift:110`; `LedgerMigrationAtomicTests.swift:32` |
| empty parse result writes no marker | `LedgerMigration.swift:81` | `LedgerMigrationTests.swift:32` |
| marker write failure throws and leaves no marker | `LedgerMigration.swift:106` | `LedgerMigrationResumeTests.swift:29` |
| `tsvLines` BOM and line-end handling | `LedgerMigration.swift:132` | `LedgerMigrationTests.swift:88`, `:95`, `:103` |

## Not covered

Ranked by how much a silent regression could cost. Each item gives the source line, the grep
that found no match, and a one-line test idea.

### 1. `entries()` throwing on a ledger that is not valid UTF-8 is untested

`Sources/CheapshotPortable/Ledger/Ledger.swift:361` calls
`String(contentsOf: url, encoding: .utf8)`, which throws on a byte sequence that is not valid
UTF-8. No test asserts that throw.

- Grep that found no match: `grep -rn 'XCTAssertThrowsError(try .*entries()' Tests/CheapshotPortableTests Tests/CheapshotCLITests`
- Why it matters: `entries()` is the strict reader every summary and table uses. A regression that
  swapped it to a tolerant read would silently change totals instead of failing, and the
  `entries()` / `entriesSkippingUndecodable` split (documented at `Ledger.swift:366`) would drift.
- Test idea: write one valid line plus a `0xC3` fragment and assert `entries()` throws. The
  tolerant half is already pinned: `LedgerMigrationResumeTests.swift:93` reads the same kind of
  fragment through `entriesSkippingUndecodable()`, so add the strict assertion beside it.

### 2. `appendBytes` POSIX open failure is never reached

`Sources/CheapshotPortable/Ledger/Ledger.swift:352` throws
`LedgerError("cannot open ...: <errno>")` when `open(2)` fails. Every append test writes to a
writable file, so the failure branch never runs.

- Grep that found no match: `grep -rn 'cannot open' Tests/CheapshotPortableTests/Ledger*.swift`
- Why it matters: an unwritable or wrongly-typed ledger path is the common failure (ledger path is
  a directory, disk is read-only). Untested, a refactor could crash instead of throwing.
- Test idea: point `Ledger` at an existing directory and assert `append` throws a `LedgerError`
  whose message names the path.

### 3. `migrateReport` throwing when the TSV directory cannot be listed is untested

`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:57` calls `contentsOfDirectory`. A missing
directory returns an empty report (`LedgerMigration.swift:52`, tested), but an unreadable directory
throws and no test covers that.

- Grep: `grep -rn 'posixPermissions' Tests/CheapshotPortableTests/Ledger*.swift` shows only
  `LedgerMigrationResumeTests.swift:38`, `:39` and `:44`, which set the ledger's folder to `0o555` so the
  marker write fails; the TSV directory inside it stays listable, so no test makes it unreadable.
- Why it matters: a permission change on the old TSV ledger directory (`LedgerMigration.swift:6`) would surface as a raw
  Foundation error from `--migrate`; the CLI's error text for it is unpinned.
- Test idea: `chmod 000` the TSV directory, assert `migrate` throws and writes no marker.

### 4. The append inside `migrateReport` is never the thing that throws

`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:98` calls `append(contentsOf:)` inside the
import. `LedgerMigrationResumeTests.swift:29` throws at the marker write (`:106`), not at the
append, so the append-failure path is untested.

- Grep that found no match: `grep -rn 'XCTAssertThrowsError' Tests/CheapshotPortableTests/LedgerMigrationResumeTests.swift` shows only `:40` and `:141`, which fail at the marker and at the dangling symlink.
- Why it matters: if the ledger itself is unwritable, `migrate` must throw before writing a
  marker, or the next run locks the directory out.
- Test idea: point the ledger at a directory so its append fails, assert `migrate` throws and
  `migrationMarker` is absent.

### 5. `entriesSkippingUndecodable` file-read failure is untested

`Sources/CheapshotPortable/Ledger/LedgerMigration.swift` calls this through
`Sources/CheapshotPortable/Ledger/Ledger.swift:372` (`Data(contentsOf:)`). The resume tests read a
readable file; a permission-denied ledger is not covered.

- Grep that found no match: `grep -rn 'entriesSkippingUndecodable' Tests` returns only
  `LedgerMigrationResumeTests.swift:93` and `:100`, both on a readable file.
- Why it matters: migrate's dedupe step is the only caller; an unreadable ledger should throw and
  leave no marker, not silently import duplicates.
- Test idea: `chmod 000` the ledger file, assert `migrate` throws and no marker is written.

### 6. `LedgerEntry.viaValues` is not pinned

`Sources/CheapshotPortable/Ledger/Ledger.swift:40` is the list `--via` validates against
(`Sources/CheapshotCLI/Options.swift:276`). `LedgerViaTests.swift:73` hardcodes the same four
literals and parses each through `Options.parse`, so removing or renaming a value already fails
that test; what is not asserted is the array itself, so an added value goes unnoticed
(`LedgerViaTests.swift:78` rejects only six fixed strings).

- Grep that found no match: `grep -rn 'viaValues' Tests/CheapshotPortableTests Tests/CheapshotCLITests`
- Why it matters: `passthroughReasons` is pinned (`LedgerEntryCodingTests.swift:53`) but
  `viaValues` is pinned only indirectly; an accidental extra value would widen what `--via`
  accepts without a failing test.
- Test idea: mirror `testPassthroughReasonsArePinned` and assert the exact four-element array.

### 7. `Ledger.Platform.current` has no test

`Sources/CheapshotPortable/Ledger/Ledger.swift:190` picks the platform from `#if os(Windows)`.
Every test passes `.macOS` or `.windows` explicitly, so the selector itself is never exercised.

- Grep that found no match: `grep -rn 'Platform.current' Tests`
- Why it matters: a wrong default would send Windows users to the macOS location rule, which
  `Ledger.swift:206` says must never happen.
- Test idea: `#if os(Windows)` assert `.windows`, otherwise assert `.macOS`.

### 8. A valid but empty migration marker is untested

`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:28` returns nil when a marker holds neither
`sources` nor `from`, which makes `isMigrated` true. Only a marker that is not JSON is tested
(`LedgerMigrationResumeTests.swift:182`).

- Grep: `grep -rn 'write(to: ledger.migrationMarker)' Tests` shows only the pre-CHE-332 fixture at `LedgerMigrationResumeTests.swift:175` and the `"not json"` fixture at `:185`; no `{}`.
- Why it matters: an empty marker must still block an import, or a zero-row marker written by an
  older build would let every row import twice.
- Test idea: write `{}` to `migrationMarker`, assert `isMigrated` is true and `migrate` returns 0.

### 9. Windows-only `appendBytes` errors have no test

`Sources/CheapshotPortable/Ledger/Ledger.swift:336` (no file-system representation), `:344`
(CreateFileW failure) and `:349` (Windows short write) are unreachable on macOS.

- Grep that found no match: `grep -rn 'cannot open\|short write' Tests/CheapshotPortableTests/Ledger*.swift` (the only hit is the comment at `LedgerMigrationResumeTests.swift:74`)
- Why it matters: `Ledger.swift:330-332` says a green windows-core CI job shows `LedgerTests` ran
  on Windows; that is true of the suite, but none of these three error branches has a test there.
- Test idea: on Windows, point the ledger at a directory and assert `append` throws a
  `LedgerError` that names the path and carries `GetLastError`.

### 10. The POSIX short-write branch has no reachable seam

`Sources/CheapshotPortable/Ledger/Ledger.swift:355` throws when `write(2)` returns fewer bytes
than asked. The resume tests simulate a short write by pre-writing a truncated file
(`LedgerMigrationResumeTests.swift:76`), not by making the write short.

- Grep that found no match: `grep -rn 'short write' Tests/CheapshotPortableTests/Ledger*.swift` (comment only)
- Why it matters: a full disk is exactly the case `append(contentsOf:)` was written for
  (`Ledger.swift:294`), and the throw is the signal the rerun depends on.
- Test idea: add a small injectable write closure, or write to a tiny disk image, and assert the
  short-write throw; if no seam is wanted, record it as an accepted gap.

### 11. `LedgerSummary`/`LedgerModeSummary`/`LedgerSessionSummary` `percentReal` fallbacks are untested

`Sources/CheapshotPortable/Ledger/Ledger.swift:110`, `:134` and `:158` fall back to `percent`
when no split is given. The `LedgerSummary` fallback (`:110`) does run, in
`LedgerTests.swift:322` and `LedgerEdgeCaseTests.swift:75`, which build a summary with no split,
but neither asserts `percentReal`; the mode and session fallbacks (`:134`, `:158`) never run,
since no test builds those types directly. No source caller passes nil either
(`Ledger.swift:398`, `:428`, `:453` always pass a split), so these are API-compatibility paths.

- Grep that found no match: `grep -rn 'percentReal' Tests/CheapshotPortableTests` (no match; only
  `Tests/CheapshotCLITests` asserts the JSON key)
- Why it matters: old callers that construct a summary without the split must keep the documented
  "every line counts as real" behaviour (`Ledger.swift:109`).
- Test idea: construct each summary type without `percentReal` and assert `percentReal == percent`.

### 12. `windowsJoin` with a bare drive root is untested

`Sources/CheapshotPortable/Ledger/Ledger.swift:239` special-cases a `:\` suffix so a drive root is
not stripped. No test passes `LOCALAPPDATA` as a bare `C:\`.

- Grep: `grep -rn 'windowsJoin' Tests` finds no direct call, and `grep -rn 'LOCALAPPDATA' Tests` finds 13 lines,
  all in `LedgerTests.swift`; every value there is empty or a drive or UNC path with at least one folder
  after the root (backslash or forward-slash form, `C:\L`, `C:\` plus 240 or more characters); none
  is a bare `C:\`.
- Why it matters: a user who sets `LOCALAPPDATA` to a drive root would otherwise get a doubled or
  stripped separator.
- Test idea: `location(platform: .windows, environment: ["LOCALAPPDATA": #"C:\"#], home: nil)` and
  assert `C:\cheapshot\ledger.jsonl`.

## Follow-ups

- The short-write branch (`Ledger.swift:355`) has no seam, so it is the one gap that cannot be
  closed with a pure file-system test. A one-line injectable writer on `Ledger` would make it
  testable without a full disk; until then, treat it as accepted.
- The three Windows-only throws (`Ledger.swift:336`, `:344`, `:349`) should be listed as the
  windows-core job's responsibility. The comment at `Ledger.swift:330-332` says the suite runs on
  windows-core, which holds, but readers may take it to mean these error branches are tested,
  which they are not.
- `Ledger.location` and `Ledger.Platform.current` have no caller in `Sources/`: a grep for
  `Ledger.location` outside the declaration returns nothing, and `Runner.swift:240` and
  `Pipeline.swift:31` use `resolveURL` instead. They exist to test the Windows rule on macOS
  (`Ledger.swift:187`), so keep them, but mark them test-only in a comment so a future cleanup
  does not delete them.
- Pin `viaValues` next to `passthroughReasons` in `LedgerEntryCodingTests.swift`. The two lists
  are the same kind of contract and should be tested the same way.
- Keep the strict/tolerant read split deliberate: add the `entries()` throw test (gap 1) so a
  future "make reads tolerant" change fails loudly rather than moving every total.
