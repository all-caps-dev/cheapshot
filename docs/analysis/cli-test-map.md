# CheapshotCLITests to CheapshotCLI source map

Advisory inventory (CHE-604). Read-only: no test or source file was changed. Every file in
`Tests/CheapshotCLITests` was read in full, and every file in `Sources/CheapshotCLI` was listed and
read to fix the line citations. Built on origin/main f9e4fb7c; every citation checked against the
current tree origin/main e5a2ec19 (an inventory, so there is no reviewed commit). Neither
`Sources/CheapshotCLI` nor `Tests/CheapshotCLITests` changed between the two: the read budget
change (#231, `CHEAPSHOT_READ_BUDGET`) touched `CheapshotCore`, the plugin hooks and their tests
(`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift`), not the CLI target.

## Summary

- 28 files in `Tests/CheapshotCLITests`: 25 `XCTestCase` test files and 3 test-support files
  (`LegacyCLI.swift`, `TestWatchdog.swift`, `VisionWarmUp.swift`). `RedactCommandPDFTests.swift`
  is an extension of `RedactCommandTests`, so the directory holds 24 distinct test classes.
- All six files in `Sources/CheapshotCLI` are covered by at least one test file:
  `CLIIO.swift`, `Options.swift`, `Output.swift`, `RedactCommand.swift`, `Runner.swift`,
  `Warm.swift`.
- Coverage is concentrated in two files: `Runner.swift` (driven by `RunnerTests.swift`,
  `PipelineParityTests.swift` and the clipboard tests) and `RedactCommand.swift` (driven by
  `RedactCommandTests.swift` and `RedactCommandPDFTests.swift`).
- Most tests reach `CheapshotCore` through the CLI entry points (`Pipeline`, `Redact`, `Masker`,
  `OCR`, `Ledger`, `ImageLoader`, `OutputNaming`). This map cites only the `Sources/CheapshotCLI`
  side, as the task asks; Core-side ownership belongs to `Tests/CheapshotCoreTests` and
  `Tests/CheapshotPortableTests`.
- The mapping was made by reading each test file and matching the symbols it calls against the
  declarations in `Sources/CheapshotCLI`; `@testable import CheapshotCLI` gives most tests direct
  access to internal helpers such as `CLI.lineJSON` and `CLI.redactResultJSON`.
- Related on main: `docs/analysis/test-gaps-cli-options.md` surveys option parsing and usage text against its
  tests; this file is the per-test-file map of the whole CLI target.

## Map

| Test file | What it exercises | Covered source file:line |
|---|---|---|
| `ChapterMidpointsTests.swift` | `Options.chapterMidpoints` usage errors and midpoint arithmetic, plus the `--chapters` flag path | `Sources/CheapshotCLI/Options.swift:99-118`, `Sources/CheapshotCLI/Options.swift:290-291` |
| `ClipboardModeTests.swift` | `--clipboard` read mode through `FakeClipboard`: file wins over Finder icon, change-count bracket, blank gates, rules mark | `Sources/CheapshotCLI/Runner.swift:797-917`, `Sources/CheapshotCLI/Options.swift:340-356`, `Sources/CheapshotCLI/CLIIO.swift:31` |
| `ClipboardOutTests.swift` | `--clipboard-out` write-back: masked PNG, redacted text for a copied PDF, change guard, JSON built before the write | `Sources/CheapshotCLI/Runner.swift:919-972`, `Sources/CheapshotCLI/Runner.swift:778-780`, `Sources/CheapshotCLI/Options.swift:351-358`, `Sources/CheapshotCLI/CLIIO.swift:31`, `Sources/CheapshotCLI/Output.swift:11-122`, `Sources/CheapshotCLI/Output.swift:156-171` |
| `ClipboardTests.swift` | `CLIIO.clipboard` seam, `CLIIO.standard`, `standardClipboard`, and `PasteboardClipboard` behavior; defines `FakeClipboard` | `Sources/CheapshotCLI/CLIIO.swift:31`, `Sources/CheapshotCLI/CLIIO.swift:88-111` |
| `JSONNonFiniteTests.swift` | `CLI.maskBoxesJSON`, `CLI.lineJSON(alreadyRedacted:)`, `jsonConfidence` and `jsonBBox` on non-finite input | `Sources/CheapshotCLI/Runner.swift:160-199`, `Sources/CheapshotCLI/Output.swift:167-171` |
| `LedgerMigrateResumeCLITests.swift` | `--ledger --migrate` resume, marker handling, already-present and dropped line counts | `Sources/CheapshotCLI/Runner.swift:255-286` |
| `LedgerViaTests.swift` | `--via` parse and refusal; `via` on the ledger line; `saved_real`, `saved_alongside`, `percent_real` | `Sources/CheapshotCLI/Options.swift:271-280`, `Sources/CheapshotCLI/Options.swift:360-361`, `Sources/CheapshotCLI/Runner.swift:243-253`, `Sources/CheapshotCLI/Runner.swift:289-316` |
| `LegacyCLI.swift` | Frozen copy of the image, PDF, text and `--newest` pipeline, used as the "before" side of `PipelineParityTests`; not a test class | `Sources/CheapshotCLI/Runner.swift:598-738` (reimplemented), `Sources/CheapshotCLI/Runner.swift:53-69`, `Sources/CheapshotCLI/Output.swift:167-171` |
| `LineJSONEdgeTests.swift` | `CLI.lineJSON(alreadyRedacted:)` and `jsonBBox` with NaN, infinity and huge finite edges | `Sources/CheapshotCLI/Runner.swift:160-187` |
| `MaskTests.swift` | `cheapshot mask` end to end: painting, EXIF orientations, allow hash, private folder, stale sweep, blank gates, scripted OCR seam | `Sources/CheapshotCLI/Runner.swift:521-594`, `Sources/CheapshotCLI/Runner.swift:400-491`, `Sources/CheapshotCLI/Runner.swift:498-519`, `Sources/CheapshotCLI/Runner.swift:769-771`, `Sources/CheapshotCLI/Options.swift:125-178` |
| `OptionsMaskParseTests.swift` | `Options.parseMask` fields and usage messages | `Sources/CheapshotCLI/Options.swift:125-178`, `Sources/CheapshotCLI/Options.swift:191` |
| `OptionsTests.swift` | `Options.parse`, `parsePages`, `parseTimestamp`, `chapterMidpoints`, `parseRedact`, `RulesMark` | `Sources/CheapshotCLI/Options.swift:65-118`, `Sources/CheapshotCLI/Options.swift:180-375`, `Sources/CheapshotCLI/Options.swift:380-404`, `Sources/CheapshotCLI/Options.swift:420-650` |
| `PipelineParityTests.swift` | Byte-identical comparison of the frozen CLI and `CLI.run` for images, PDFs, text, `--newest` and rules | `Sources/CheapshotCLI/Runner.swift:7-49`, `Sources/CheapshotCLI/Runner.swift:53-69`, `Sources/CheapshotCLI/Runner.swift:598-738`, `Sources/CheapshotCLI/Output.swift:167-171` |
| `PrivateFileFlagsTests.swift` | `CLI.privateFileFlags` and the guards `writePrivateFile` relies on | `Sources/CheapshotCLI/Runner.swift:425-438` |
| `PrivateFileWriteTests.swift` | `CLI.writePrivateFile` mode 0600, `O_EXCL`, symlink refusal, missing parent | `Sources/CheapshotCLI/Runner.swift:429-438` |
| `RedactCommandPDFTests.swift` | `redact` PDF path: naming, page flags, progress lines, JSON row, failure words, help text | `Sources/CheapshotCLI/RedactCommand.swift:93-222`, `Sources/CheapshotCLI/RedactCommand.swift:141-143`, `Sources/CheapshotCLI/RedactCommand.swift:309-325`, `Sources/CheapshotCLI/RedactCommand.swift:611-632`, `Sources/CheapshotCLI/Options.swift:577-608`, `Sources/CheapshotCLI/Output.swift:93-110` |
| `RedactCommandTests.swift` | `redact` batch loop: statuses, exit precedence, clash policies, publish checks, JSON shape, ledger, escaped paths, allow non-writes | `Sources/CheapshotCLI/RedactCommand.swift:93-222`, `Sources/CheapshotCLI/RedactCommand.swift:226-230`, `Sources/CheapshotCLI/RedactCommand.swift:260-397`, `Sources/CheapshotCLI/RedactCommand.swift:482-497`, `Sources/CheapshotCLI/RedactCommand.swift:512-557`, `Sources/CheapshotCLI/RedactCommand.swift:611-666`, `Sources/CheapshotCLI/Runner.swift:470-491`, `Sources/CheapshotCLI/CLIIO.swift:71-86`, `Sources/CheapshotCLI/Output.swift:128-171` |
| `RulesFlagsTests.swift` | Rules file v2 flags, weakened-run marks, `--list-rules`, toggle policy | `Sources/CheapshotCLI/Runner.swift:83-153`, `Sources/CheapshotCLI/Options.swift:266-269`, `Sources/CheapshotCLI/Options.swift:325-336`, `Sources/CheapshotCLI/Options.swift:380-404` |
| `RunnerTests.swift` | `CLI.run` across file, text, video, ledger, allow, mask and note-passthrough commands; JSON builders, stats and ledger reports | `Sources/CheapshotCLI/Runner.swift:7-49`, `Sources/CheapshotCLI/Runner.swift:53-69`, `Sources/CheapshotCLI/Runner.swift:160-235`, `Sources/CheapshotCLI/Runner.swift:243-325`, `Sources/CheapshotCLI/Runner.swift:354-395`, `Sources/CheapshotCLI/Runner.swift:598-738`, `Sources/CheapshotCLI/Runner.swift:991-1034`, `Sources/CheapshotCLI/Output.swift:156-171` |
| `ScratchPathTests.swift` | `allowFile`, `scratchURL`, `defaultMaskURL`, `absolutePath`, and the allow and sweep constants | `Sources/CheapshotCLI/Runner.swift:332-338`, `Sources/CheapshotCLI/Runner.swift:457-460`, `Sources/CheapshotCLI/Runner.swift:498-519` |
| `StdinDecodeTests.swift` | `--text -` raw stdin decoding, read errors, `CLIIO.readStdinData` seam | `Sources/CheapshotCLI/Runner.swift:598-611`, `Sources/CheapshotCLI/CLIIO.swift:12-18`, `Sources/CheapshotCLI/CLIIO.swift:88-101` |
| `StripMetadataTests.swift` | `allow` stripped copy, `strippedExtensions`, private folder, stale sweep, orientation | `Sources/CheapshotCLI/Runner.swift:344-352`, `Sources/CheapshotCLI/Runner.swift:354-395`, `Sources/CheapshotCLI/Runner.swift:400-491`, `Sources/CheapshotCLI/Options.swift:185-190` |
| `TestWatchdog.swift` | Test-only deadline helper; no production source | none in `Sources/CheapshotCLI` (used by `Tests/CheapshotCLITests/PipelineParityTests.swift:128-148`) |
| `TestWatchdogTests.swift` | Test-only helper behavior: fires once, cancels, and its bound | `Tests/CheapshotCLITests/TestWatchdog.swift:13-37` |
| `UsageReverseDriftTests.swift` | `Output.usage` coverage of every flag the parser accepts, with `Options.swift` read from disk | `Sources/CheapshotCLI/Output.swift:11-122`, `Sources/CheapshotCLI/Options.swift:180-375`, `Sources/CheapshotCLI/Options.swift:406` |
| `UsageTextTests.swift` | `Output.usage` shape and flag and subcommand containment, tied back to the parser | `Sources/CheapshotCLI/Output.swift:11-122`, `Sources/CheapshotCLI/Options.swift:180-375` |
| `VisionWarmUp.swift` | Test-only Vision warm-up gate; no production source | none in `Sources/CheapshotCLI` (calls `CheapshotCore` `WarmUp.run`) |
| `WarmTests.swift` | `Warm.run` argument refusal, exit codes 0, 2 and 3, and the CLI dispatch to `warm` | `Sources/CheapshotCLI/Warm.swift:15-22`, `Sources/CheapshotCLI/Runner.swift:9`, `Sources/CheapshotCLI/CLIIO.swift:41-52` |

## Source files with no test file

None. All six files in `Sources/CheapshotCLI` are exercised by at least one test file.

| Source file | Test files that cover it |
|---|---|
| `Sources/CheapshotCLI/CLIIO.swift` | `ClipboardTests.swift`, `StdinDecodeTests.swift`, `ClipboardModeTests.swift`, `ClipboardOutTests.swift`, `RedactCommandTests.swift`, `WarmTests.swift`, and every test that builds a `CLIIO` |
| `Sources/CheapshotCLI/Options.swift` | `OptionsTests.swift`, `OptionsMaskParseTests.swift`, `ChapterMidpointsTests.swift`, `RulesFlagsTests.swift`, `UsageReverseDriftTests.swift`, `UsageTextTests.swift` |
| `Sources/CheapshotCLI/Output.swift` | `UsageTextTests.swift`, `UsageReverseDriftTests.swift`, `RunnerTests.swift`, `RedactCommandTests.swift`, `RedactCommandPDFTests.swift`, `ClipboardOutTests.swift`, `JSONNonFiniteTests.swift`, `PipelineParityTests.swift` |
| `Sources/CheapshotCLI/RedactCommand.swift` | `RedactCommandTests.swift`, `RedactCommandPDFTests.swift` |
| `Sources/CheapshotCLI/Runner.swift` | `RunnerTests.swift`, `PipelineParityTests.swift`, `ClipboardModeTests.swift`, `ClipboardOutTests.swift`, `MaskTests.swift`, `StripMetadataTests.swift`, `ScratchPathTests.swift`, `LedgerViaTests.swift`, `LedgerMigrateResumeCLITests.swift`, `WarmTests.swift`, and others |
| `Sources/CheapshotCLI/Warm.swift` | `WarmTests.swift` |

The three test-support files have no production counterpart by design: `LegacyCLI.swift` is a
frozen copy of `Runner.swift` kept only as the parity "before" side (its header says it is deleted
after v0.7.0), `TestWatchdog.swift` bounds parity runs, and `VisionWarmUp.swift` warms Vision for
the test process.

## Follow-ups

These are coverage gaps, not defects; nothing here was changed by this inventory.

1. `CLI.ffmpegTranscriber` (`Sources/CheapshotCLI/Runner.swift:985-989`) has no direct test.
   `RunnerTests.swift` and `PipelineParityTests.swift` pass a stub transcriber to `CLI.runVideo`,
   so the real ffmpeg-backed construction is only reached by an end-to-end run outside this
   directory.
2. `CLI.cleanshotDir` (`Sources/CheapshotCLI/Runner.swift:1052-1054`) has no test. `--cleanshot`
   parsing is covered in `OptionsTests.swift`, but the CleanShot export folder lookup and the
   `~/Desktop` fallback are not asserted.
3. `CLIIO.foregroundTerminal` (`Sources/CheapshotCLI/CLIIO.swift:114-118`) has no direct test.
   `RunnerTests.testAllowRefusedWithoutATerminal` drives `isInteractive: false`, which covers the
   refusal path but not the terminal detection itself.
4. Four of the five `Output.redactRefusal` sentences have no assertion in this directory:
   `unstableMask`, `verifyFailed`, `metadataCheckFailed` and `noText`
   (`Sources/CheapshotCLI/Output.swift:132-139`). The first three reasons are pinned on the engine
   side (`Tests/CheapshotPortableTests/RedactOutcomeTests.swift:70-72`); in the CLI only the
   `unread` refusal is checked, by its reason and the trailing "nothing was written"
   (`Tests/CheapshotCLITests/RedactCommandTests.swift:292-293`).
5. `CLI.stableSpelling` (`Sources/CheapshotCLI/RedactCommand.swift:563-570`) is exercised only
   indirectly by `RedactCommandTests.testOutDirSpellingIsTheSameForEveryRow`; the `/private` to
   short-spelling collapse has no direct unit test.
6. `CLI.resolvedPath` (`Sources/CheapshotCLI/RedactCommand.swift:501-505`) and
   `CLI.missingFolders` (`Sources/CheapshotCLI/RedactCommand.swift:597-607`) are reached only
   through `uniqueInputs` and the publish path; neither has a focused test.
7. The real `PasteboardClipboard` integration tests in `ClipboardTests.swift` skip with a printed
   reason on a headless runner (`privatePasteboard()`), so pasteboard behavior is unverified on
   machines without a pasteboard server.
8. `LegacyCLI.swift` duplicates `Runner.swift` by design. When it is deleted after v0.7.0,
   `PipelineParityTests.swift` goes with it, and this map should be updated in the same change.
