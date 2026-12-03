# Advisory review: PR #116, text files in the CLI file lane (CHE-44)

Reviewed commit: `2f6689c1d745106977915ea03ae26353ea06e9c2`, "Read text files as text in the CLI file lane; keep cheapshot_ocr to images and PDFs (CHE-44) (#116)", 2026-12-02 22:33:43 -0500.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It is a static read: no build and no test was run for it. The reviewed source, test and site files are unchanged between `2f6689c` and the current tree `3e67687` (`git log 2f6689c..HEAD -- <those files>` is empty), so the line numbers below hold at both. `CHANGELOG.md` changed after the commit; its citations are to the current tree.

## Summary

PR #116 adds a single reader dispatcher to `CheapshotCore` and points the CLI's file lane at it. New code: `Pipeline.InputKind` and `Pipeline.kind(ofPath:)` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:517-528`), `Pipeline.ReadResult` and `Pipeline.read(path:...)` (`Pipeline.swift:531-576`), `Pipeline.readTextFile` (`Pipeline.swift:580-583`), and two `ReadError` cases, `unknownType` and `unreadableText` (`Pipeline.swift:180-195`). `runImages` now calls the dispatcher instead of branching on the `.pdf` extension itself (`Sources/CheapshotCLI/Runner.swift:574-624`), adds a `.text` result shape (`Runner.swift:614-623`), and adds a `--no-text-files` switch (`Sources/CheapshotCLI/Options.swift:263`, help at `Sources/CheapshotCLI/Output.swift:82-83`). The MCP server passes `--no-text-files` on every named-path read and on its page probe (`mcp/src/args.ts:105`, `mcp/src/server.ts:120`), and `runCheapshot` retries once without the flag when an older binary rejects it, then refuses a text-shaped result (`mcp/src/run.ts:26-42`). Docs and changelog are updated (`CHANGELOG.md:28-29`, `site/src/content/docs/use.md:51-55`).

On the review's first question, can a file be read as text without redaction: no, not by default. The text reader is `readTextFile` (`Pipeline.swift:580-583`), which calls `readText` (`Pipeline.swift:172-176`), which calls `redact` (`Pipeline.swift:93-98`), the same function the `--text` lane uses (`Runner.swift:537`). The only unredacted path is `Redaction.raw` (`Pipeline.swift:80-90`), and the CLI turns that on only when the redactor is nil, which `makeRedactor` does only for `--raw` (`Runner.swift:171-174`). So a text file named in the file lane is redacted unless the person asks for `--raw`. The MCP never reads text at all: every named-path read and the probe carry `--no-text-files` (`mcp/src/args.ts:105`, `mcp/src/server.ts:120`), and a text name then goes to the image decoder, so the model gets an image read or a refusal, never a text read.

On the second question, how binary, huge and mislabelled files are handled:

| Input | Path | Outcome |
|---|---|---|
| Binary under a text name | `readTextFile` fails UTF-8 (`Pipeline.swift:581`), the `.text` branch offers it to the image decoder (`Pipeline.swift:563-567`) | An image read if the bytes are an image (`shot.txt` holding a PNG), else `unreadableText` |
| Binary under an unknown name | `.text` branch is not taken; `case nil` offers it to the image decoder (`Pipeline.swift:568-575`) | `unknownType` when the decoder cannot open it, never a text read |
| Binary under an image name | `case .image` (`Pipeline.swift:554-555`) | `unreadableImage`, as before (`Tests/CheapshotCoreTests/PipelineTests.swift:473`) |
| Text under an image name | stays `.image` (`Pipeline.swift:524-525`) | An image read if the decoder can open the bytes, else `unreadableImage`; never a text fallback (`PipelineTests.swift:473`) |
| Text under a `.pdf` name | stays `.pdf` (`Pipeline.swift:524`) | A PDF error, not text (`PipelineTests.swift:491`) |
| Image under a text name | UTF-8 fails, image decoder succeeds (`Pipeline.swift:563-567`) | An image read, redacted (`PipelineTests.swift:443`) |
| Text under a text name | `readTextFile` (`Pipeline.swift:580-583`) | Redacted text, or raw with `--raw` |
| Huge file under a text name | `String(contentsOfFile:)` (`Pipeline.swift:581`) | Fully read into memory, then redacted and tokenized; there is no size cap |
| Huge file under any other name | the image decoder | Unchanged from main |

So binary and mislabelled files fail closed; the one case that is not refused is a huge text file, which is read whole.

## Correctness risks

