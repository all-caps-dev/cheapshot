# Test gaps: the redact CLI command

Analysis at main 53c6b83 (CHE-766). No source file was changed. The change that adds this file also adds two test files, `Tests/CheapshotCLITests/RedactCommandGapTests.swift` and `Tests/CheapshotCLITests/RedactCommandGapVisionTests.swift`, which close the cheap gaps below; the "Closed by" column names the test.
Scope: `Sources/CheapshotCLI/RedactCommand.swift` (682 lines), read in full and matched against `RedactCommandTests.swift`, `RedactCommandPDFTests.swift` and `StripMetadataTests.swift`, plus every other test in `Tests/CheapshotCLITests` that calls into it (`OutPathSpellingTests.swift`, `RedactRefusalTextTests.swift`, `RedactSummaryWordingTests.swift`, the redact parser cases in `OptionsTests.swift:285-657`). `test-gaps-cli-runner.md` and `test-gaps-cli-options.md` cover Runner, Output and Options; this file covers what they leave out.
`StripMetadataTests.swift` covers `mask` and `allow` only (NOV-117) and never runs `redact`, so it closes no row here.

## Summary

The batch loop's main paths are well covered: every exit code (0, 1, 2 from the parser, 3), the clash policies with a file already on disk, a clash that appears at publish time under suffix and skip, an output that is an input by path or by hard link, repeated inputs, failing stdout and stderr, the JSON shape, the dry run, the ledger line and the PDF engine's written rows and failure words. The gaps were in the naming failures that end a row before the engine (no test reached `unsupported_type`, `bad_name`, `suffix_exhausted` or `claimed_by_earlier_input` from the CLI), in the dry run's clash rows under skip and error, and in sentences that ran in a test but were never pinned.

Counts from the line-by-line pass at 53c6b83. A row is one branch or one small group of branches that one test would reach together; the area is set by the first line a row cites.

| Area | Branches reviewed | With a test | Without a test | Closed here |
|---|---|---|---|---|
| `runRedact` and its helpers (`RedactCommand.swift:93-255`) | 21 | 13 | 8 | 5 |
| `redactOne` (`:260-397`) | 33 | 17 | 16 | 8 |
| Row helpers, naming words, inputs, printing (`:400-523`) | 12 | 5 | 7 | 7 |
| Paths, folders, JSON row (`:529-682`) | 16 | 7 | 9 | 7 |
| Total | 82 | 42 | 40 | 27 |

Of the 40 gaps, this change closes 27 (rows 1-27 below). Thirteen stay open: 3 need a PDF page result or a dry-run comparison no test makes yet, 1 needs a real broken pipe, and 9 are defensive or unreachable from the CLI today.

No test added here fails on main, so there is no Findings section with a bug. One comment disagreement is listed under Follow-ups.

## Covered

Every row was exercised by the named test at 53c6b83. Line ranges are the test functions, not single assertions. RCT is `RedactCommandTests.swift`, PDF is `RedactCommandPDFTests.swift`, OPS is `OutPathSpellingTests.swift`.

