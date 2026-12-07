# Test gaps: CLI runner and output

Read-only analysis. No source or test file was changed, and no test was run.
Scope: `Sources/CheapshotCLI/Runner.swift` and `Sources/CheapshotCLI/Output.swift`, matched against every test in `Tests/CheapshotCLITests`. `CLIIO.swift` was read in full for context (its own branches are out of scope here).
Tree: built at origin/main a63fa96d; reviewed against the current tree, origin/main e5a2ec19. No file under `Sources/CheapshotCLI` or `Tests/CheapshotCLITests` changed between the two, so every line number holds at both.

## Summary

The runner's happy paths and its main failure paths are well covered: every subcommand dispatch, every exit code the CLI can return (0, 1, 2, 3), the ledger reports, the redaction marks and the mask, allow and clipboard flows all have at least one end-to-end test. The gaps are concentrated in failure branches that need an injected seam or an unusual filesystem state, and in the wording of `Output.redactRefusal` and `Output.redactSummary`.

Counts from the line-by-line pass:

| Area | Branches reviewed | With a test | Without a test |
|---|---|---|---|
| `Runner.swift` | 118 | 75 | 43 |
| `Output.swift` | 18 | 10 | 8 |

Of the 51 rows below, 5 are branches that execute during a test but whose result is never asserted, or only partly (the mask missing-file branch, the dry-run and skip summary wording, and the generic image catch). Ten are defensive or unreachable today: the generic `Options.parse` catch, the `preconditionFailure` at `Runner.swift:35`, the clipboard nil-redactor backstop, the mask rules-mark line, the lstat-after-mkdir race, the sweep unlink failure, the two short-write branches, the JSON UTF-8 conversion failure, and the `.noText` refusal sentence (both CLI policies write a photo with no text, `RedactDefaults.swift:19`, `:50`, `:52`).

The highest-value gaps are the branches a user can hit with ordinary input and no test pins: `mask` on a PDF or an undecodable image, `--video` with no extracted frames, the copied-file read failures in `--clipboard`, and the three `RefusedReason` sentences a redact run can reach that no test pins (`.unstableMask`, `.verifyFailed`, `.metadataCheckFailed`). Each of those is a message and an exit code a caller reads.

## Covered

Every row was exercised by the named test. Line ranges are the test functions, not single assertions.

