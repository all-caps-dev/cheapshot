# Review: PR #292 (71af1b52): clipboard --json writes ledger before the JSON emit (CHE-733)

Advisory review of merged PR #292, squash commit 71af1b52 on main. Read only; no source file
was changed. Line numbers are from the commit itself (`git show 71af1b52:<path>`). Seven later
commits on main touched `Sources/CheapshotCLI/Runner.swift` (33849787, 93b990f1, 2b03ee8c,
25188823, 0ce63980, 346aab58, fce6e3da); none changes the body of `runClipboard`, which sits 15
lines later at HEAD (fce6e3da). The four test files cited below are unchanged between 71af1b52
and HEAD.

## Summary

The commit moves the clipboard ledger write in `runClipboard` to after the run's output, so a
`--json` envelope that cannot be emitted leaves no ledger line for a read the caller never saw
(Runner.swift:1022-1026, :1097-1098, :1102-1104, :1105-1107). It keeps a line for every failure
after a completed read, including a blank read, a refused or failed mask, a changed clipboard
and a failed pasteboard write, by routing those through a new `failAfterRead` helper
(Runner.swift:1027-1033, called at :1041, :1054, :1062, :1066, :1069, :1084, :1087, :1091). The
helper asks `fail` whether the `--json` error envelope reached stdout (the flag set at
Runner.swift:911 and :917) and writes the lines only when it did (:1031-1032). A read that fails
before completion still leaves no line, because those `fail` calls return before the helper
exists (Runner.swift:922, :947, :950, :954, :961, :963, :968, :982, :983, :1003, :1004, :1019).

The change meets the goal it states. The three success paths now write the line after the
output, and every post-read failure path either writes the line (envelope out) or suppresses it
(envelope not out). The policy is consistent across `--clipboard` and `--clipboard-out`, with
and without `--json`, and no redaction or masking code is touched, so nothing is painted or
redacted less than before.

## Findings

No correctness defect was found in the change. One advisory finding follows; it is a
consequence of the chosen design.

1. **The success-path line is written after stdout, so a process killed in that window loses a
   read the caller saw.** The clipboard-out success path writes stdout at Runner.swift:1097 and
   then calls `writeLedger()` at :1098; the read-mode `--json` path emits at :1102 and then
   writes at :1103; the read-mode text path prints at :1105 and then writes at :1106. State: any
   successful `--clipboard` run whose process is terminated after the output write and before
   the ledger append (a crash, a signal, or a panic in `record`). Effect: the caller saw the
   read and the line is missing. Before this commit the line went down before the output, so the
   window is new. It is tiny and the ordering is what the fix requires, but it is a real change
   in the failure direction: output first, record second.

Checked and not a risk: `failureEmitted` cannot go stale: every `failAfterRead` runs `fail`
first (Runner.swift:1030), which under `--json` reassigns the flag from its own emit (:917)
before the check at :1031, and without `--json` the flag is never set false (:913). The error
envelope after a `--clipboard-out` failure is built from `entry`, not `entryOut`
(Runner.swift:1030), so it has no `clipboard_out`; that key means a write happened
(docs/analysis/notes-cli-output.md:126) and none did on these paths, so its absence is correct.
The blank-read line is written only when its error envelope is emitted
(Runner.swift:1041 with :1031-1032), which the commit message states and the new blank test
pins; the read-mode `--json` emit failure at Runner.swift:1102 returns 1 with no line, which is
the same policy and is pinned by the JSON emit tests; a failed read before completion leaves no
line, which is correct because no read happened.

## Test coverage

The commit adds six test methods and two helpers.

Added tests:
- `ClipboardBlankFileTests.testBlankJSONReadIsRecordedUnlessTheErrorEnvelopeFailsToEmit`
  (ClipboardBlankFileTests.swift:50-70): a blank `--clipboard --json` read records one line when
  the error envelope is emitted, and none when the injected serializer fails the envelope.
- `ClipboardOutTests.ledgerLines()` (ClipboardOutTests.swift:296-299) and
  `ClipboardOutTests.testFailuresAfterTheReadStillRecordTheReadButAnUnemittedEnvelopeDoesNot`
  (:301-321): a failed write without `--json` still records the read, and an unbuilt `--json`
  error envelope leaves no line.
