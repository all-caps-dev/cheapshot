# Test gaps: CLI option parsing and usage text

Read-only analysis. No source or test file was changed, and no test was run.
Scope: `Sources/CheapshotCLI/Options.swift` and `Sources/CheapshotCLI/Runner.swift`, matched against `Tests/CheapshotCLITests` by grep.
Tree: current tree origin/main 6f0ac742 (a test-gap inventory, so there is no reviewed commit). Line numbers are checked against that tree.

## Summary

Every flag and subcommand in the two files is named by at least one test, and every exit code the CLI can return (0, 1, 2, 3) is exercised somewhere. The gaps are almost all in the wording of error messages and in the runner's failure branches, not in the flags themselves.

Counts from the grep pass:

| Area | Total items | Named by a test | Not named by a test |
|---|---|---|---|
| Flags and subcommands (main, mask, redact), as table rows | 43 | 43 | 0 |
| `Options.parse` error messages | 34 | 21 | 13 |
| `Runner.swift` error and exit paths | 44 | 27 | 17 |

The counts are the builder's grep tally, adjusted only for what the review changed. The flag row counts table rows: one row groups twelve `redact` flags and one groups fifteen rejected flags. The message row includes the review's move of `Options.swift:322` to Covered (it is pinned at `OptionsTests.swift:238-248`; the builder had 20 and 14). In the Runner row, the 17 are the `Runner.swift` lines with no test; `## Not covered` lists 19, because it also keeps the two partly covered items (1 and 5).

The highest-risk gaps are the first failures of `mask` (a PDF handed to it and an undecodable image have no test; a missing file is run but its message and exit code are not asserted) and the video "no frames extracted" exit, because each is a path a user or the Read hook can hit and no test pins its message or code.

## Covered

Flags and subcommands. Each is parsed by a test, and the parse result is asserted.

| Flag or subcommand | Source | Test |
|---|---|---|
| `-h`, `--help` | Options.swift:183 | OptionsTests.swift:5-10 |
| `--version` | Options.swift:184 | OptionsTests.swift:9 |
| `allow` | Options.swift:185-190 | OptionsTests.swift:93-101, RunnerTests.swift:886-904 |
| `mask` | Options.swift:191 | OptionsMaskParseTests.swift:20-110 |
| `redact` | Options.swift:192 | OptionsTests.swift:285-300 |
| `--note-passthrough` | Options.swift:193-198 | RunnerTests.swift:1054-1071 |
| `--raw` | Options.swift:251 | OptionsTests.swift:13-16 |
| `--json` | Options.swift:252 | OptionsTests.swift:13-16 |
| `--stats` | Options.swift:253 | OptionsTests.swift:13-16, RunnerTests.swift:212-241 |
| `--no-ledger` | Options.swift:254 | OptionsTests.swift:13-16 |
| `--force-ocr` | Options.swift:255 | OptionsTests.swift:159-162 |
| `--ledger` | Options.swift:256 | OptionsTests.swift:69-91 |
| `--migrate` | Options.swift:257 | OptionsTests.swift:72 |
| `--by-mode` | Options.swift:258 | OptionsTests.swift:74-78 |
| `--by-session` | Options.swift:259 | OptionsTests.swift:75-78 |
| `--days` | Options.swift:260 | OptionsTests.swift:73, 90 |
| `--min-conf` | Options.swift:261 | OptionsTests.swift:31-40, 103-132 |
| `--scene` | Options.swift:262 | OptionsTests.swift:54-60, 121 |
| `--max-frames` | Options.swift:263 | OptionsTests.swift:54-60, 110-113 |
| `--dedupe` | Options.swift:264 | OptionsTests.swift:54-60, 120, 127-128 |
| `--rules` | Options.swift:265 | OptionsTests.swift:149-152, RunnerTests.swift:347-358 |
| `--preset` | Options.swift:266 | RulesFlagsTests.swift:326-327 |
| `--all-rules` | Options.swift:267 | RulesFlagsTests.swift:327-329 |
| `--no-text-files` | Options.swift:268 | RunnerTests.swift:174-200 |
| `--list-rules` | Options.swift:269 | RulesFlagsTests.swift:245-322 |
| `--session` | Options.swift:270 | RunnerTests.swift:979-1007 |
| `--via` | Options.swift:271-279 | LedgerViaTests.swift:73-118 |
| `--pages` | Options.swift:280 | OptionsTests.swift:149-156, RunnerTests.swift:551 |
| `--text` | Options.swift:281 | OptionsTests.swift:62-67 |
| `--video` | Options.swift:282 | OptionsTests.swift:54-60 |
| `--clipboard` | Options.swift:283 | ClipboardModeTests.swift:322-360 |
| `--clipboard-out` | Options.swift:284 | ClipboardOutTests.swift:339-360 |
| `--frames-at` | Options.swift:285-289 | OptionsTests.swift:164-180 |
| `--chapters` | Options.swift:290-291 | OptionsTests.swift:193-217, ChapterMidpointsTests.swift:35-54 |
| `--newest` | Options.swift:292-300 | OptionsTests.swift:42-47 |
| `--cleanshot` | Options.swift:301-304 | OptionsTests.swift:49-52 |
| `mask --out` | Options.swift:139-150 | OptionsMaskParseTests.swift:30-55 |
| `mask --rules` | Options.swift:152 | OptionsMaskParseTests.swift:33, 57-60 |
| `mask --all-rules` | Options.swift:153 | OptionsMaskParseTests.swift:33-38 |
| `mask --min-conf` | Options.swift:154-164 | OptionsMaskParseTests.swift:67-72 |
| `redact --out-dir`, `--beside`, `--on-clash`, `--rules`, `--min-conf`, `--quality`, `--pages`, `--max-pages`, `--dpi`, `--dry-run`, `--json`, `--no-ledger` | Options.swift:515-611 | OptionsTests.swift:319-497 |
| `redact` rejected flags (15 entries) | Options.swift:442-459 | OptionsTests.swift:373-400, 657-670 |
| `redact --preset` (not yet) | Options.swift:470 | OptionsTests.swift:450-452 |

