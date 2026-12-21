# Review: PR #261, CLI error-path and wording tests (commit 2fa5326b)

Advisory review of merged PR #261, "tests: CLI error-path and wording coverage (12 cards)", at
commit 2fa5326b. The commit adds 12 test files (1084 lines) under Tests/CheapshotCLITests and
changes no production file and no existing test. This review read the commit and the sources it
tests at that commit; no test was run for it, and no file outside this one was changed.

## Summary

- Twelve new test files, all new, none modified: OptionsMessageTests, MaskFailureMessageTests,
  LedgerReadFailureCLITests, RedactRefusalTextTests, OutPathSpellingTests,
  ClipboardFileFailureTests, ClipboardBlankFileTests, VideoNoFramesCLITests,
  JSONEmitFailureTests, LedgerRecordWarningTests, RedactSummaryWordingTests and
  PasteboardImageTypeTests.
- The gap items each file header names are actually reached at this commit. The pinned strings
  match the code. (The line numbers first written here, Options.swift:72 to :410 and
  Output.swift:139-162, are origin/main 53c6b837 lines; at 2fa5326b the same messages sit at
  Options.swift:69, :186-196, :213-237, :277, :322, :334-366 and Output.swift:129-153.) The refusal and summary tables match
  Output.redactRefusal and Output.redactSummary exactly, including the `Redact.maxRounds` value
  of 3.
- Isolation is good. Every run is given a temp home, so the real ledger, rules file and allow file
  are not read or written. The one fake secret is assembled from parts with the join marker and
  the marker removed at runtime (ClipboardFileFailureTests.swift:12-17). Pasteboard tests use a
  uniquely named private pasteboard and skip with a printed reason when the machine has no
  pasteboard server.
- Three latent problems, all environment dependent and none present on the current macOS runner:
  the small blank copied-image case can flip if its first OCR pass is slow, the deleted
  reference-URL pasteboard case does not verify that the pasteboard kept a reference spelling,
  and the directory-at-the-ledger-path case relies on Foundation refusing a directory read.
- One coverage claim overstates what the commit proves: JSONEmitFailureTests says every `--json`
  emit site is covered, but the `mask --json` emit has no failure test (Runner.swift:592 at the
  commit).

## Findings

### 1. The small blank copied-image case depends on the OCR clock (nit)

ClipboardBlankFileTests.swift:57-65, test `testSmallBlankCopiedImageFileExits1`. The test writes a
120x120 blank PNG, runs `--clipboard --json`, and asserts exit 1 (line 57), no "after a retry" on
stderr (line 59) and `retried == false` in the JSON (line 65).

Input or state that makes it fail: a first OCR pass on that 120x120 image that takes at least
`OCR.coldSeconds` (3 s, OCR.swift:251 at the commit). The retry decision at OCR.swift:364 retries
an empty first pass when `elapsed >= coldSeconds` even though a 120 px image is not
screenshot-like. VisionWarmUp.ensure() in setUp warms the models, but a loaded or cold process can
still push a tiny read past 3 s. When that happens runClipboard takes the retried branch
(Runner.swift:890 at the commit), so the run exits 3 and stderr says "after a retry", and all
three assertions fail. The test's own comment at lines 51-52 names the dependency.

Suggested fix: keep the non-retried assertion only for the fast path, or assert the invariant that
holds either way (the blank message, no copied-file path on stdout or stderr, no clipboard write)
and allow either exit 1 or exit 3. There is no seam for the OCR clock today, so a seam on the
retry decision would be the cleaner fix if this test is touched again.

### 2. The deleted reference-URL case does not check what the pasteboard stored (nit)

PasteboardImageTypeTests.swift:78, test `testDeletedFileReferenceURLIsDropped`. The test writes a
file, takes its `fileReferenceURL`, writes that URL string as the item's `public.file-url` bytes
(line 70), and asserts that after deleting the file `readFileURLs()` is empty (line 78).

Input or state that makes it fail: a pasteboard that canonicalizes the item to a path URL when it
is written, rather than keeping the reference spelling. The guard at lines 65-66 checks the NSURL
made by `fileReferenceURL`, not the bytes the pasteboard kept. If the pasteboard stored a path
URL, the control at line 75 still passes while the file exists, but after deletion
`(raw as NSURL).filePathURL` returns the path for a path URL even though the file is gone (it only
fails for a reference URL), so `readFileURLs()` returns one URL and line 78 fails.

