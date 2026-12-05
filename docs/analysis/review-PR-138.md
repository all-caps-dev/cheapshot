# Review: PR #138 (squash b6960e0) sources: pin the ffmpeg warning, list -h/--help in usage, test O_NOFOLLOW on its own

Advisory review of merged PR #138, commit `b6960e0`. Nothing here changes code.
Line numbers are from origin/main (`e6b98f94`). The test files, `Options.swift`, `PDFSource.swift`
and `FFmpegFrameSource.swift` are unchanged since `b6960e0`. On `b6960e0` the cited
`Sources/CheapshotCLI/Output.swift` lines sit 3 earlier and the cited
`Sources/CheapshotCLI/Runner.swift` private-file lines sit 31 earlier, because later commits added
the `warm` dispatch, its usage line and other Runner code.

The builder reports running the three new test classes with filters, not the full suite:
`swift test --filter 'CheapshotCLITests\.(PrivateFileFlagsTests|UsageReverseDriftTests)'`
(8 tests, 0 failures) and `swift test --filter 'CheapshotCoreTests\.FFmpegWarningSinkTests'`
(3 tests, 0 failures).

## Summary

The commit makes four changes, plus a `CHANGELOG.md` line for the usage fix.

1. `Sources/CheapshotCore/PDF/PDFSource.swift:134-141` rewrites the `layerMisses` doc comment to
   say the text layer's words are flattened before pairing, so layer pairs span line breaks while
   OCR pairs stay within a line. The code at `PDFSource.swift:142-150` does flatten the layer
   (`layer.split(...).flatMap { words(...) }`) and pair the OCR line on its own, so the comment
   matches the code. No behaviour change.
2. `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:55,58-70,141` adds an injectable
   `warn: @Sendable (String) -> Void` with the old stderr write as the default. The warning text
   is byte-for-byte what main wrote.
3. `Sources/CheapshotCLI/Output.swift:90` adds `-h, --help` to the usage text, and
   `Tests/CheapshotCLITests/UsageReverseDriftTests.swift` reads every flag literal out of
   `Options.swift` and fails when the usage text does not name it.
4. `Sources/CheapshotCLI/Runner.swift:389-399` moves the `open` flags into
   `CLI.privateFileFlags`, and `Tests/CheapshotCLITests/PrivateFileFlagsTests.swift` pins the
   constant and shows each guard in isolation.

On the two focus questions: the `O_NOFOLLOW` test does fail if the flag is removed from the
constant, and the warning and usage pins match the code (detail in the verdict).

## Correctness risks

### 1. `O_NOFOLLOW` is redundant in the only production call path

`CLI.writePrivateFile` always opens with `O_CREAT|O_EXCL|O_NOFOLLOW`
(`Sources/CheapshotCLI/Runner.swift:392` and `:399`). POSIX `O_CREAT|O_EXCL` already refuses a
symlink at the final path with `EEXIST` without following it, so `O_NOFOLLOW` cannot be observed
through `writePrivateFile`; the function behaves identically if the flag is deleted. The new
test that proves `O_NOFOLLOW` works removes `O_EXCL` first
(`Tests/CheapshotCLITests/PrivateFileFlagsTests.swift:41`), a mode production never uses.

Failure scenario: a future refactor drops `O_NOFOLLOW` from `privateFileFlags` believing it is
unused. No user-visible behaviour changes today, and the flag is gone as future-proofing. This is
not a defect, but the commit should not be read as proving `O_NOFOLLOW` is load-bearing in the
real write.

### 2. Nothing ties `writePrivateFile` to the constant

Both flag tests read `CLI.privateFileFlags` directly
(`Tests/CheapshotCLITests/PrivateFileFlagsTests.swift:19,41,55`). No test asserts that
`writePrivateFile` actually passes the constant to `open`.

Failure scenario: a later edit changes `Sources/CheapshotCLI/Runner.swift:399` to inline
`O_WRONLY|O_CREAT|O_EXCL`, and `testFlagSetCarriesEveryGuard` and
`testNoFollowRefusesASymlinkOnItsOwn` stay green. `O_NOFOLLOW` is silently absent from the real
open, and only the comment at `Runner.swift:397-398` warns about it. The existing behaviour test
`Tests/CheapshotCLITests/PrivateFileWriteTests.swift:50-61` would still catch a lost refusal,
but it attributes the refusal to `O_EXCL`, not to `O_NOFOLLOW`.