| Source | Branch | Test |
|---|---|---|
| RedactCommand.swift:108, :111 | a failed stdout or stderr write is remembered, the run goes on | RCT:765-784, RCT:940-968 |
| :115-117 | duplicate input warning, named once | RCT:457-472, RCT:746-761 |
| :122 | `--beside` mode | RCT:270-279 |
| :123 | `--out-dir` spelled once for every row | RCT:851-861, OPS:33-67 |
| :162 | folders this run made are removed when left empty | RCT:475-502 |
| :185 | one ledger line only when something was written and `--no-ledger` is off | RCT:593-619 |
| :191, :210 | `rules_off` on the ledger line and `rules` in JSON | RCT:511-526 |
| :198-200 | summary line | RCT:245-268, RedactSummaryWordingTests.swift:10-47 |
| :208 | `dry_run` and `would_write` keys | RCT:567-591 |
| :211-214 | JSON that cannot be serialized: exit 1 | RCT:901-912 |
| :216-218, :221 | stdout note and the exit-1 bump for failed output | RCT:765-784, RCT:940-968 |
| :226-230 | exit precedence 3 > 1 > 0 | RCT:340-345, RCT:300-338 |
| :233, :240 | `boxCount`; `pdfReason` masked | PDF:131-186 |
| :274 | control character in an input path: `unsafe_path` | RCT:705-724, RCT:746-761 |
| :277 | `missing` | RCT:300-338 |
| :286 | `collides_with_input` (the output name is an input) | RCT:436-453 |
| :299 | control character in an output path: `unsafe_path` | RCT:728-741 |
| :303 | `folderProblem`, dry run and real run agree | RCT:807-827, RCT:972-989 |
| :315 | PDF engine failure words | PDF:239-266, RCT:300-338 |
| :324, :341 | PDF and image copies approved | PDF:131-186, RCT:245-268 |
| :331 | image engine failure (`unreadable`) | RCT:300-338 |
| :335-339 | image refused, with the refusal sentence | RCT:284-296 |
| :348-354 | dry run: a taken name under suffix moves on; a hard link to an input is `collides_with_input` under skip and error | RCT:993-1011 |
| :356-357 | dry run claims a name, so a second input gets -2 | RCT:567-591 |
| :364-368 | `--out-dir` created at the first copy; a symlinked out dir works | RCT:682-697, RCT:475-502 |
| :375-378 | temp bytes that differ from the approved ones are not published | RCT:864-875 |
| :381-384 | publish-time clash under suffix (next name) and skip | RCT:400-432 |
| :385-389 | `isInput` from publish under every policy | RCT:880-897 |
| :390-391 | other `PublishError` (ENOSPC on write): `failed`/`write` | RCT:475-502 |
| :396 | skip and error with the base name taken on disk: `clash` | RCT:370-396 |
| :410-425 | `writtenRow` for an image (converted or not) and a PDF | RCT:649-670, RCT:831-847, PDF:131-186 |
| :447-457 | `sameFileAsAnInput` and `fileID` for files that exist | RCT:880-897, RCT:993-1011 |
| :482-497 | `uniqueInputs` by device and inode; names that fold together stay two files | RCT:457-472, RCT:920-935 |
| :501-505 | `resolvedPath` | OPS:74-113 |
| :515-521 | `wrote:`, `would_write:`, the converted note in both wordings, skip/fail/refuse lines | RCT:245-268, RCT:567-591, RCT:649-670, RCT:831-847, RCT:370-396 |
| :534-557 | `unsafePath` and `printable` | RCT:705-724, RCT:728-741, RCT:746-761 |
| :563-570 | `stableSpelling` | OPS:33-67 |
| :597-607 | `missingFolders` | OPS:119-160 |
| :615-633 | PDF JSON row for a written copy | PDF:131-186 |
| :634-654 | image JSON row, boxes clipped to nothing | RCT:528-563, RCT:350-365 |
| :655-659 | refused image row keys | RCT:528-563 |
| :661-664 | failed row `error` | RCT:300-338, PDF:239-266 |

## Gaps

One row per branch with no test at 53c6b83, ranked by what a caller can hit. "Nearest test" is the closest existing test, which may not assert this branch. "Kind" marks `assert` (the branch runs in a test but nothing asserts it), `defensive` (unreachable or near-unreachable today), or `none` (never executed). "Closed by" names the test this change adds; `Gap` is `RedactCommandGapTests.swift`, `GapVision` is `RedactCommandGapVisionTests.swift` (an extension of `RedactCommandTests`).