Suggested fix: after `writeObjects`, read the item's `.fileURL` data back and skip unless the
stored string still contains "/.file/id=". That makes the premise explicit instead of inferred
from the URL the test built.

### 3. The directory-at-the-ledger-path case assumes Foundation refuses a directory read (nit)

LedgerReadFailureCLITests.swift:83-89, test `testLedgerPathThatIsADirectoryExits1`. The test makes
`ledger.jsonl` a directory and expects `--ledger` to exit 1 with one `cheapshot:` line.

Input or state that makes it fail: a Foundation that returns an empty string for
`String(contentsOf: URL, encoding: .utf8)` on a directory instead of throwing. The strict read is
Ledger.swift:361 at the commit. If it does not throw, `Ledger.summary` returns an all-zero summary,
`runLedger` prints the empty summary, and the run exits 0, so line 86 fails. The current macOS
Foundation throws (the PR's CI was green), so this is a version assumption rather than a present
failure; the two non-UTF-8 cases in the same file already prove the strict read independently.

Suggested fix: keep the non-UTF-8 cases as the primary evidence and make the directory case
conditional on the read actually failing, or drop it.

## Test coverage

All 12 files are new; the commit changes no existing test and no production branch. Every test
below is an addition.

| File | Tests added | Branch or claim pinned |
|---|---|---|
| OptionsMessageTests.swift | `testModeCombinationMessages` (18 cases, 15 distinct messages), `testAllowMessages`, `testPagesMessage`, `testMissingValueMessages`, `testNumericParseMessages`, `testViaRejectedValueListsEveryAllowedValue` | Gap items 11, 12, 13 and 17 of test-gaps-cli-options.md: the exact `UsageError.message` for combination refusals, `allow`, `--note-passthrough`, numeric and page parse errors, and the `--via` allowed list |
| MaskFailureMessageTests.swift | `testMaskMissingFileExits1WithNoSuchFile`, `testMaskPDFExits1WithNotAnImageMessage`, `testMaskUndecodableImageExits1WithCannotReadImage` | Mask failure rows 1, 2 and 3 of test-gaps-cli-runner.md: exit 1 and the exact message for a missing file, a PDF and an undecodable image |
| LedgerReadFailureCLITests.swift | `testLedgerResolvesToTheTempFile`, `testNonUTF8LedgerExits1WithCheapshotPrefix`, `testNonUTF8LedgerWithJSONStillExits1`, `testLedgerPathThatIsADirectoryExits1`, `testUndecodableStdinPrintsTheFullDecodeSuffix`, `testStdinReadErrorKeepsThePlainMessage` | Items 5 and 15 of test-gaps-cli-options.md: a strict ledger read failure (non-UTF-8 bytes and a directory) and the full stdin decode suffix, with the plain read-error message kept apart |
| RedactRefusalTextTests.swift | `testEveryReasonHasItsExactSentence`, the five per-reason tests, `testPinnedTableMatchesEveryCase`, `testEverySentenceSaysNothingWasWrittenAndNeverCleanOrSafe` | Rows 44 to 47: every `RefusedReason` sentence, with a completeness check over `allCases` and the "nothing was written" rule |
| OutPathSpellingTests.swift | `testPrivatePrefixCollapsesForTopFoldersThatSymlinkIntoPrivate`, `testStableSpellingLeavesOtherPathsAlone`, `testStableSpellingIsTheSameForTheShortAndLongSpellingOfOneFolder`, the three `resolvedPath` tests, the four `missingFolders` tests | Gaps 5 and 6 of cli-test-map.md: `CLI.stableSpelling`, `CLI.resolvedPath` and `CLI.missingFolders` (RedactCommand.swift:501, :563 and :597 at the commit) |
| ClipboardFileFailureTests.swift | `testCorruptCopiedPDFExits1WithThePDFMessage`, `testTextFileNamedPNGExits1WithTheImageMessage` | Rows 9 and 10: a copied PDF that cannot be read and a copied `.png` that is not an image, with the path and the file bytes kept off stderr |
| ClipboardBlankFileTests.swift | `testSmallBlankCopiedImageFileExits1`, `testLargeFlatCopiedImageFileExits3AfterARetry`, `testStatsOnACopiedPDFSaysPDF` | Rows 13 and 16: the blank copied-file variants and the `pdf(s)` stats noun |
| VideoNoFramesCLITests.swift | `testVideoWithNoFramesExits1AndSaysNoFramesExtracted`, `testVideoJSONEmitFailureExits1` | Rows 20 and 21: `--video` with no extracted frames (plain and `--json`) and a `--video --json` emit failure |
| JSONEmitFailureTests.swift | `testListRulesJSONEmitFailureExits1WithEmptyStdout`, `testClipboardJSONEmitFailureExits1WithEmptyStdout` | Rows 19 and 24: `--clipboard --json` and `--list-rules --json` exit 1 with empty stdout when the serializer throws |
| LedgerRecordWarningTests.swift | `testRecordWarningWhenTheLedgerCannotBeWritten`, `testNoLedgerSkipsTheWarning`, `testLedgerByModeAndBySessionTextPrintsBothTables` | Rows 25 and 26: the ledger-not-written warning, `--no-ledger` skipping it, and both split tables printing together |
| RedactSummaryWordingTests.swift | `testDryRunHeadWording`, `testSkippedClauseWording`, `testSkippedClauseAbsentWhenNoneSkipped`, `testDryRunMetadataPhraseWording`, `testWrittenSummaryWording` | Rows 48 to 50: the dry-run head, the skipped clause (present and absent) and the dry-run metadata phrase, plus the written branch |
| PasteboardImageTypeTests.swift | `testReadsTIFFWhenItIsTheOnlyImage`, `testEmptyPNGDataFallsThroughToTIFF`, `testDeletedFileReferenceURLIsDropped` | Gaps G1, G2 and G3 of test-gaps-clipboard-pipeline.md: TIFF alone, an empty PNG falling through, and a deleted reference URL |

Branches in the targeted code that still have no test after this commit:

- `mask --json` emit failure, Runner.swift:592 at the commit (gap row 8 of
  test-gaps-cli-runner.md). JSONEmitFailureTests.swift:7-9 says "every `--json` emit site must
  fail as a failed run" and names rows 19 and 24 as the ones left over, but the mask emit is a
  third site and this commit adds no failure test for it. The other sites are covered elsewhere:
  list-rules and clipboard here, text and image in RunnerTests, video in VideoNoFramesCLITests,
  and the ledger through the injected serialize failure in RunnerTests.
- The generic `--clipboard` read catches, Runner.swift:877 (`file copied to the clipboard: <error>`)
  and Runner.swift:898 (`clipboard image: <error>`), gap rows 11 and 14. ClipboardFileFailureTests
  pins the typed `ReadError` image branch and the corrupt-PDF untyped catch (Runner.swift:862 at
  2fa5326b), not these two generic catches.
- `CLI.stableSpelling` with a top folder that does not exist (RedactCommand.swift:563-570 at the
  commit). Every collapse case in OutPathSpellingTests uses a top folder that exists (/private/var,
  /private/tmp, /private/etc, /private/Users), so the `resolvedPath(top)` failure path is not
  exercised.
- `CLI.missingFolders` with the folder itself being "/" is not covered; the deep-run test stops at
  an existing temp folder instead. This is a trivial path.

Outside this commit's scope but still uncovered: the `--clipboard-out` reload, encode and
generic-error branches (gap rows 12, 15, 17 and 18), and `PasteboardClipboard.replace` returning
false (gap G4), which has no seam on a real pasteboard.

## Verdict

Keep the commit as merged. The tests are exact, isolated from the real home, and they reach the
branches and strings their headers claim; no production change is implied by this review.

Optional follow-ups if these tests are touched again: (1) stop asserting the non-retried outcome
for the 120 px blank, or add a seam on the OCR retry clock; (2) read the stored `.fileURL` bytes
back before the deletion assertion and skip when the pasteboard kept a path URL; (3) narrow the
JSONEmitFailureTests header to the two sites it covers, or add the mask `--json` emit case; (4) add
the two generic clipboard catch tests if those branches matter to the CLI contract.