### 3. The drift test reads the source tree at runtime

`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:18-23` builds a path from `#filePath` and
opens `Sources/CheapshotCLI/Options.swift` on disk.

Failure scenario: the test bundle runs where the checkout is not beside it (a copied `.xctest`
bundle, a build directory moved after compilation, or a checkout reached through a symlinked
path that resolves elsewhere). The read throws and the test fails for an environmental reason,
not because the usage text drifted, though the thrown error names the file it could not read, so
it does not pose as usage drift. A CI checkout is fine; a local packaging or relocated run
is not.

### 4. The cut-off is the first occurrence of the redact MARK string

`UsageReverseDriftTests.swift:29` truncates the source at the first
`// MARK: - cheapshot redact`. The guard at `:69-78` only asserts that the first MARK comes after
`public static func parse(`, not after the parser body.

Failure scenario: someone writes that exact MARK text inside a comment in `parse`. A cut before
`case "--clipboard-out"` (`Sources/CheapshotCLI/Options.swift:282`), for example above the
`redact` refusal at `Options.swift:190`, drops `--raw` and `--clipboard-out`, so
`testExtractorFindsWiredFlagsOnly` (`UsageReverseDriftTests.swift:57-58`) fails and the gap is
caught. A cut later in `parse`, after line 282, is not caught: flags whose literals all sit after
it, such as `--newest` (`Options.swift:290`) and `--cleanshot` (`Options.swift:299`), drop out of
the extractor, and one missing from the usage text would pass. The current MARK is at
`Options.swift:404`, after `parse` ends, so there is no gap today.

### 5. The extractor only sees exact flag literals

`UsageReverseDriftTests.swift:28-35` collects only double-quoted string literals that look like
`-x` or `--x`. A flag parsed another way is invisible: `hasPrefix("--clipboard-out=")`, a name
built from parts, or a flag read from a table.

Failure scenario: a future flag is parsed with `hasPrefix`; it can be missing from the usage text
with the drift test green. The file header at `:1-6` states this limitation, and the current
parser uses only literals (`Sources/CheapshotCLI/Options.swift:249-299`), so there is no gap now.

### 6. The usage pin covers `Options.parse` only

The test reads `Options.swift`, so flags accepted outside the parser are not checked. Today
`cheapshot warm` takes no flags and is dispatched before the parser
(`Sources/CheapshotCLI/Runner.swift:8-9`).

Failure scenario: a future subcommand accepts a flag in `Runner` without going through
`Options.parse`; the usage drift test will not notice it.

### 7. The default `warn` wiring is not tested

`Tests/CheapshotCoreTests/FFmpegWarningSinkTests.swift:73` calls
`FFmpegFrameSource.standardErrorWarning` directly. No test constructs `FFmpegFrameSource`
without a sink and captures stderr through the default initializer argument at
`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:60`.

Failure scenario: the default argument is changed to a no-op, or the stored `warn` is no longer
initialized from it. `testDefaultSinkWritesTheLineToStandardError` stays green because it calls
the static function itself, and real runs go silent.

### 8. The stderr test swaps a process-wide descriptor

`FFmpegWarningSinkTests.swift:69-74` uses `dup2` to point fd 2 at a capture file for the duration
of one test.

Failure scenario: under in-process parallel test execution, another test's stderr writes land in
the capture file, or its output is swallowed. `swift test` runs test methods serially by default
and `--parallel` forks separate processes, so the exposure is low.

### 9. The fake ffmpeg depends on the output pattern being the last argument

`FFmpegWarningSinkTests.swift:18-33` takes the last argument as the output pattern and derives
the directory from it. `FFmpegFrameSource.swift:108-114` passes `f_%05d.jpg` last today.

Failure scenario: a future change appends an argument after the output pattern (a trailing
filter, `-y`, or a second output). The fixture then resolves the wrong directory, writes no
frames, and the test fails for a fixture reason rather than a code regression.

### 10. The PDF comment is accurate

`PDFSource.swift:137-139` says the layer is flattened before pairing and that layer pairs can
span line breaks. `PDFSource.swift:143` flattens the layer and `PDFSource.swift:145` pairs each OCR
line on its own, exactly as described. This is a documentation correction
with no code change and no risk.