1. **The text reader has no size cap.** `readTextFile` uses `String(contentsOfFile:encoding:.utf8)` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:581`), which loads the whole file, then `readText` runs the full rule set over it (`Pipeline.swift:172-176`) and `Tokens.text` counts it. Before this PR a text file named in the file lane went to the image decoder and failed fast; now a `.txt`, `.md`, `.json` or source file of any size is materialized in full. A multi-GB log costs full memory plus a full regex pass, and the Cookie reading is noted as quadratic in `CHANGELOG.md:23`. This is a resource risk, not a redaction leak. Fail-closed would be a byte cap with a clear error.

2. **The MCP's text-shape check only runs when the flag was dropped.** `runCheapshot` guards the check with `args.includes(NO_TEXT_FILES) && !current.includes(NO_TEXT_FILES)` (`mcp/src/run.ts:36`). A binary that accepts `--no-text-files` but ignores it, a future bug, would return a text result to the model unchecked, because the check is gated on the drop rather than on the result. `textShapedFiles` (`mcp/src/run.ts:49-59`) is cheap and an image, PDF or error entry is never text-shaped, so running it on every ocr result would close that hole at no cost. Current binaries are correct; this is a latent gap.

3. **The MCP refusal drops the whole run's stdout.** When any entry is text-shaped after a drop, `runCheapshot` returns `{ code: 1, stdout: "" }` (`mcp/src/run.ts:40`), so in a mixed image-plus-text run the good image text is discarded with the text. This is deliberate fail-closed, but coarse: a per-entry refusal, or returning the non-text entries, would keep the image results.

4. **Classification is extension-only and depends on the system UTI database.** `kind(ofPath:)` trusts `UTType(filenameExtension:)` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:521-528`), so a text file whose extension macOS does not register as text is `nil` and goes to the image decoder, then `unknownType` (`Pipeline.swift:568-575`). `CHANGELOG.md:28` and `site/src/content/docs/use.md:51-55` name `.log`, `.json`, `.yaml` and source code as text, but the only positively pinned text extensions are `.txt` and `.md` (`Tests/CheapshotCoreTests/PipelineTests.swift:361-371`, `PipelineTests.swift:395`). If `.log` or `.yaml` is not a registered text type on a given host, the doc claim is wrong and the file is refused. That is fail-closed, not a leak, but it is a usability gap; a person's `.env` is refused today.