| Source | Branch | Test |
|---|---|---|
| Runner.swift:9 | `warm` dispatch | WarmTests.swift:44-70 |
| Runner.swift:12 | `UsageError` from `Options.parse`, exit 2 | RunnerTests.swift:284-294 |
| Runner.swift:17-18 | help and version, exit 0 | RunnerTests.swift:1034-1040 |
| Runner.swift:19-21 | ledger, allow and note-passthrough dispatch | RunnerTests.swift:360-403, 886-904, 1054-1071 |
| Runner.swift:28 | `--list-rules` dispatch | RulesFlagsTests.swift:245-322 |
| Runner.swift:32 | bad rules file, exit 2 | RunnerTests.swift:354-358, RulesFlagsTests.swift:209-218 |
| Runner.swift:36-47 | mask, text, video, files, newest and redact dispatch | MaskTests.swift:115-198, RunnerTests.swift:296-345, 516-535, 87-265, PipelineParityTests.swift:316-323, RedactCommandTests.swift:256-341 |
| Runner.swift:53-68 | `runNewest` unreadable and empty directory, and its success path | RunnerTests.swift:711-745, PipelineParityTests.swift:316-323 |
| Runner.swift:84-90 | `makeRedactor` nil, unweakened and weakened with notice | RulesFlagsTests.swift:99-165 |
| Runner.swift:102-105 | `togglePolicy` all three branches | RulesFlagsTests.swift:351-356 |
| Runner.swift:118-153 | `runListRules` text, JSON, partial and custom rules, bad file | RulesFlagsTests.swift:245-322 |
| Runner.swift:160-211 | `lineJSON`, `jsonBBox`, `jsonConfidence` and `redaction` | RunnerTests.swift:465-513, JSONNonFiniteTests.swift:23-62, LineJSONEdgeTests.swift:28-76 |
| Runner.swift:193-199 | `maskBoxesJSON` finite and non-finite boxes | JSONNonFiniteTests.swift:23-37 |
| Runner.swift:215-225 | `emit` success and serialization failure, `payload` | RunnerTests.swift:684-706 |
| Runner.swift:228-235 | `savings` and `statsLine` | RunnerTests.swift:872-882, 229-241 |
| Runner.swift:239-253 | `ledger` and `record` raw, rules-off, session and via marks | RunnerTests.swift:1074-1084, 979-1007, LedgerViaTests.swift:125-145, RulesFlagsTests.swift:113-117 |
| Runner.swift:255-323 | `runLedger` summary, JSON, migrate and text modes | RunnerTests.swift:360-403, 908-1032, LedgerMigrateResumeCLITests.swift:25-73 |
| Runner.swift:354-394 | `runAllow` non-interactive, PDF entry, image copy and its failures | RunnerTests.swift:886-904, 1045-1051, StripMetadataTests.swift:182-341 |
| Runner.swift:400-419 | `ensurePrivateDir` mkdir, chmod, not-a-directory and loose mode | MaskTests.swift:391-450, StripMetadataTests.swift:281-308 |
| Runner.swift:429-438 | `writePrivateFile` success, EEXIST and ENOENT | PrivateFileWriteTests.swift:26-68 |
| Runner.swift:442-454 | `sweepStale` old regular file, symlink and directory | MaskTests.swift:326-355 |
| Runner.swift:457-491 | `absolutePath` and `writeAllowEntry` control characters | ScratchPathTests.swift:58-62, MaskTests.swift:217-269 |
| Runner.swift:498-519 | `defaultMaskURL` and `scratchURL` | ScratchPathTests.swift:20-54 |
| Runner.swift:521-594 | `runMask` success, overwrite refusal, private folder and blank gates | MaskTests.swift:115-198, 283-450, 547-631 |
| Runner.swift:598-635 | `runText` stdin, file, markup, stats and JSON failure | RunnerTests.swift:296-345, StdinDecodeTests.swift:35-93, PipelineParityTests.swift:387-394 |
| Runner.swift:639-738 | `runImages` missing, unreadable, PDF, image and text lanes, stats | RunnerTests.swift:87-265, 537-799 |
| Runner.swift:742-764 | `imageEntry` and `pdfEntry` | RunnerTests.swift:454-462, 537-577 |
| Runner.swift:797-979 | `runClipboard` reads, blank gates, change guards and writes | ClipboardModeTests.swift:65-312, ClipboardOutTests.swift:98-328 |
| Runner.swift:991-1034 | `runVideo` missing, unreadable, stats and ledger | RunnerTests.swift:516-535, 840-868 |
| Runner.swift:1038-1049 | `newest` ordering and count | PipelineParityTests.swift:316-323 |
| Output.swift:11-122 | `usage` | UsageTextTests.swift:22-78, UsageReverseDriftTests.swift:45 |
| Output.swift:128-141 | `redactRefusal` `.unread` sentence (weakly: the test asserts only `nothing was written`, the suffix every reason shares, plus the `unread` reason code) | RedactCommandTests.swift:285-295 |
| Output.swift:146-152 | `redactSummary` normal branch | RedactCommandTests.swift:250-295 |
| Output.swift:156-171 | `serialize` and `json` success and failure | RunnerTests.swift:684-706, ClipboardOutTests.swift:280-293 |

## Gaps

One row per branch with no test, ranked by what a caller can hit. "Nearest test" is the closest existing test, which may not assert this branch. "Kind" marks `assert` (the branch runs in a test but nothing asserts it), `defensive` (unreachable or near-unreachable today), or `none` (never executed).

