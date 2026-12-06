# Advisory review: PR #180, `--text -` decodes stdin like a file (CHE-357)

Reviewed commit: `44b63a3009268568ef55d6947ef8b47c9314aab1`, "--text - decodes stdin like a file, UTF-16 with a mark included (CHE-357) (#180)", 2026-12-04 19:57 -0500.
Scope: advisory only. This is not a pre-push-review and it ships nothing. The commit changes `Sources/CheapshotCLI/CLIIO.swift` and `Sources/CheapshotCLI/Runner.swift`, adds `Tests/CheapshotCLITests/StdinDecodeTests.swift`, and updates `CHANGELOG.md` and `site/src/content/docs/use.md`.
Line numbers: current tree (origin/main `6f0ac742`). The `runText` block and the `readStdinData` property are unchanged since `44b63a30`; later CLIIO changes add `tryOut`/`tryErr` and later Runner changes are elsewhere. `Pipeline.decodeText` is byte-identical at `44b63a30:759-786` and `HEAD:804-831`.
Evidence: read from the source only; no test was run for this review. The real stdin handle is not exercised by a test (gap 1), so the `readToEnd()` behavior is reasoned from the code and the platform, not measured.

## Summary

The commit changes `--text -` from `readStdin`, which decodes UTF-8 only and turns anything else into `""` with exit 0, to `readStdinData`, which runs the same `Pipeline.decodeText` the file lane uses (`Sources/CheapshotCLI/Runner.swift:600-609`, `Sources/CheapshotCLI/CLIIO.swift:89-98`, `Sources/CheapshotCore/Pipeline/Pipeline.swift:804-831`). For valid UTF-8 the decoded string is the same as before, since `decodeText` ends in `String(data:encoding:.utf8)` (`Pipeline.swift:830`) and the old `readStdin` used the same call (`CLIIO.swift:91`). Marked UTF-16LE and UTF-16BE now decode and go through redaction instead of becoming empty. Invalid UTF-8 and a UTF-32LE mark now exit 1 with `cannot read stdin` instead of printing a blank line with exit 0, and a stdin read error (closed stdin, a directory) now exits 1 instead of aborting the process (`CLIIO.swift:96-97`). Empty stdin stays empty text with exit 0.

The change cannot mask or redact less than main. It produces the same string for valid UTF-8, a newly decoded string for marked UTF-16, or a refusal. It does not fail open: every new failure path returns 1 (`Runner.swift:608`). The gaps are in what the new tests pin, chiefly the real stdin handle and the compatibility branch.

## Correctness risks

1. **The abort-to-error claim is reasoned, not measured.** `CLIIO.swift:98` replaces `readDataToEndOfFile()` with `try FileHandle.standardInput.readToEnd() ?? Data()`, and the comment at `CLIIO.swift:96-97` says `readToEnd` throws on EBADF or EISDIR where the old call aborted. On macOS this is correct, but no test drives the real handle: every CLI run injects bytes (`StdinDecodeTests.swift:17-25`, `80-93`) and the only standard-io assertion checks the closure is non-nil (`StdinDecodeTests.swift:104-106`). A regression that reintroduced the abort, or a platform where `readToEnd` does not throw, would stay green.

2. **The compatibility branch keeps the old empty-text behavior for embedders.** If `readStdinData` is nil, `Runner.swift:611-612` calls `readStdin` instead, so the bytes never reach `decodeText`. Assigning `readStdin` clears `readStdinData` (`CLIIO.swift:12`), so an embedder that copies `CLIIO.standard` and overrides `readStdin` gets the old String-only path: its own closure, not `CLIIO.swift:91`, decides what marked UTF-16 becomes. The standard UTF-8-only closure (`CLIIO.swift:91`), which turns marked UTF-16 into `""` with exit 0, runs only when a caller sets `readStdinData` to nil and leaves `readStdin` as `standard`'s. This is intended and documented (`CLIIO.swift:9-11`), but the fix is not universal; only the real binary and callers that keep `readStdinData` get it.

3. **The two stderr messages are a contract the tests do not pin.** `Runner.swift:606-607` prints `cannot read stdin` for a read error and `cannot read stdin: not UTF-8, or UTF-16 with a byte order mark` for bad bytes. `StdinDecodeTests.swift:67` only checks `contains("cannot read stdin")`, so swapping the two messages, or dropping the suffix, passes.

4. **The JSON success path for decoded stdin is untested.** `Runner.swift:628-629` emits `text`, `redactions` and `text_tokens` for `-`. The UTF-16 tests (`StdinDecodeTests.swift:35-47`) assert plain output only; the only JSON assertion is the error envelope (`StdinDecodeTests.swift:70-77`). A change that emitted the old empty text in JSON for a decoded UTF-16 stream would pass.