5. **`readTextFile` collapses every failure into `unreadableText`.** The `try? String(contentsOfFile:)` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:581`) maps a permission error, a directory, and invalid UTF-8 to the same error, and the `.text` branch then offers the same path to the image decoder (`Pipeline.swift:563-567`), so the final message is content-shaped for what may be a filesystem problem. Minor: the error misleads.

6. **`--stats` hides the text tokens it just counted.** The stats line passes `totalText - textTokens` (`Sources/CheapshotCLI/Runner.swift:647`), so a text-only run prints `0 image tokens -> 0 text tokens` even though the `--json` payload reports the real text tokens (`Runner.swift:628-629`). The `--text` lane reports them (`Runner.swift:545`). A person running `cheapshot --stats notes.txt` sees zero text tokens while the JSON shows the real count. Reporting gap, not a data defect.

7. **`--no-text-files` is silently ignored by `--text` and `--clipboard`.** The flag is parsed into `opts.textFiles` (`Sources/CheapshotCLI/Options.swift:263`) and read only in `runImages` (`Runner.swift:578`); `runText` (`Runner.swift:525-547`) and the clipboard lane (`Runner.swift:763`) never consult it. Harmless because `--text` explicitly asks for text, but a caller combining them gets text anyway.

8. **The MCP protection depends on the MCP package shipping with the binary.** The binary's text lane is on by default (`Sources/CheapshotCLI/Options.swift:41`), and the guard against text reaching a model is a flag only the new MCP package adds (`mcp/src/args.ts:105`). The binary and the MCP package ship separately: `plugin/.mcp.json:5` pins `cheapshot-mcp@0.1.4`, and `mcp/package.json:3` is still 0.1.4 in this commit. A new binary installed by brew with the pinned older MCP would read a `.txt` or `.json` named in `cheapshot_ocr` as text, redacted but outside the "images and PDFs only" promise, because the retry and shape check at `mcp/src/run.ts:26-42` exist only in the new MCP. A binary-side default of text-off would make the guarantee independent of the MCP version; the current design makes it a release-coordination requirement.

9. **UTF-16 and BOM text files are mishandled.** Only UTF-8 is accepted (`Pipeline.swift:581`); a UTF-16 text file is `unreadableText` and then refused as an image, and a UTF-8 BOM survives as U+FEFF in the output. The same limit exists in `--text` (`Runner.swift:530`), but the file lane widens it to every text name.

## Test gaps

1. **No positive test for the documented non-`.txt` text extensions.** `testKindOfPathFollowsTheContentType` (`Tests/CheapshotCoreTests/PipelineTests.swift:361-371`) asserts `.txt` and `.md` as text and `.bin` and no-extension as nil, but never `.json`, `.yaml`, `.log`, `.csv`, `.swift` or `.html`. `CHANGELOG.md:28` claims `.log`, `.json`, `.yaml` and source code read as text, so a wrong UTI assumption ships unverified. Only `.txt` (`PipelineTests.swift:395`) and `.md` (`Tests/CheapshotCLITests/RunnerTests.swift:97`) are read as text end to end.

2. **No test that `.ts` is not text.** `site/src/content/docs/use.md:54-55` says macOS types `.ts` as an MPEG-2 transport stream and it is not read as text; no test asserts `kind(ofPath: "x.ts") == nil` or that a `.ts` file is refused.

3. **No MCP integration test with a real text reader.** The fake binary accepts `--no-text-files` but has no text reader (`mcp/test/fake-bin/cheapshot:31-35`). The MCP tests prove the flag is passed (`mcp/test/args.test.ts:129-135`), the retry without it (`mcp/test/run.test.ts:103`), and that a text-shaped result is refused after a drop (`mcp/test/run.test.ts:148`), but nothing proves a current binary with the flag suppresses text end to end; the seam between MCP args and binary behavior rests on the CLI tests alone.

4. **No test for `--pages` combined with a text path.** The `--pages` check now uses `kind` (`Sources/CheapshotCLI/Runner.swift:553`), so a text path is refused with exit 2; no test pins that.

5. **No test for `--stats` on a text-only run's token figures.** `testStatsNounForTextAndMixedRuns` (`Tests/CheapshotCLITests/RunnerTests.swift:169`) checks the noun only, and `testStatsSavingsLeaveTextFilesOut` (`RunnerTests.swift:186`) checks that a mixed run equals an image-alone run. Neither asserts what a text-only `--stats` line says about text tokens, which is where risk 6 shows.

6. **No test for a huge text file.** Nothing pins the absence of a cap (`Sources/CheapshotCore/Pipeline/Pipeline.swift:581`), so a later cap, or a regression that loads a multi-GB file, is invisible.

7. **No test for a valid UTF-16 text file.** `testTextThatIsNotUTF8IsAnError` (`Tests/CheapshotCoreTests/PipelineTests.swift:481`) uses invalid bytes, not a UTF-16 file, and no test covers a UTF-8 BOM.

8. **No test for an uppercase text extension.** `.PNG` and `.PDF` are pinned (`PipelineTests.swift:363, 367`), but `.TXT` is not, though `kind` lowercases the extension (`Pipeline.swift:522`).

9. **`textShapedFiles` has no direct unit test.** It is exercised only through `mcp/test/run.test.ts`; the `(unnamed)` and non-object branches (`mcp/src/run.ts:54-58`) are not pinned.

10. **No test that a text read is redacted by a cross-line rule.** The parity test (`Tests/CheapshotCLITests/RunnerTests.swift:97`) uses a single email; a rule that spans lines on raw text is untested, though the same `redact` function serves both lanes.

## Follow-ups

1. **Add a size cap to the text reader**, or document that a huge text file is read whole. Refuse over the cap with a clear error rather than truncating, so a person can use `--text` or a smaller input.
2. **Run `textShapedFiles` on every ocr result, not only after a drop** (`mcp/src/run.ts:36`), so a binary that accepts the flag but ignores it cannot return text.
3. **Consider a per-entry refusal in the MCP** (`mcp/src/run.ts:40`) so a mixed run keeps its image text instead of losing all stdout.
4. **Add the missing UTI tests** (`.json`, `.yaml`, `.log`, `.csv`, `.swift`, `.ts`) and correct `CHANGELOG.md:28` and `site/src/content/docs/use.md:51-55` if any claimed extension is not text on the supported macOS.
5. **Make the `unknownType` message actionable** for `.env` and other config names, for example by naming `cheapshot --text`, or add a text allow-list.
6. **Report text tokens in `--stats`** for a text-only run, or say plainly that a text file has no savings line (`Sources/CheapshotCLI/Runner.swift:647`).
7. **Decide what `--no-text-files` means with `--text`**: refuse the combination, or document that `--text` wins (`Sources/CheapshotCLI/Options.swift:263`, `Runner.swift:525-547`).
8. **Detect UTF-16 or give a clear error** for a text-typed file that is not UTF-8 (`Sources/CheapshotCore/Pipeline/Pipeline.swift:581`), and strip a UTF-8 BOM before redaction.
9. **Add a kind marker to the text JSON entry** if callers must distinguish a text-named image from a text read (`Sources/CheapshotCLI/Runner.swift:614-623`).
10. **Ship the MCP change with the binary**, or default the binary to text-off and opt in with a flag, so a new brew binary paired with the old pinned MCP cannot read text (`plugin/.mcp.json:5`, `mcp/package.json:3`, `Sources/CheapshotCLI/Options.swift:41`).

## Verdict

sound with follow-ups.

No text file is read unredacted unless a person passes `--raw`, and the new MCP never reads text at all. Binary and mislabelled files fail closed, and no existing redaction path is narrowed: the change can only add redacted text where main returned an error, plus the deliberate `--raw` exception. The follow-ups are the missing size cap, the MCP shape-check gating, the unverified UTI claims, the `--stats` reporting gap, and the release coordination that makes the MCP guard real. None of them leaks text or under-redacts today; the version skew in risk 8 is a scope widening for an old MCP with a new binary, not a redaction defect.