| # | Source | Branch | Nearest test | Kind | Test idea | Closed by |
|---|---|---|---|---|---|---|
| 1 | RedactCommand.swift:286 | `unsupported_type`: a `.txt` file or a name with no extension | RCT:300-338 | none | Run `redact` on `notes.txt` and `README`; assert `failed`, the sentence, exit 1, nothing written | Gap `testUnsupportedTypeAndBadNameFailBeforeTheEngine` |
| 2 | :286 | `bad_name`: a colon in the name, or a base output name over 255 bytes | RCT:436-453 | none | A file named `a:b.png`; a 255-byte input name whose `-redacted` name is 264 bytes | Gap `testUnsupportedTypeAndBadNameFailBeforeTheEngine`, `testNamesPastTheByteCapFailSuffixExhaustedAndBadName` |
| 3 | :286 | `suffix_exhausted` before the engine: the base name is another input and -2 is over the byte cap | none | none | Two inputs, the second named as the first's base output | Gap `testNamesPastTheByteCapFailSuffixExhaustedAndBadName` |
| 4 | :287-290, :438-443 | `claimed_by_earlier_input` under skip (skipped) and error (failed), dry run and real run | RCT:567-591 | none | Two `a.png` in different folders into one out dir | GapVision `testGapClaimedByAnEarlierInputUnderSkipAndError` |
| 5 | :147-148, :356, :380 | a refused row claims nothing, so a later input takes its name | RCT:567-591 | none | Refused `a.png` then good `a.png` under skip; the second is written at the base name | GapVision `testGapARefusedRowLeavesItsNameFree` |
| 6 | :359 | dry run under skip and error with a plain file at the output name: `skipped`/`failed` `clash` | RCT:993-1011 | none | Plant a file at the output name, dry-run with each policy | GapVision `testGapDryRunClashUnderSkipAndError` |
| 7 | :359, :396 | `suffix_exhausted` after the engine: the only candidate is taken | RCT:370-396 | none | A 246-byte photo name with its 255-byte output name taken; dry run and real run | GapVision `testGapSuffixRunsOutAfterTheEngine` |
| 8 | :381-384 | publish-time clash under error: `failed`/`clash`, exit 1 | RCT:400-432 | none | The `publishOps.link` plant from RCT:400 under `--on-clash error` | GapVision `testGapClashAtPublishTimeUnderError` |
| 9 | :375, :390-391 | `readBack` that throws: publish's `verifyFailed`, `failed`/`write` | RCT:864-875 | none | Swap `CLI.readBack` to throw; assert the sentence prefix and an empty out dir | GapVision `testGapReadBackThatThrowsFailsTheRow` |
| 10 | :194-195 | ledger append failure is a stderr warning, exit 0 | RCT:593-619 | none | Make the ledger path a folder | GapVision `testGapLedgerThatCannotBeWrittenIsAWarning` |
| 11 | :96-99 | rules that redact nothing (none, or one that does not compile): exit 2 | none | none | Call `runRedact` with `Redactor(rules: [])` and with one rule whose pattern is `(` | Gap `testRulesThatRedactNothingAreAUsageError` |
| 12 | :192-193 | `session` and `via` on redact's ledger line | RCT:593-619 | none | The redact parser takes neither flag (`Options.swift:526-690`), so call `runRedact` with both set | GapVision `testGapSessionAndViaReachTheLedgerLine` |
| 13 | :240 | `pdfReason` no_matches | PDF:192-209 | assert | PDF:192 writes pages of ordinary words but never asserts `reason`; dry-run `--pages 2` and assert `no_matches` | GapVision `testGapDryRunPDFRowHasBytesAndNoMatches` |
| 14 | :630-631 | a dry-run PDF row's `bytes` and `sha256` come from the planned copy | PDF:212-223 | none | Assert both keys in the dry-run PDF row | GapVision `testGapDryRunPDFRowHasBytesAndNoMatches` |
| 15 | :488 | `uniqueInputs` for a missing path: one input per exact spelling, repeats named once | RCT:457-472 | none | Missing `gone.png` given three times plus `Gone.png` | Gap `testUniqueInputsForMissingPaths` |
| 16 | :584-586 | `folderProblem` for a new folder under a read-only one: "is not writable" | RCT:972-989 | none | `ro/new/deeper` with `ro` at 0555 | Gap `testFolderProblemReadOnlySentences` |
| 17 | :579-585 | `folderProblem` sentences "is not a folder" and "permission denied" | RCT:807-827, RCT:972-989 | assert | Those tests compare dry run to real run but never pin the words | Gap `testFolderProblemSentences` ("is not a folder"), `testFolderProblemReadOnlySentences` ("permission denied") |
| 18 | :428-433 | `clashRow` message | RCT:370-396 | assert | RCT:370 asserts status and reason only | Gap `testNoFreeNameByPolicy` |
| 19 | :400-407 | `noFreeName` under suffix: `failed`, no output | none | none | Direct call | Gap `testNoFreeNameByPolicy` |
| 20 | :466-475 | the six `namingMessage` sentences | RCT:436-453 | assert | Pin each case | Gap `testNamingMessageWords` |
| 21 | :515 | `--json` prints no `wrote:` line | RCT:528-563 | assert | Implied by "stdout is one JSON object", never stated | Gap `testReportLines` |
| 22 | :521 | a row with no message prints its reason twice | RCT:300-338 | none | Direct call with `message` nil | Gap `testReportLines` |
| 23 | :661-664 | failed or skipped JSON row with no message: `error` is the reason, `output` only when set | RCT:300-338 | none | Direct call | Gap `testResultJSONForFailedAndSkippedRows` |
| 24 | :660 | refused PDF JSON row: `page` and `page_count` | PDF:239-266 | none | Direct call with a `PDFRefusal` (the engine path is row 28) | Gap `testResultJSONForRefusedRows` |
| 25 | :460-463, :447-450 | a dangling symlink takes a name (lstat) but is no input (stat) | RCT:993-1011 | none | Direct calls | Gap `testDanglingSymlinkIsTakenButIsNoInput` |
| 26 | :538-541 | `isUnsafeScalar` range edges (0x1F/0x20, 0x7F, 0x9F/0xA0, U+2028/2029) | RCT:705-724 | assert | Direct calls on each edge | Gap `testUnsafeScalarEdges` |
| 27 | :634, :516 | a written row with no engine result: JSON has only file, status, reason; a converted row with no image prints no note | none | defensive | Direct calls; every real row sets one | Gap `testResultJSONForWrittenRowsWithoutAResultOrOutput`, `testReportLines` |
| 28 | :318-322 | a refused PDF page: `refused`, message `page N: <sentence>`, `page` and `page_count` | PDF:239-266 | none | Draw `unreadShot`'s picture as the only page of a PDF so the page engine refuses it `unread`; needs Vision and a fixture that is checked to refuse | open |
| 29 | :240-241 | `pdfReason` no_text and blank | PDF:131-186 | none | A page holding only a photo (no_text) and an empty page (blank); confirm what the page engine returns for each before pinning | open |
| 30 | :679-680 | dry-run image row `bytes` and `sha256` come from the planned copy | RCT:567-591 | assert | Compare the dry-run row's `sha256` with the real run's file | open |
| 31 | :103-104 | SIGPIPE ignored during the run and put back after | RCT:765-784 | none | Run with stdout on a pipe whose read end is closed; assert exit 1 and the copies on disk. Needs a real descriptor, not the `tryOut` seam | open |
| 32 | :365-367 | `createDirectory` fails after `folderProblem` passed | RCT:475-502 | defensive | Only a race reaches it: `folderProblem` (:303) checks the same folder first | open |
| 33 | :294-296 | empty candidate list | none | defensive | `candidates` returns `fail(.suffixExhausted)` for an empty list (`OutputNaming.swift:427`) | open |
| 34 | :316, :332 | generic catch around the PDF and image engines | RCT:300-338 | defensive | `Redact.pdf` maps every throw to `PDFFailure` (`RedactPDF.swift:170-296`, as read); `Redact.image` was not traced line by line | open |
| 35 | :392-393 | generic catch around publish | RCT:475-502 | defensive | Every `throw` in `Publish.swift` is a `PublishError` or rethrows one (`:468`); the verify closure's own error is wrapped as `verifyFailed` (`Publish.swift:172-176`) | open |
| 36 | :286 | `escapes_folder` | none | defensive | Unreachable from the CLI: `folder(for:mode:)` gives nil only for an out dir that is not a file URL (`OutputNaming.swift:352`, `:370`), and the CLI builds every URL from a path | open |
| 37 | :286 | `.fail(.clash)` from `candidates` | none | defensive | `candidates` never returns it; clash rows come from `noFreeName` | open |
| 38 | :347 | dry run skips a claimed candidate | RCT:567-591 | defensive | `candidates` already drops claimed names under suffix and returns `.claimed` under skip and error | open |
| 39 | :591 | `folderProblem` reaches `/` without finding a folder | none | defensive | `/` always exists | open |
| 40 | :233, :238-242 | `boxCount` and `pdfReason` as pure functions | PDF:131-186 | defensive | `Redact.PDFCopy` has a fileprivate init (`RedactPDF.swift:132`), so a test cannot build one without the engine; a pure test needs a source change | open |

## Follow-ups

1. Row 28 is the most useful open one: a refused PDF page is the only refusal path with its own message prefix, and no test reaches it. It needs a PDF fixture checked to make the page engine refuse.
2. Rows 29 and 30 are cheap once a fixture exists: two more PDF page kinds, and one dry-run versus real-run hash comparison.
3. Comment disagreement, no behaviour change: `OutputNaming.swift:411-415` says a caller should keep a claim "even if the engine later refuses the row or writes nothing, because `plan` assumes every earlier row writes". `RedactCommand.swift:147-148` says the opposite for the CLI ("a row the engine refuses claims nothing"), and the CLI does that in both the dry run (:356) and the real run (:380). Row 5 pins the CLI behaviour. One of the two comments should be reworded so the next reader knows which one the CLI follows; that is a source edit, out of scope here.
4. The redact parser takes neither `--session` nor `--via` (`Options.swift:526-690`), so the ledger fields at `RedactCommand.swift:192-193` are set only when a caller builds `Options` by hand. If the hooks or the MCP server ever run `redact`, the parser needs the two flags; row 12 pins the ledger side already.
5. No production change is implied by any row. Every closed row was a missing test or a missing assertion; the messages and exit codes read correctly.
