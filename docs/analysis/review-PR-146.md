# Advisory review: PR #146, UTF-16 text files with a BOM (CHE-255)

Reviewed commit: `5df3435` ("CHE-255: read UTF-16 text files that carry a BOM (#146)"). Tree: this branch rebased onto origin/main `e6b98f94`.

Scope: advisory only. It ships nothing and is not a pre-push-review. It reads the commit and the tree; no source or test file was changed. The builder reported a filtered build and test run (`swift build`, then the UTF-16 tests named below); the full suite was not run. The morning review ran the edge inputs below through the CLI built from origin/main `e6b98f94` (`--text <file>`, the file lane with `--json`, and stdin); results marked "measured" come from that run.

Line numbers: every citation is from `5df3435`. Origin/main `e6b98f94` has since moved `Pipeline.swift`, `Runner.swift` and both test files: `decodeText` is now `Pipeline.swift:755-782` with its body unchanged; `readTextFile` (`Pipeline.swift:726-751`) now refuses a FIFO or socket and a file over 50 MB before decoding (CHE-252) and passes a markup format to `readText` (`Pipeline.swift:271-280`, CHE-254); the UTF-16 tests are at `PipelineTests.swift:653-722`, `RunnerTests.swift:147` and `RunnerTests.swift:160`.

## Summary

PR #146 adds `Pipeline.decodeText` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:591-618`), routes `readTextFile` through it (`Pipeline.swift:583-587`), and makes the CLI's `--text <file>` lane decode a file the same way (`Sources/CheapshotCLI/Runner.swift:535`). It also updates the `unreadableText` doc comment (`Pipeline.swift:186-187`), the file-lane comment (`Pipeline.swift:559-563`), `CHANGELOG.md:33` and `site/src/content/docs/use.md:55-58`.

The behaviour it adds: UTF-8 is unchanged; a file opening with `FF FE` (UTF-16LE) or `FE FF` (UTF-16BE) is decoded as UTF-16 with the mark dropped; a UTF-32LE mark (`FF FE 00 00`) is refused (`Pipeline.swift:594`); an odd byte tail (`Pipeline.swift:599`), a lone surrogate (`Pipeline.swift:610-613`) and invalid UTF-16 are refused; UTF-16 without a mark is not guessed at and still fails. Tests were added at `Tests/CheapshotCoreTests/PipelineTests.swift:489-559` and `Tests/CheapshotCLITests/RunnerTests.swift:131` and `RunnerTests.swift:144`; the builder reports all six core tests and both CLI tests passing in its filtered run.

Redaction: decoded text always goes through `Pipeline.readText` (`Pipeline.swift:172-176`), which redacts before token counting. The two entry points are `readTextFile` (`Pipeline.swift:586`) and the CLI `--text` lane (`Runner.swift:542`). The only unredacted path is the explicit `.raw` mode (`Pipeline.swift:96`), which is the same as main and is chosen only by `--raw` (`Runner.swift:171-174`). No decoded text reaches output or the JSON payload without redaction in the default mode (`Runner.swift:544-549`).

Overall this is a careful, fail-closed change. The risks below are narrow and mostly about inputs it refuses that a user might expect to work, plus one pre-existing redaction gap it does not close.

## Correctness risks

1. **A UTF-16LE file whose first character is U+0000 is refused as UTF-32LE.** The four-byte prefix check (`Pipeline.swift:594`) cannot tell a genuine UTF-32LE file from a UTF-16LE file that begins with a NUL character; both open `FF FE 00 00`. Such a file is refused as "cannot read text" instead of decoded. This fails closed, so nothing leaks, and a leading NUL is rare in text, but it is a real false refusal that no test pins.

2. **The file lane's fallback no longer runs for BOM-marked bytes.** A text name that is not UTF-8 used to fall to the image decoder (`Pipeline.swift:564-568`). Now a file starting `FF FE` or `FE FF` with an even body is decoded as UTF-16 before that fallback. Common image signatures do not start with either mark (PNG `89 50`, JPEG `FF D8`, GIF `47 49`, TIFF `49 49`/`4D 4D`, BMP `42 4D`), so the risk is low, but a non-text file with that prefix and well-formed unit structure is now read as text rather than offered to the decoder. Redaction still applies, so the output is garbage at worst, not a leak.