## Test gaps

### 1. No test proves `writePrivateFile` uses `privateFileFlags`

`PrivateFileFlagsTests.swift:19,41,55` all read the constant, and the production open at
`Runner.swift:399` is untested against it. A test that fails when the open site stops using the
constant is missing. This is the same gap as risk 2.

### 2. No negative test for the drift assertion

`testWholeTokenMatcher` (`UsageReverseDriftTests.swift:85-91`) tests the matcher, and
`testExtractorFindsWiredFlagsOnly` (`:55-64`) tests the extractor, but nothing feeds a source
string with a deliberately missing flag and asserts that `testEveryParsedFlagIsInTheUsageText`
would fail. The property "the usage text must name every flag" is inferred from the positive run,
not pinned by a failing fixture.

### 3. No test of the default sink through the initializer

See risk 7. `testDefaultSinkWritesTheLineToStandardError`
(`FFmpegWarningSinkTests.swift:66-77`) proves the static function writes the line, not that
`FFmpegFrameSource()` uses it.

### 4. No test for a timestamp list longer than the frame list

`testFullTimestampListDoesNotWarn` (`FFmpegWarningSinkTests.swift:58-63`) covers equal counts.
The condition at `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:140` is `times.count <
files.count`, so a longer list should not warn; that branch is untested.

### 5. `O_NOFOLLOW` is tested only with `O_EXCL` removed

`PrivateFileFlagsTests.swift:29-47` proves `O_NOFOLLOW` in a mode production never uses.
`PrivateFileWriteTests.swift:50-61` proves the refusal through the real function but cannot tell
which flag caused it. There is no test that would fail if `writePrivateFile` lost `O_NOFOLLOW`
while keeping `O_EXCL`.

## Follow-ups

1. Add a test that constructs `FFmpegFrameSource()` with the default sink, redirects fd 2, and
   asserts the warning text, so the default wiring at `FFmpegFrameSource.swift:60` is pinned.
2. Add a negative drift test: run the missing-flag check against a small fake source string and
   assert it reports the missing flag.
3. Tighten `testRedactCutOffComesAfterTheMainParser` to assert the cut comes after the end of
   `parse`, not merely after its first line, or scan the parser body explicitly.
4. If relocated test runs matter, have `optionsSource()` (`UsageReverseDriftTests.swift:18-23`)
   `XCTSkip` with a clear message when `Options.swift` is absent. Low value today: the read error
   already names the file, and a skip would hide the check rather than fail loudly.
5. Consider a single `openPrivateFile(_ path:)` helper as the only caller of `open` with the
   flags, so the constant cannot be bypassed and the tests can observe the real call.
6. If a flag is ever parsed with `hasPrefix`, extend `parsedFlags` or list it explicitly.
7. No action for the PDF comment change; it is accurate.

## Verdict

**sound with follow-ups.**

On the two focus questions:

- `O_NOFOLLOW` test: if `O_NOFOLLOW` is removed from `CLI.privateFileFlags`
  (`Sources/CheapshotCLI/Runner.swift:392`), two tests fail.
  `testFlagSetCarriesEveryGuard` (`PrivateFileFlagsTests.swift:18-23`) fails its
  `XCTAssertEqual(f & O_NOFOLLOW, O_NOFOLLOW)`. `testNoFollowRefusesASymlinkOnItsOwn`
  (`:29-47`) then opens the symlink with `O_WRONLY` only, the control open at `:37` follows the
  link, the open at `:41` returns a valid descriptor, and `XCTAssertEqual(fd, -1)` at `:44`
  fails. So the pin does its job, by inspection and consistent with the builder's passing run.
- Warning pin: the expected string in `FFmpegWarningSinkTests.swift:54` is byte-for-byte the
  interpolated string at `FFmpegFrameSource.swift:141`, and the default sink writes the line plus
  a newline to stderr (`:68-70`), matching the old inline write.
- Usage pin: `-h` and `--help` are parser literals at `Options.swift:177`, the usage text names
  them at `Output.swift:90`, and every other flag literal before the redact MARK is named in the
  usage text. The class passes (5 tests).

No correctness defect in the commit. The follow-ups are about making the pins harder to bypass
and removing dependence on the source-tree layout.
