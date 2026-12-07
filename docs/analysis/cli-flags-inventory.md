# CLI flags inventory: Options.swift

Read-only inventory of every subcommand and flag handled by `Sources/CheapshotCLI/Options.swift`, with the test in `Tests/CheapshotCLITests` that reaches each parser branch. No source or test file was changed. Built on origin/main f9e4fb7c; every citation is checked against the current tree origin/main e5a2ec19 (`Options.swift` and `Tests/CheapshotCLITests` are unchanged between the two). `docs/analysis/test-gaps-cli-options.md` already maps flags to tests at a coarser grain (grouped rows) and covers error messages and the runner; this file is the per-parser, per-flag table that file does not have.

## Summary

- `Options.swift` has three parser surfaces: `Options.parse` (the main parser, lines 180-375), `Options.parseMask` (125-178) and `Options.parseRedact` (482-650). The redact parser also has a rejection map (`redactRejected`, 442-459) and a not-yet set (`redactNotYet`, 470).
- 45 distinct tokens: 3 subcommands (`allow`, `mask`, `redact`) and 42 flags. A fourth subcommand, `warm`, is dispatched in `Sources/CheapshotCLI/Runner.swift:9` before `Options.parse` runs, so it is outside this file's parser and this table (its arguments are tested at `Tests/CheapshotCLITests/WarmTests.swift:31`). The table below has 71 rows because 25 rows repeat a token in a second or third parser (22 distinct tokens; `--json`, `--rules` and `--min-conf` appear in all three parsers, so 19 + 3 x 2 = 25), and one row covers the default files mode, which has no flag token.
- Every flag token has at least one test that reaches its branch. The weakest coverage is `--no-text-files`: its only parsing test goes through `CLI.run` end to end (`RunnerTests.swift:177`), not a direct `Options.parse` assertion.
- The 13 flags in `redactRejected` that belong to other modes are driven by one table at `OptionsTests.swift:375-396`; each row is cited below and the shared parse call is `OptionsTests.swift:392`.
- The two clipboard flags in `redactRejected` are driven by the loop at `OptionsTests.swift:657-661`.
- `--preset` has three behaviors: accepted by the main parser, refused by `mask`, and refused by `redact` as not available yet. All three are tested.

## Flags