Error messages and exit paths that a test names.

| Source | Message or path | Test |
|---|---|---|
| Options.swift:69 | `--pages` parse error via redact | OptionsTests.swift:486-488 |
| Options.swift:78-89 | `--frames-at: not a timestamp` | OptionsTests.swift:170-180 |
| Options.swift:101-108 | `--chapters` read, JSON and empty errors | ChapterMidpointsTests.swift:35-54, OptionsTests.swift:206-217 |
| Options.swift:131-173 | every `mask` parse error | OptionsMaskParseTests.swift:44-107 |
| Options.swift:186 | `allow needs a path` | OptionsTests.swift:95-97 |
| Options.swift:196 | `--note-passthrough` accepted reasons (valid path) | OptionsTests.swift:100 |
| Options.swift:213, 220-230 | `--min-conf` value, number and range errors | OptionsTests.swift:31-40, 103-122 |
| Options.swift:237 | `--newest` and `--cleanshot` count errors | OptionsTests.swift:104-109 |
| Options.swift:277 | `--via` rejected value (contains `--via`) | LedgerViaTests.swift:79-87 |
| Options.swift:306 | unknown option, long and short | OptionsTests.swift:18-23, 134-147 |
| Options.swift:322 | files with `--text` and `--newest` | OptionsTests.swift:236-249 |
| Options.swift:361 | `--via` with `--ledger` | LedgerViaTests.swift:99-107 |
| Options.swift:369 | `--frames-at needs --video` | OptionsTests.swift:170-180 |
| Options.swift:372 | `no input files` | OptionsTests.swift:25-29, 252-256 |
| Options.swift:502-635 | every `redact` parse error | OptionsTests.swift:319-670 |
| Runner.swift:12 | usage error envelope, exit 2 | RunnerTests.swift:284-294 |
| Runner.swift:17-18 | help and version, exit 0 | RunnerTests.swift:1034-1040 |
| Runner.swift:32 | bad rules file, exit 2 | RunnerTests.swift:354-358, RulesFlagsTests.swift:209-218 |
| Runner.swift:57-66 | `--newest` unreadable and empty directory, exit 1 | RunnerTests.swift:711-745 |
| Runner.swift:118-121 | `--list-rules` bad file, exit 2 | RulesFlagsTests.swift:318-322 |
| Runner.swift:359 | `allow` without a terminal, exit 2 | RunnerTests.swift:1045-1051 |
| Runner.swift:375-385 | `allow` image copy failures, exit 1 | StripMetadataTests.swift:289-338 |
| Runner.swift:478 | control character in an allow path | MaskTests.swift:233-256 |
| Runner.swift:539, 563-566 | `mask` refuses to overwrite the source or an existing file, exit 1 | MaskTests.swift:283-297 |
| Runner.swift:606 | `cannot read stdin`, exit 1 | StdinDecodeTests.swift:63-93 |
| Runner.swift:617 | `--text` unreadable file, exit 1 | PipelineParityTests.swift:393 |
| Runner.swift:642 | `--pages` on a non-PDF input, exit 2 | RunnerTests.swift:760-767 |
| Runner.swift:654-672 | missing file and unreadable file, exit 1 | RunnerTests.swift:267-282, 174-187 |
| Runner.swift:678 | PDF read error, exit 1 | RunnerTests.swift:629-655 |
| Runner.swift:694 | empty after a retry | RunnerTests.swift:434-450 |
| Runner.swift:809 | clipboard unavailable, exit 1 | ClipboardModeTests.swift:283-287 |
| Runner.swift:834-850 | clipboard changed, two files, gone file, missing file, folder | ClipboardModeTests.swift:159-209, 269-281 |
| Runner.swift:890 | unreadable clipboard image, exit 1 | ClipboardModeTests.swift:260-267 |
| Runner.swift:906 | no image on the clipboard, exit 1 | ClipboardModeTests.swift:225-237 |
| Runner.swift:917 | blank PDF and blank image, exit 1 or 3 | ClipboardModeTests.swift:211-221, 291-312 |
| Runner.swift:938-942 | unconfirmed and non-cold-start mask failures, exit 3 and 1 | ClipboardOutTests.swift:305-328 |
| Runner.swift:958-965 | JSON build failure, clipboard change, failed write | ClipboardOutTests.swift:160-196, 271-293 |
| Runner.swift:995-1003 | missing and unreadable video, exit 1 | RunnerTests.swift:516-535 |