3. **`break` on an odd tail exits the mark loop instead of continuing.** `Pipeline.swift:599` breaks out of the `for (mark, littleEndian) in marks` loop when the body length is odd. Only one mark can match today, so the result is correct, and the comment explains the intended UTF-8 fall-through. In practice `break` and `continue` behave the same here: a later entry is reached only if its mark also matches, which means it shares the `FF FE` or `FE FF` prefix, and a UTF-32LE entry is the only such case. A valid UTF-32LE file is `4n` bytes, so its body after `FF FE` is even and never hits the odd-tail `break`, and placed after UTF-16LE it would never be reached because UTF-16LE decodes the even body first. The real constraint is ordering: a longer mark must come before any shorter mark it starts with, which is why the UTF-32LE prefix is checked first (`Pipeline.swift:594`). A comment saying so would make that deliberate. Severity: none today; a maintainability note only.

4. **A UTF-16 file is held in memory about three times over.** Beside the file's `Data` (`Pipeline.swift:584`), `Array(data.dropFirst(mark.count))` (`Pipeline.swift:597`) copies the body, the `stride(...).map` (`Pipeline.swift:600-603`) builds a `UInt16` array of the same byte size, and the scalar view builds the string. A UTF-8 file holds the `Data` and the string, about what `String(contentsOfFile:encoding:)` cost before. This is a performance cost, not a correctness defect. On origin/main the file lane caps text files at 50 MB (`Pipeline.swift:716-718`, `740-748` at `e6b98f94`), which bounds it there; `--text <file>` has no cap.

5. **No-BOM ASCII UTF-16 is valid UTF-8 and decodes with interleaved NULs.** The PR says no-mark UTF-16 is not guessed at (`Pipeline.swift:581-582`), notes in a test comment that plain ASCII UTF-16 is valid UTF-8 (`PipelineTests.swift:552-553`), and tests the refusal only with a non-ASCII character (`PipelineTests.swift:554-558`), but a pure-ASCII UTF-16 file without a mark decodes as text with a NUL between every character. Redaction patterns cannot match a secret split that way, so such a file can emit an unmasked secret. Measured: `password=hunter2x9q mail a@example.com` written as UTF-16LE with no mark, read in the file lane, returns every character NUL-interleaved with zero redactions. This is pre-existing on main (`String(contentsOfFile:encoding:.utf8)` accepted the same bytes), not introduced by the PR, but the PR makes UTF-16 files more likely to be seen.

6. **A Windows UTF-16 file keeps its whole trailing CRLF.** `readText` drops a trailing newline with `raw.hasSuffix("\n")` (`Pipeline.swift:173`), but Swift treats `\r\n` as one `Character`, so the check is false for a CRLF ending and nothing is dropped. Measured: a UTF-16LE file holding `mail a@example.com` plus CRLF returns `"mail [EMAIL]\r\n"` in `--json` text, and `--text` prints `\r\n` followed by its own newline. The same happens for a UTF-8 CRLF file (measured), so it is pre-existing, but UTF-16 exports are CRLF-heavy, so the PR makes it more visible. Minor.

7. **Redaction coverage: no bypass found.** Both decode paths hand the decoded string to `Pipeline.readText` (`Pipeline.swift:586`, `Runner.swift:542`), which redacts before returning (`Pipeline.swift:172-176`). The JSON and plain output use that redacted text (`Runner.swift:544-549`). `--raw` is the only unredacted path and is unchanged. The lone-surrogate refusal is also safe: the text is refused rather than decoded with U+FFFD (`Pipeline.swift:610-613`), so a damaged file cannot silently lose characters.

## Test gaps

1. **A BOM-only file has no test.** `decodeText` returns `""` for `FF FE` or `FE FF` with an empty body, through `.emptyInput` (`Pipeline.swift:612`). Measured: a file holding only `FF FE` reads as empty text, exit 0, in both lanes. Whether an empty UTF-16 file should read as empty text or fail is not pinned.

2. **The UTF-16LE leading-NUL false refusal has no test.** `testUTF32LEWithAMarkIsAnError` (`PipelineTests.swift:532-538`) pins the genuine UTF-32LE case only. Nothing pins that a UTF-16LE file beginning `FF FE 00 00` is refused (`Pipeline.swift:594`), so a later change to that check would not be caught.