| Token | Kind | Parser | Source | Test that parses it |
|---|---|---|---|---|
| `-h` | flag | main | `Sources/CheapshotCLI/Options.swift:183` | `Tests/CheapshotCLITests/OptionsTests.swift:7` (testEmptyAndHelpAndVersion) |
| `--help` | flag | main | `Sources/CheapshotCLI/Options.swift:183` | `Tests/CheapshotCLITests/OptionsTests.swift:8` (testEmptyAndHelpAndVersion) |
| `--version` | flag | main | `Sources/CheapshotCLI/Options.swift:184` | `Tests/CheapshotCLITests/OptionsTests.swift:9` (testEmptyAndHelpAndVersion) |
| `allow` | subcommand | main | `Sources/CheapshotCLI/Options.swift:185-189` | `Tests/CheapshotCLITests/OptionsTests.swift:94` (testAllowForms) |
| `mask` | subcommand | main | `Sources/CheapshotCLI/Options.swift:191` | `Tests/CheapshotCLITests/OptionsMaskParseTests.swift:21` (testMaskDefaults) |
| `redact` | subcommand | main | `Sources/CheapshotCLI/Options.swift:192` | `Tests/CheapshotCLITests/OptionsTests.swift:286` (testRedactIsWiredIntoParse) |
| `--note-passthrough` | flag | main | `Sources/CheapshotCLI/Options.swift:193-199` | `Tests/CheapshotCLITests/OptionsTests.swift:100` (testAllowForms) |
| `--raw` | flag | main | `Sources/CheapshotCLI/Options.swift:251` | `Tests/CheapshotCLITests/OptionsTests.swift:13` (testFilesAndFlags) |
| `--json` | flag | main | `Sources/CheapshotCLI/Options.swift:252` | `Tests/CheapshotCLITests/OptionsTests.swift:13` (testFilesAndFlags) |
| `--stats` | flag | main | `Sources/CheapshotCLI/Options.swift:253` | `Tests/CheapshotCLITests/OptionsTests.swift:13` (testFilesAndFlags) |
| `--no-ledger` | flag | main | `Sources/CheapshotCLI/Options.swift:254` | `Tests/CheapshotCLITests/OptionsTests.swift:13` (testFilesAndFlags) |
| `--force-ocr` | flag | main | `Sources/CheapshotCLI/Options.swift:255` | `Tests/CheapshotCLITests/OptionsTests.swift:161` (testForceOCR) |
| `--ledger` | flag | main | `Sources/CheapshotCLI/Options.swift:256` | `Tests/CheapshotCLITests/OptionsTests.swift:70` (testLedgerForms) |
| `--migrate` | flag | main | `Sources/CheapshotCLI/Options.swift:257` | `Tests/CheapshotCLITests/OptionsTests.swift:72` (testLedgerForms) |
| `--by-mode` | flag | main | `Sources/CheapshotCLI/Options.swift:258` | `Tests/CheapshotCLITests/OptionsTests.swift:74` (testLedgerForms) |
| `--by-session` | flag | main | `Sources/CheapshotCLI/Options.swift:259` | `Tests/CheapshotCLITests/OptionsTests.swift:75` (testLedgerForms) |
| `--days` | flag | main | `Sources/CheapshotCLI/Options.swift:260` | `Tests/CheapshotCLITests/OptionsTests.swift:73` (testLedgerForms) |
| `--min-conf` | flag | main | `Sources/CheapshotCLI/Options.swift:261` | `Tests/CheapshotCLITests/OptionsTests.swift:32` (testMinConfNeedsAValue) |
| `--scene` | flag | main | `Sources/CheapshotCLI/Options.swift:262` | `Tests/CheapshotCLITests/OptionsTests.swift:55` (testVideoOptions) |
| `--max-frames` | flag | main | `Sources/CheapshotCLI/Options.swift:263` | `Tests/CheapshotCLITests/OptionsTests.swift:55` (testVideoOptions) |
| `--dedupe` | flag | main | `Sources/CheapshotCLI/Options.swift:264` | `Tests/CheapshotCLITests/OptionsTests.swift:55` (testVideoOptions) |
| `--rules` | flag | main | `Sources/CheapshotCLI/Options.swift:265` | `Tests/CheapshotCLITests/OptionsTests.swift:150` (testRulesAndPages) |
| `--preset` | flag | main | `Sources/CheapshotCLI/Options.swift:266` | `Tests/CheapshotCLITests/RulesFlagsTests.swift:327` (testOptionsParse) |
| `--all-rules` | flag | main | `Sources/CheapshotCLI/Options.swift:267` | `Tests/CheapshotCLITests/RulesFlagsTests.swift:327` (testOptionsParse) |
| `--no-text-files` | flag | main | `Sources/CheapshotCLI/Options.swift:268` | `Tests/CheapshotCLITests/RunnerTests.swift:177` (testNoTextFilesKeepsTextOutOfTheFileLane, through CLI.run) |
| `--list-rules` | flag | main | `Sources/CheapshotCLI/Options.swift:269` | `Tests/CheapshotCLITests/RulesFlagsTests.swift:330` (testOptionsParse) |
| `--session` | flag | main | `Sources/CheapshotCLI/Options.swift:270` | `Tests/CheapshotCLITests/OptionsTests.swift:86` (testLedgerForms) |
| `--via` | flag | main | `Sources/CheapshotCLI/Options.swift:271-279` | `Tests/CheapshotCLITests/LedgerViaTests.swift:75` (testViaParsesEachAllowedValue) |
| `--pages` | flag | main | `Sources/CheapshotCLI/Options.swift:280` | `Tests/CheapshotCLITests/OptionsTests.swift:150` (testRulesAndPages) |
| `--text` | flag | main | `Sources/CheapshotCLI/Options.swift:281` | `Tests/CheapshotCLITests/OptionsTests.swift:63` (testTextMode) |
| `--video` | flag | main | `Sources/CheapshotCLI/Options.swift:282` | `Tests/CheapshotCLITests/OptionsTests.swift:55` (testVideoOptions) |
| `--clipboard` | flag | main | `Sources/CheapshotCLI/Options.swift:283` | `Tests/CheapshotCLITests/OptionsTests.swift:666` (testRedactRefusesClipboardFlags); `ClipboardModeTests.swift:355` (testParseGivesTheClipboardCommandWithRedactionOn) |
| `--clipboard-out` | flag | main | `Sources/CheapshotCLI/Options.swift:284` | `Tests/CheapshotCLITests/OptionsTests.swift:667` (testRedactRefusesClipboardFlags); `ClipboardOutTests.swift:351` (testMinConfCanBeRaised) |
| `--frames-at` | flag | main | `Sources/CheapshotCLI/Options.swift:285` | `Tests/CheapshotCLITests/OptionsTests.swift:165` (testFramesAtParsesSecondsAndClockForms) |
| `--chapters` | flag | main | `Sources/CheapshotCLI/Options.swift:290` | `Tests/CheapshotCLITests/OptionsTests.swift:202` (testChaptersYieldsMidpoints) |
| `--newest` | flag | main | `Sources/CheapshotCLI/Options.swift:292` | `Tests/CheapshotCLITests/OptionsTests.swift:43` (testNewestForms) |
| `--cleanshot` | flag | main | `Sources/CheapshotCLI/Options.swift:301` | `Tests/CheapshotCLITests/OptionsTests.swift:50` (testCleanshotForms) |
| `--out` | flag | mask | `Sources/CheapshotCLI/Options.swift:139` | `Tests/CheapshotCLITests/OptionsMaskParseTests.swift:32` (testMaskAcceptsOutAndFlags) |
| `--json` | flag | mask | `Sources/CheapshotCLI/Options.swift:151` | `Tests/CheapshotCLITests/OptionsMaskParseTests.swift:33` (testMaskAcceptsOutAndFlags) |
| `--rules` | flag | mask | `Sources/CheapshotCLI/Options.swift:152` | `Tests/CheapshotCLITests/OptionsMaskParseTests.swift:33` (testMaskAcceptsOutAndFlags) |
| `--all-rules` | flag | mask | `Sources/CheapshotCLI/Options.swift:153` | `Tests/CheapshotCLITests/OptionsMaskParseTests.swift:33` (testMaskAcceptsOutAndFlags); `RulesFlagsTests.swift:345` |
| `--min-conf` | flag | mask | `Sources/CheapshotCLI/Options.swift:154` | `Tests/CheapshotCLITests/OptionsMaskParseTests.swift:33` (testMaskAcceptsOutAndFlags) |
| `--out-dir` | flag | redact | `Sources/CheapshotCLI/Options.swift:515` | `Tests/CheapshotCLITests/OptionsTests.swift:286` (testRedactIsWiredIntoParse); `OptionsTests.swift:334` |
| `--beside` | flag | redact | `Sources/CheapshotCLI/Options.swift:532` | `Tests/CheapshotCLITests/OptionsTests.swift:321` (testRedactParsesEveryFlagInTheTable) |
| `--on-clash` | flag | redact | `Sources/CheapshotCLI/Options.swift:533` | `Tests/CheapshotCLITests/OptionsTests.swift:334` (testRedactParsesEveryFlagInTheTable); `OptionsTests.swift:431` |
| `--rules` | flag | redact | `Sources/CheapshotCLI/Options.swift:544` | `Tests/CheapshotCLITests/OptionsTests.swift:334` (testRedactParsesEveryFlagInTheTable) |
| `--min-conf` | flag | redact | `Sources/CheapshotCLI/Options.swift:551` | `Tests/CheapshotCLITests/OptionsTests.swift:334` (testRedactParsesEveryFlagInTheTable); `OptionsTests.swift:408` |
| `--quality` | flag | redact | `Sources/CheapshotCLI/Options.swift:567` | `Tests/CheapshotCLITests/OptionsTests.swift:334` (testRedactParsesEveryFlagInTheTable); `OptionsTests.swift:423` |
| `--pages` | flag | redact | `Sources/CheapshotCLI/Options.swift:577` | `Tests/CheapshotCLITests/OptionsTests.swift:467` (testRedactPDFFlags) |
| `--max-pages` | flag | redact | `Sources/CheapshotCLI/Options.swift:588` | `Tests/CheapshotCLITests/OptionsTests.swift:467` (testRedactPDFFlags) |
| `--dpi` | flag | redact | `Sources/CheapshotCLI/Options.swift:598` | `Tests/CheapshotCLITests/OptionsTests.swift:467` (testRedactPDFFlags) |
| `--dry-run` | flag | redact | `Sources/CheapshotCLI/Options.swift:609` | `Tests/CheapshotCLITests/OptionsTests.swift:334` (testRedactParsesEveryFlagInTheTable) |
| `--json` | flag | redact | `Sources/CheapshotCLI/Options.swift:610` | `Tests/CheapshotCLITests/OptionsTests.swift:334` (testRedactParsesEveryFlagInTheTable) |
| `--no-ledger` | flag | redact | `Sources/CheapshotCLI/Options.swift:611` | `Tests/CheapshotCLITests/OptionsTests.swift:334` (testRedactParsesEveryFlagInTheTable) |
| `--raw` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:443` | `Tests/CheapshotCLITests/OptionsTests.swift:376` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--text` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:444` | `Tests/CheapshotCLITests/OptionsTests.swift:377` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--video` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:445` | `Tests/CheapshotCLITests/OptionsTests.swift:378` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--frames-at` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:446` | `Tests/CheapshotCLITests/OptionsTests.swift:379` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--chapters` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:447` | `Tests/CheapshotCLITests/OptionsTests.swift:380` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--scene` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:448` | `Tests/CheapshotCLITests/OptionsTests.swift:381` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--max-frames` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:449` | `Tests/CheapshotCLITests/OptionsTests.swift:382` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--dedupe` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:450` | `Tests/CheapshotCLITests/OptionsTests.swift:383` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--ledger` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:451` | `Tests/CheapshotCLITests/OptionsTests.swift:384` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--newest` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:452` | `Tests/CheapshotCLITests/OptionsTests.swift:385` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--cleanshot` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:453` | `Tests/CheapshotCLITests/OptionsTests.swift:386` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--force-ocr` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:454` | `Tests/CheapshotCLITests/OptionsTests.swift:387` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--stats` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:455` | `Tests/CheapshotCLITests/OptionsTests.swift:388` (testRedactRejectsOtherModesFlagByFlag, parsed by the loop at 392) |
| `--clipboard` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:457` | `Tests/CheapshotCLITests/OptionsTests.swift:659` (testRedactRefusesClipboardFlags) |
| `--clipboard-out` | flag, refused | redact | `Sources/CheapshotCLI/Options.swift:458` | `Tests/CheapshotCLITests/OptionsTests.swift:659` (testRedactRefusesClipboardFlags) |
| `--preset` | flag, not yet | redact | `Sources/CheapshotCLI/Options.swift:470` | `Tests/CheapshotCLITests/OptionsTests.swift:451` (testRedactNotYetFlagsSayNotAvailable) |
| (none) | default files mode | main | `Sources/CheapshotCLI/Options.swift:372-373` | `Tests/CheapshotCLITests/OptionsTests.swift:13` (testFilesAndFlags) |