## Not covered

Ranked by what a user or the Read hook is most likely to hit. Each line cites the source, the grep result, and a one-line test idea.

1. `mask` on a missing file (partly covered): `Runner.swift:527` returns exit 1 with `no such file <path>`. `MaskTests.swift:577-579` does run `mask --json` on a missing path, but only to compare its JSON key set with the blank-read error; it asserts neither the exit code nor the message. Grep for `no such file` finds only the file-lane copy in `LegacyCLI.swift:178`. Test idea: run `mask /tmp/does-not-exist.png`, assert exit 1 and the message.
2. `mask` on a PDF: `Runner.swift:528` returns exit 1 with `mask works on images, not PDFs`. Grep for `mask works` finds no match. Test idea: run `mask` on a small PDF fixture, assert exit 1 and the message.
3. `mask` on an undecodable image: `Runner.swift:533` returns exit 1 with `cannot read image <path>`. Grep for `cannot read image` finds only the file-lane JSON entry (`RunnerTests.swift:181`), not the mask branch. Test idea: write a text file named `.png`, run `mask`, assert exit 1 and the message.
4. Video with no frames: `Runner.swift:1008` returns exit 1 with `no frames extracted`. Grep for `no frames extracted` finds no match. Test idea: inject a `FrameSource` that yields nothing, assert exit 1 and the message, and a `--json` error entry.
5. Ledger summary read failure (partly covered): the catch at `Runner.swift:324` is reached by `RunnerTests.swift:690-696`, which injects a JSON serialize failure into `--ledger --json` and asserts exit 1 and the `cheapshot:` prefix. No test makes `Ledger.summary` itself throw. Malformed JSON lines do not throw: `Ledger.entries()` skips them (`Sources/CheapshotPortable/Ledger/Ledger.swift:359-363`); only an unreadable file or bytes that are not UTF-8 do. Test idea: write non-UTF-8 bytes to `ledger.jsonl` (or make it a directory), run `--ledger`, assert exit 1 and a `cheapshot:` error line.
6. Clipboard copied-file read failures: `Runner.swift:855` (`cannot read the PDF copied to the clipboard`), `869` (`cannot read the file copied to the clipboard as an image`), `870` (`file copied to the clipboard: <error>`) and `891` (`clipboard image: <error>`) are not named by any test. Test idea: one case per branch with a fake clipboard and a corrupt file or image payload, assert exit 1 and the message.
7. Clipboard mask reload and encode failures: `Runner.swift:930` (`could not load the clipboard image again to mask it`) and `945` (`could not encode the masked copy`) are not named. Test idea: swap the image loader or PNG encoder for one that throws, assert exit 1, the message, and that the clipboard is untouched.
8. `mask` allow-entry failure: `Runner.swift:573` (`could not allow the masked copy; removed <path>`) is not named; the existing control-character test drives `CLI.writeAllowEntry` directly (`MaskTests.swift:233-256`), not the `runMask` path. Test idea: set `TMPDIR` to a path that makes `writeAllowEntry` fail, run `mask`, assert exit 1, the message, and no leftover copy.
9. Generic parse failure (unreachable today): `Runner.swift:13` returns exit 2 for any non-`UsageError` thrown by `Options.parse`. Every throw in `Options.swift` is a `UsageError`, so no input reaches this branch and there is no seam to inject another error type. Test idea: only worth a test if a parser seam is added; otherwise leave it as a defensive catch.
10. Clipboard redactor backstop: `Runner.swift:44` prints `cheapshot: --clipboard always redacts` and returns exit 2 when the redactor is nil. The parser prevents it, so no test reaches the branch. Test idea: call `CLI.runClipboard` with a nil redactor through a seam, or assert the branch with a direct `CLI.run` stub.
11. Main-parser combination messages never asserted: `Options.swift:334` (`--list-rules cannot be combined with <flag>`), `341` (`--clipboard cannot be combined with <mode>`), `343` (`files cannot be combined with --clipboard`), `345` (`--clipboard always redacts; --raw is not allowed with it`), `346` (`--pages cannot be combined with --clipboard`), `347` (`--migrate, --days, --by-mode and --by-session need --ledger`), `352` (`--clipboard-out: --min-conf can only raise the floor`), `358` (`--clipboard-out needs --clipboard`), `360` (`--session cannot be combined with --ledger`), `363` (`--migrate needs --ledger`), `364` (`--days needs --ledger`), `365` (`--by-mode needs --ledger`), `366` (`--by-session needs --ledger`). Tests assert exit 2 or a throw but not the text (`OptionsTests.swift:79-89`, `RulesFlagsTests.swift:332-337`, `ClipboardModeTests.swift:322-345`, `ClipboardOutTests.swift:339-348`). Test idea: a table-driven test that asserts the exact `UsageError.message` for each combination.
12. `allow` subcommand messages: `Options.swift:187` (`allow takes exactly one path`) and `188` (`unknown option <arg>`) are thrown but only the throw is asserted (`OptionsTests.swift:98-99`). `Options.swift:196` (`--note-passthrough takes one of: ...`) is exercised only for exit 2 (`RunnerTests.swift:1065-1071`). Test idea: assert each exact message, including the reason list.
13. Numeric and page parser text: `Options.swift:69` (plain `--pages` message) is not asserted outside the redact prefix; `213` (`<flag> needs a value`) is asserted only for `--min-conf` and `--via` (`OptionsTests.swift:37`, `LedgerViaTests.swift:91`); `220` (`not a number`) and `222` (`must be between 0 and 1`) are asserted only for `--min-conf`, while `--scene` and `--dedupe` are checked for the throw only (`OptionsTests.swift:120-121`); `229` (`not a number` for `--max-frames` and `--days`) has no text assertion, though `230` is pinned for `--max-frames` (`OptionsTests.swift:111`); `288` (`--frames-at: no timestamps`) has no test. Test idea: one table over `--scene`, `--dedupe`, `--max-frames x`, `--days x`, `--pages` and `--frames-at ""` asserting the exact messages.
14. Allow-file write failures: `Runner.swift:486` (`cannot open <allow file>`) and `489` (`short write to <allow file>`) are not named by a test. Test idea for `:486`: call `CLI.writeAllowEntry` directly, as `MaskTests.swift:226-265` does, with an io whose `TMPDIR` is a regular file or a read-only folder (`Runner.swift:335-337`), and assert nil and the message; going through `allow` instead needs an interactive `CLIIO`, or it exits 2 at `Runner.swift:358-360` first. A failed `open` never reaches `:489`, so the short write needs an injectable write seam or should be recorded as an accepted gap, as `test-gaps-ledger.md` item 10 does for the ledger.
15. Stdin decode suffix: `Runner.swift:607` distinguishes `cannot read stdin: not UTF-8, or UTF-16 with a byte order mark` from a plain read error, but `StdinDecodeTests.swift:67` only asserts the `cannot read stdin` prefix. Test idea: feed an undecodable byte sequence and assert the full suffix.
16. Copied-file blank variants: `Runner.swift:883` and `884` (blank after a retry, and blank, for a file copied to the clipboard) are not named; only the PDF variant (`Runner.swift:864`) and the image-bytes variants are tested. Test idea: copy a large flat image file (screenshot-like, so it retries) and a small blank image file, assert exit 3 and exit 1 respectively, as `ClipboardModeTests.swift:291-312` already does for image bytes.
17. `--via` rejected-value text: `Options.swift:277` lists the four accepted values, but `LedgerViaTests.swift:84` only asserts that the message contains `--via`. Test idea: assert the full allowed-value list in the message.

## Follow-ups

1. Add a table-driven parser test that asserts the exact `UsageError.message` for every combination error in `Options.parse` (`Options.swift:334-366`). That closes items 11 and most of 13 without touching production code.
2. Add three `mask` failure tests (missing path, PDF, undecodable image) and one video test (`no frames extracted`). These are the cheapest high-value gaps.
3. Add a non-UTF-8 ledger test that makes `Ledger.summary` throw through `Runner.swift:324`, and one clipboard test per uncovered copied-file and encode branch.
4. Consider a small helper that asserts "every `UsageError` message in `Options.swift` appears verbatim in a test", in the style of `UsageReverseDriftTests`, so a renamed message cannot silently drop coverage.
5. No production change is implied by this report. Every gap is a missing assertion, not a suspected bug; the messages themselves read correctly.