3. **UTF-32BE (`00 00 FE FF`) has no test.** It does not match either UTF-16 mark (`Pipeline.swift:595-596`) and is refused by the final UTF-8 decode (`Pipeline.swift:617`), but no fixture covers it.

4. **No CLI test for a BOM-marked file that fails UTF-16 decode in the file lane.** The core tests cover an odd tail (`PipelineTests.swift:522-528`) and lone surrogates (`PipelineTests.swift:541-550`), but the file-lane fallback to the image decoder and the resulting "cannot read text" entry (`Pipeline.swift:565-568`, `Runner.swift:584-594`) are only tested through the core entry point.

5. **No test that stdin stays UTF-8.** `--text -` reads stdin as UTF-8 (`Runner.swift:532`, `Sources/CheapshotCLI/CLIIO.swift:35`) and the doc comment at `RunnerTests.swift:142-143` says so, but no test sends UTF-16 bytes on stdin. `FF FE` is not valid UTF-8, so `CLIIO.swift:35` turns a UTF-16 stream with a mark into `""`. Measured: such a stream prints an empty line and exits 0, with no error, which is worth pinning or turning into a refusal.

6. **The CLI tests cover one endianness each.** `testUTF16TextFileInTheFileLaneIsDecoded` (`RunnerTests.swift:131`) covers LE in the file lane and `testUTF16FileInTheTextLaneIsDecoded` (`RunnerTests.swift:144`) covers BE through `--text`. BE in the file lane and LE through `--text` are untested.

7. **The CRLF ending is written but not pinned.** `testUTF16TextFileInTheFileLaneIsDecoded` writes a CRLF UTF-16 file (`RunnerTests.swift:133`) but asserts only `hasPrefix("mail [EMAIL]")` (`RunnerTests.swift:138`), so the trailing `\r\n` described in risk 6 (`Pipeline.swift:173`) is not pinned either way.

8. **`decodeText` has no direct unit test.** It is public (`Pipeline.swift:591`) and covered only through `readTextFile` and the CLI. Its contract for empty input and for the UTF-32LE prefix is not stated or tested directly.

## Follow-ups

1. **Decide the UTF-16LE leading-NUL case** (`Pipeline.swift:594`). Failing closed is safe, so this can wait for a real file, but a comment or test would make the choice deliberate rather than incidental.

2. **Add the tests listed above**, in particular the BOM-only file, the UTF-16LE leading-NUL refusal, UTF-32BE, the CLI file-lane error fallback, stdin staying UTF-8, and the missing endianness in each lane. They are cheap and pin the Windows and Simulator behaviour.

3. **Consider refusing NUL characters in decoded text, or adding a NUL-stripped view** (`Pipeline.swift:172-176`) so no-BOM ASCII UTF-16 cannot slip a secret past redaction. Stripping NULs in place before redaction is not safe on its own: in NUL-delimited text such as `FOO=1\0AKIAIOSFODNN7EXAMPLE` (an `env -0` dump) the NUL is the non-word boundary a `\b`-anchored rule like `AWS_KEY` needs, and stripping it glues `1` to `AKIA` so the key is no longer found. Refusing the text, or redacting the raw text first and running a NUL-stripped pass only as an extra view on top (the cascade shape #140 uses), only widens what is hidden; a test with a NUL-split secret and one with a NUL-delimited secret would pin it.

4. **Consider trimming `\r\n` together** in `readText` (`Pipeline.swift:173`) or documenting the trailing `\r\n` in `use.md:55-58`. This changes output for existing UTF-8 CRLF files too, so it is a separate decision.

5. **Document the UTF-32LE refusal and the lone-surrogate refusal** in `CHANGELOG.md:33`, which names only the no-mark and odd-tail cases.

6. **Reduce the double copy** in `decodeText` (`Pipeline.swift:597-604`) if large text files matter. A streaming decoder or a direct `String(data:encoding:.utf16)` after the validity check would avoid one full copy; the hand parser exists to fail on lone surrogates, so it must stay the validity gate.

## Verdict

sound with follow-ups.

The change does what it says: BOM-marked UTF-16 is decoded and redacted, and odd, truncated or invalid UTF-16 fails closed rather than becoming U+FFFD or slipping past redaction. The risks are narrow false refusals and pre-existing gaps, not leaks. The follow-ups are tests for the refusal edges, the UTF-16LE leading-NUL decision, the CRLF trailing `\r\n`, and the no-BOM NUL-interleaving gap.