## Flags with no parsing test

Strictly, none: every token in the table reaches a parser branch in a test. Two coverage notes:

- `--no-text-files` has no direct `Options.parse` assertion. The only test that parses it is `RunnerTests.swift:177`, which calls `CLI.run`, and `CLI.run` parses at `Sources/CheapshotCLI/Runner.swift:11`. The parsed field (`textFiles == false`) is never asserted directly.
- `--clipboard` and `--clipboard-out` in the redact parser are covered by one loop over both flags (`OptionsTests.swift:657-661`), not a dedicated assertion per flag. The main parser's handling of each is asserted separately (`OptionsTests.swift:666-667`).

The `--` terminator is not a flag. Its behavior is tested at `OptionsTests.swift:221` and `OptionsTests.swift:437`, including that a flag-looking token after it is a file.

## Follow-ups

1. Add a direct `Options.parse` test for `--no-text-files` that asserts `textFiles == false`. In `redact` it falls through to `redact: unknown option --no-text-files` at `Sources/CheapshotCLI/Options.swift:613`, still a usage error (exit 2). It is not alone: `--session`, `--via`, `--all-rules`, `--list-rules`, `--migrate`, `--days`, `--by-mode` and `--by-session` also have no entry in `redactRejected` (`Sources/CheapshotCLI/Options.swift:442-459`) and get the same generic message, so a named refusal for them is optional tidying, not a gap unique to this flag.
2. Extend `UsageReverseDriftTests.parsedFlags` past the `// MARK: - cheapshot redact` cut-off (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:28-29`, MARK at `Sources/CheapshotCLI/Options.swift:406`). As written, a redact flag the parser accepts but `Output.usage()` never names is not caught. The test's comment (`UsageReverseDriftTests.swift:25-27`) says the redact parser is not wired yet and its flags are documented nowhere, but both are stale: `redact` is wired at `Sources/CheapshotCLI/Options.swift:192` and the usage text documents its flags (`Sources/CheapshotCLI/Output.swift:93-107`). `testExtractorFindsWiredFlagsOnly` (`UsageReverseDriftTests.swift:60-62`) asserts the redact flags stay out, so it has to change in the same edit. This can be done now.
3. Add the missing tokens to `UsageTextTests.required` (`Tests/CheapshotCLITests/UsageTextTests.swift:13-20`). Today that list omits `--out-dir`, `--beside`, `--on-clash`, `--quality`, `--max-pages`, `--dpi`, `--dry-run`, `--no-text-files`, `-h`, `--help` and the `redact` subcommand, all of which the usage text already names, so they can be added now.
4. `--preset` is refused by `mask` (`RulesFlagsTests.swift:346`) and by `redact` (`OptionsTests.swift:451`) for different reasons. If presets become available in `redact`, move the token from `redactNotYet` to the switch and add a parse test for the value.
5. Twenty-two tokens are handled by more than one parser (`--json`, `--rules`, `--min-conf`, `--all-rules`, `--preset`, `--pages`, `--no-ledger`, `--text`, `--video`, `--frames-at`, `--chapters`, `--scene`, `--max-frames`, `--dedupe`, `--ledger`, `--newest`, `--cleanshot`, `--force-ocr`, `--stats`, `--clipboard`, `--clipboard-out`, `--raw`). A rename has to be checked in every parser and in `redactRejected`; a test that walks the switch labels and the rejection map together would catch a miss.
6. `mask` accepts `--all-rules` and it changes nothing (`Options.swift:153`, comment at 121-122). `RulesFlagsTests.swift:353` pins that the toggle policy is `.allRules` with and without the flag, and the parsed field is asserted directly too (`RulesFlagsTests.swift:345`, `OptionsMaskParseTests.swift:37`). Nothing to add; noted for completeness.