5. **Odd-length UTF-16 marks and lone surrogates are unpinned.** `Pipeline.swift:812` falls through to UTF-8 when the body after a mark has an odd length, and `Pipeline.swift:826` returns nil on a parse error. The tests cover well-formed UTF-16 (`StdinDecodeTests.swift:30-47`), invalid UTF-8 (`StdinDecodeTests.swift:63-68`) and a UTF-32LE mark (`StdinDecodeTests.swift:70-77`), but not an odd tail or a lone surrogate. A change that accepted an odd tail, or substituted U+FFFD for a lone surrogate, would pass.

6. **Unmarked UTF-16 is still read as UTF-8 with NUL bytes.** `Pipeline.swift:830` is the fallback for data with no mark, so unmarked UTF-16LE (for example `6d 00 61 00`) decodes to `m\u{0}a\u{0}`, and a regex such as the email rule may not match across the NULs. This is pre-existing and shared with the file lane (`Pipeline.swift:775-799`), not introduced by this commit, but it is the next silent-empty-adjacent case a user will hit.

7. **`--raw` with UTF-16 stdin is not pinned.** The stdin decode at `Runner.swift:600-610` runs before `readText` (`Runner.swift:625`), and `.raw` skips redaction. The UTF-16 tests always redact (`StdinDecodeTests.swift:35-47`), so the decode-then-raw combination has no pin. A change that routed `--raw` around the decode would pass.

8. **Empty stdin via the real nil return is unpinned.** `CLIIO.swift:98` coalesces a nil `readToEnd()` to `Data()`, which is what keeps empty stdin at exit 0 (`StdinDecodeTests.swift:56-60` injects empty `Data()`, not the real nil). Removing the coalesce would turn an empty pipe into `cannot read stdin`, and no test would catch it.

## Test gaps

1. **No real-handle test.** `StdinDecodeTests.swift:17-25` and `StdinDecodeTests.swift:84-86` inject bytes through `readStdinData`; `StdinDecodeTests.swift:104-106` only asserts `CLIIO.standard.readStdinData` is non-nil. The EBADF/EISDIR throw, the nil-at-EOF coalesce and the actual `FileHandle.standardInput.readToEnd()` path are unpinned.

2. **The fallback String branch is never run.** `Runner.swift:611-612` is not reached by any test: every helper sets `readStdinData` (`StdinDecodeTests.swift:20-22`), and `testOverridingReadStdinOnACopyOfStandardUsesIt` (`StdinDecodeTests.swift:96-101`) only checks the field is nil, not that a CLI run uses the String.

3. **Exact stderr messages.** `Runner.swift:606-607`; `StdinDecodeTests.swift:67` checks a substring only.

4. **JSON success envelope for decoded stdin.** `Runner.swift:628-629`; the UTF-16 tests at `StdinDecodeTests.swift:35-47` are plain output.

5. **Odd-length UTF-16 mark and lone surrogate.** `Pipeline.swift:812` and `Pipeline.swift:826`; no fixture at `StdinDecodeTests.swift:30-77`.

6. **`--raw` with UTF-16 stdin.** `Runner.swift:625`; `StdinDecodeTests.swift:35-47` always redact.

7. **`--stats` with decoded stdin.** `Runner.swift:633`; no test passes `--stats` with stdin.

8. **Unmarked UTF-16LE/BE.** `Pipeline.swift:830`; the fixtures always add a mark (`StdinDecodeTests.swift:30-33`).

9. **A UTF-8 byte order mark at the start of stdin.** `Pipeline.swift:830`; no test covers `EF BB BF` on stdin, so whether it is kept as U+FEFF is unpinned.

10. **The `readStdin`-then-`readStdinData` order on a value.** `CLIIO.swift:9-11` documents it, and `StdinDecodeTests.swift:96-101` tests the opposite order (raw then String). The supported order (String then raw) is exercised only through the init helper (`StdinDecodeTests.swift:20-22`), not on a `var` copy.

## Follow-ups

1. Add a real-handle test, either a `Pipe`/`FileHandle` test around `CLIIO.standard` or a subprocess test that runs the built binary with a pipe, a directory on stdin and a closed stdin. That pins `CLIIO.swift:98` and the abort-to-error claim.
2. Add a CLI run with only `readStdin` set, to pin `Runner.swift:611-612`.
3. Pin the two exact stderr messages at `Runner.swift:606-607`.
4. Pin the JSON success envelope for a decoded UTF-16 stream at `Runner.swift:628-629`.
5. Add fixtures for an odd-length UTF-16 mark and a lone surrogate against `Pipeline.swift:812` and `Pipeline.swift:826`.
6. Pin `--raw` and `--stats` with UTF-16 stdin (`Runner.swift:625`, `Runner.swift:633`).
7. Decide whether unmarked UTF-16 should be guessed. If yes, widen `Pipeline.swift:830` and pin it; if no, say so in `site/src/content/docs/use.md:56-59`.
8. Consider making `readStdinData` the only reader, or adding an initializer that takes both explicitly, to remove the `didSet` order footgun (`CLIIO.swift:9-12`).
9. Extend the docs at `site/src/content/docs/use.md:56-59` to say that a read error and a malformed UTF-16 mark also fail, not only invalid UTF-8.

## Verdict

sound with follow-ups