- `ClipboardOutTests.testAJSONBuildFailureWhoseEnvelopeIsEmittedStillRecordsTheRead`
  (:323-339): the success payload fails, the error envelope is emitted, and the read is
  recorded.
- `ClipboardOutTests.testClipboardOutJSONSuccessAndFailedWriteEachRecordTheRead` (:341-357): a
  written copy records one line (the order against the output is not pinned), and a failed write whose error envelope is
  emitted records one line.
- `JSONEmitFailureTests.ledgerLines()` (JSONEmitFailureTests.swift:54-61),
  `testClipboardJSONEmitFailureWritesNoLedgerLine` (:93-103) and
  `testClipboardJSONSuccessWritesOneLedgerLine` (:107-114): a failed read-mode `--json` emit
  leaves no ledger file, and the same read without the injection writes one line with
  `mode: pdf`.

Existing tests that still cover the touched paths:
- `ClipboardModeTests.testSameTextCountsAndLedgerAsAFileRead` (ClipboardModeTests.swift:77-108)
  pins the read-mode `--json` success line and its parity with a file read, so the success side
  is covered twice.
- `ClipboardOutTests.testClipboardChangedDuringTheReadWritesNothing`,
  `testClipboardChangedDuringAPDFReadWritesNothing` and
  `testClipboardChangedDuringACopiedImageFileReadWritesNothing` (ClipboardOutTests.swift:160-196)
  cover the changed-clipboard branch for exit code and no write.
- `ClipboardOutTests.testFailedWriteExits1` (:271-278) and
  `testJSONThatCannotBeBuiltWritesNothingAndExits1` (:280-293) cover those branches for exit
  code and no write.
- `ClipboardOutTests.testUnconfirmedMaskExits3` (:369-375) and
  `testMaskErrorThatIsNotAColdStartExits1` (:380-392) cover the mask branches for exit code,
  stderr and no write.

Changed branches with no test:
- The mask-source load failure at Runner.swift:1054 ("could not load the clipboard image
  again"). No test in the tree asserts that message, so both the error text and the ledger line
  on this branch are unpinned. The `maskSource` closure is set at Runner.swift:990-993 and
  :1009-1012 and only throws if `ImageLoader.load` fails after the same bytes or path already
  read, so it is hard to reach, but it is a changed branch with no test.
- The masked-copy encode failure at Runner.swift:1069 ("could not encode the masked copy"). No
  test in the tree asserts that message either.
- The mask-refused branch at Runner.swift:1062 and the mask-error branch at :1066 are exercised
  for exit code and no write, but neither test asserts a ledger line. These are the failures the
  commit message names first, and the ledger behavior on them is not pinned.
- The changed-clipboard branch at Runner.swift:1087 is exercised for exit code and no write,
  but not for a ledger line.
- The blank-read branch at Runner.swift:1041 without `--json` has no ledger assertion; the new
  blank test uses `--json`.
- The clipboard-out success path without `--json` (Runner.swift:1097-1098) has no ledger
  assertion; the new success test uses `--json`.
- The read-mode text success path (Runner.swift:1105-1107) has no ledger assertion; the parity
  test uses `--json`.
- The pre-read guards (Runner.swift:922, :947, :950, :954, :961, :963) and the read-failure
  guards (:968, :982, :983, :1003, :1004, :1019) write no line by design, and no test asserts
  that absence for a `--json` run whose error envelope fails.

So the commit pins the cases it was written for: an emitted envelope records, an unemitted
one does not, and a success records one line (no test pins that the line follows the output).
The mask, source-load, encode and changed-clipboard paths are changed but pinned only for exit
code and no write, not for their ledger line.

## Verdict

The change is correct against its stated goal: the clipboard ledger line goes down after the
output, a `--json` envelope that cannot be emitted leaves no line, and every failure after a
completed read still records the read when its error envelope reached the caller. It does not
change redaction or masking, so it cannot redact or paint less than main.

Advisory only, nothing here blocks the merged change. The residual risk is the new
output-before-record window on the success paths, which the fix requires. The test gaps worth a follow-up card are the mask-refused, mask-error,
source-load, encode and changed-clipboard branches, whose new ledger behavior no test pins.