| # | Source | Branch | Nearest test | Kind | Test idea |
|---|---|---|---|---|---|
| 1 | Runner.swift:527 | `mask` on a missing file returns exit 1 with `no such file` | MaskTests.swift:577-579 | assert | Assert exit 1 and the message, not only the JSON key set |
| 2 | Runner.swift:528 | `mask` refuses a PDF with `mask works on images, not PDFs` | MaskTests.swift:115-143 | none | Run `mask` on a small text PDF, assert exit 1 and the message |
| 3 | Runner.swift:533 | `mask` refuses an undecodable image with `cannot read image` | MaskTests.swift:547-561 | none | Write a text file named `.png`, run `mask`, assert exit 1 and the message |
| 4 | Runner.swift:555-557 | `mask --out` folder creation failure | MaskTests.swift:283-297 | none | Point `--out` at a path whose parent is a regular file, assert exit 1 |
| 5 | Runner.swift:559 | `Masker.pngData` throwing in `runMask` | MaskTests.swift:115-143 | none | Add a PNG-encoder seam that throws, assert exit 1 and the message |
| 6 | Runner.swift:571-574 | `mask` allow-entry failure removes the copy | MaskTests.swift:217-229 | none | Make the allow file unwritable through `TMPDIR`, assert exit 1 and no leftover copy |
| 7 | Runner.swift:584 | `mask --json` rules mark | RulesFlagsTests.swift:351-356 | defensive | Unreachable: mask forces `.allRules`, so `opts.rulesMark` is nil. Drop or pin with a seam |
| 8 | Runner.swift:585 | `mask --json` emit failure | MaskTests.swift:565-583 | none | Inject `Output.serialize` failure, assert exit 1 |
| 9 | Runner.swift:855 | `--clipboard` copied PDF read failure | ClipboardModeTests.swift:123-146 | none | Copy a locked or corrupt PDF, assert exit 1 and `cannot read the PDF copied to the clipboard` |
| 10 | Runner.swift:869 | `--clipboard` copied image unreadable | ClipboardModeTests.swift:110-121 | none | Copy a text file named `.png`, assert exit 1 and the message |
| 11 | Runner.swift:870 | `--clipboard` copied image generic read error | ClipboardModeTests.swift:110-121 | none | Inject a non-`ReadError` throw from the image reader, assert exit 1 |
| 12 | Runner.swift:877-880 | `--clipboard-out` reload of a copied image file fails | ClipboardOutTests.swift:111-121 | none | Swap `ImageLoader.load` for one that fails after a successful read, assert exit 1 and the clipboard untouched |
| 13 | Runner.swift:881-885 | Blank copied image file, both variants | ClipboardModeTests.swift:291-312 | none | Copy a small blank image file (exit 1) and a large flat one (exit 3) |
| 14 | Runner.swift:891 | `--clipboard` image-bytes generic read error | ClipboardModeTests.swift:260-267 | none | Inject a non-`ReadError` throw from the bytes reader, assert exit 1 |
| 15 | Runner.swift:896-899 | `--clipboard-out` reload of clipboard image bytes fails | ClipboardOutTests.swift:98-109 | none | Swap the bytes loader for one that fails, assert exit 1 and the clipboard untouched |
| 16 | Runner.swift:913 | `--clipboard --stats` noun for a PDF | ClipboardModeTests.swift:362-367 | none | Copy a PDF, run with `--stats`, assert `pdf(s)` |
| 17 | Runner.swift:929-930 | `--clipboard-out` masked-copy reload failure (the shared catch that rows 12 and 15 reach; one test of either closes it) | ClipboardOutTests.swift:98-109 | none | Swap the loader used by `maskSource`, assert exit 1 and the clipboard untouched |
| 18 | Runner.swift:944-945 | `--clipboard-out` PNG encode failure | ClipboardOutTests.swift:98-109 | none | Swap the PNG encoder for one that throws, assert exit 1 |
| 19 | Runner.swift:974 | `--clipboard --json` emit failure without `--clipboard-out` | ClipboardModeTests.swift:65-75 | none | Inject `Output.serialize` failure, assert exit 1 and empty stdout |
| 20 | Runner.swift:1006-1010 | `--video` with no extracted frames | RunnerTests.swift:819-835 | none | Inject a `FrameSource` that yields nothing, assert exit 1 and `no frames extracted` |
| 21 | Runner.swift:1015-1021 | `--video --json` emit failure | RunnerTests.swift:840-855 | none | Inject `Output.serialize` failure, assert exit 1 |
| 22 | Runner.swift:41 | `--cleanshot` dispatch | OptionsTests.swift:49-52 | none | Run `--cleanshot` with a temp home, assert the run reads the folder `cleanshotDir` returns |
| 23 | Runner.swift:1052-1054 | `cleanshotDir` suite lookup and `~/Desktop` fallback | OptionsTests.swift:49-52 | none | Stub `UserDefaults` and a home path, assert both sides of the `??` |
| 24 | Runner.swift:138 | `--list-rules --json` emit failure | RulesFlagsTests.swift:318-322 | none | Inject `Output.serialize` failure, assert exit 1 |
| 25 | Runner.swift:252 | Ledger append failure in `record` | RunnerTests.swift:1074-1084 | none | Point `CHEAPSHOT_HOME` at a file, run an image read, assert the warning and exit 0 |
| 26 | Runner.swift:317-320 | `--ledger` text mode with both `--by-mode` and `--by-session` | RunnerTests.swift:933-943, 1009-1019 | none | Run both flags without `--json`, assert both tables print |
| 27 | Runner.swift:324 | `Ledger.summary` throwing, not only `Output.json` | RunnerTests.swift:684-706 | none | Make `ledger.jsonl` a directory or non-UTF-8, assert exit 1 and a `cheapshot:` line |
| 28 | Runner.swift:363 | `allow` of a non-image path fails to write its entry | MaskTests.swift:233-256 | none | Call `allow` with a newline in the path, assert exit 1 |
| 29 | Runner.swift:383-385 | `allow` image copy write failure | StripMetadataTests.swift:281-308 | none | Make the copy destination collide or the folder unwritable, assert exit 1 |
| 30 | Runner.swift:387-390 | `allow` image allow-entry failure removes the copy | MaskTests.swift:233-256 | none | Allow an image whose path carries a control character, assert exit 1 and no copy left |
| 31 | Runner.swift:403 | `ensurePrivateDir` lstat failure other than ENOENT | StripMetadataTests.swift:281-308 | none | Point `TMPDIR` below a regular file, assert the refusal message |
| 32 | Runner.swift:405-407 | `ensurePrivateDir` mkdir failure | MaskTests.swift:444-450 | none | Through `allow`, point `TMPDIR` at a missing parent, assert the refusal message |
| 33 | Runner.swift:408 | `ensurePrivateDir` lstat after mkdir failure | MaskTests.swift:444-450 | defensive | Race; needs a seam to force it, or record as accepted |
| 34 | Runner.swift:412 | `ensurePrivateDir` wrong owner | StripMetadataTests.swift:281-308 | none | Use a folder owned by another user (or a seam), assert the refusal |
| 35 | Runner.swift:436 | `writePrivateFile` short write | PrivateFileWriteTests.swift:26-37 | defensive | Needs a write seam; record as accepted if not worth one |
| 36 | Runner.swift:444 | `sweepStale` cannot list the folder | MaskTests.swift:326-355 | none | Pass a path that is a file, assert it returns without throwing |
| 37 | Runner.swift:452 | `sweepStale` unlink failure | MaskTests.swift:326-355 | defensive | Hard to force; the entry is re-checked before unlink |
| 38 | Runner.swift:486 | `writeAllowEntry` cannot open the allow file | MaskTests.swift:233-256 | none | Point `TMPDIR` at a regular file, assert nil and the message |
| 39 | Runner.swift:489 | `writeAllowEntry` short write | MaskTests.swift:233-256 | defensive | Needs a write seam |
| 40 | Runner.swift:13 | Generic `Options.parse` catch | RunnerTests.swift:284-294 | defensive | Every parse throw is a `UsageError`; add a seam only if one appears |
| 41 | Runner.swift:35 | `preconditionFailure` for a command handled above | none | defensive | Unreachable while the two switches agree |
| 42 | Runner.swift:44 | Clipboard nil-redactor backstop | ClipboardModeTests.swift:347-352 | defensive | The parser refuses `--raw` with `--clipboard`; needs a seam to reach |
| 43 | Runner.swift:674-680 | `runImages` generic catch for a non-PDF kind | RunnerTests.swift:132-144 | assert | Partly pinned: the over-cap test asserts the JSON `error` prefix `text file too large` and that stderr mentions `--text`; only the `<file>: ` prefix on the stderr line is unasserted |
| 44 | Output.swift:132 | `redactRefusal` `.unstableMask` | RedactCommandTests.swift:285-295 | none | Drive a scripted mask that keeps finding new text, assert the sentence |
| 45 | Output.swift:134 | `redactRefusal` `.verifyFailed` | RedactCommandTests.swift:285-295 | none | Drive a scripted pixel-check failure, assert the sentence |
| 46 | Output.swift:136 | `redactRefusal` `.metadataCheckFailed` | RedactCommandTests.swift:285-295 | none | Drive a copy that keeps a disallowed tag, assert the sentence |
| 47 | Output.swift:138 | `redactRefusal` `.noText` | RedactCommandTests.swift:285-295 | defensive | Unreachable from the CLI: `RedactPolicy.redact` and `.mask` both use `noText: .write` (`RedactDefaults.swift:50`, `:52`), so a photo with no text is written as `no_text` (RedactCommandTests.swift:318). Pin the sentence only in the direct table test (Follow-up 3) |
| 48 | Output.swift:148 | `redactSummary` dry-run head | RedactCommandPDFTests.swift:211-223 | assert | Assert `dry run, nothing written: N would be written` on stderr |
| 49 | Output.swift:149 | `redactSummary` skipped clause | RedactCommandTests.swift:380-390 | assert | Assert `, N skipped` in the summary line |
| 50 | Output.swift:150 | `redactSummary` dry-run metadata phrase | RedactCommandPDFTests.swift:211-223 | assert | Assert `metadata to remove from N` |
| 51 | Output.swift:169 | `json` UTF-8 conversion failure | RunnerTests.swift:684-706 | defensive | `JSONSerialization` always yields UTF-8; leave as a guard |

## Follow-ups

1. Add the four cheap end-to-end tests first: `mask` on a PDF, `mask` on an undecodable image, `--video` with a frame source that yields nothing, and `--cleanshot` with a temp home. Each closes a branch a user can hit with ordinary input.
2. Add one clipboard test per copied-file failure: locked PDF, text file named `.png`, blank copied image file (small and large), and the two `maskSource` reload failures. These need a loader seam for the reload cases.
3. Pin the `Output.redactRefusal` sentences with a direct table test over all five `RefusedReason` cases, as `OptionsTests` does for parser messages. It is cheaper than driving the engine for each reason.
4. Assert the `redactSummary` dry-run and skipped wording in the existing dry-run and clash tests. The branch already runs; only the assertion is missing.
5. Add a `--list-rules`, `--clipboard`, `--video` and `mask` case to the existing `Output.serialize` injection test so every `--json` emit site is shown to exit 1.
6. Add one `record` failure test by pointing `CHEAPSHOT_HOME` at a file, so the ledger-not-written warning is pinned.
7. No production change is implied. Every row is a missing assertion or a defensive branch; the messages and exit codes read correctly.
