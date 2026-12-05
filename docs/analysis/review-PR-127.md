# Advisory review: PR #127, ffmpeg extract/seek and video dedupe stubs (CHE-167..169)

Reviewed commit: `03d0e9d7a44213d20cfbb0e2bf98356bf6443e72`, "tests: pin ffmpeg extract/seek and video dedupe (CHE-167..169) (#127)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at origin/main `e6b98f94`. The commit adds only test files, so the source line numbers cited from `03d0e9d` hold for `Sources/CheapshotCore/Video/FFmpegFrameSource.swift` and `Sources/CheapshotCore/Video/VideoTranscriber.swift` at that commit. The one later change to `FFmpegFrameSource.swift` adds the `warn` sink in the initializer and shifts the line numbers after it down by ten; where a current-tree line is meant, it is labelled. The builder reports a `swift build` and a filtered run of the three classes (`FFmpegExtractStubTests`, `FFmpegSeekStubTests`, `VideoDedupeTests`): 15 tests, 0 failures. The real-ffmpeg results quoted in risks 1, 3 and 6 were measured in the morning review with the seek argument list run by hand against a generated 4 second clip (ffmpeg 6.0). No source or test file was changed.

## Summary

PR #127 adds three test files: `Tests/CheapshotCoreTests/FFmpegExtractStubTests.swift` (94 lines), `Tests/CheapshotCoreTests/FFmpegSeekStubTests.swift` (115 lines) and `Tests/CheapshotCoreTests/VideoDedupeTests.swift` (95 lines). The ffmpeg files put a shell script on disk in place of the binary and call the internal `extract` and `seek` through `@testable`, so no real ffmpeg and no video file are needed. The dedupe file yields a real bitmap from a `FrameSource` fake and scripts the OCR closure, so Vision never sees a frame.

The extract stubs are close to the behaviour they claim. They pin the argument list, the `pts_time` parse and the index-seconds fallback, the `.jpg`-only file filter, the six-line stderr tail on a non-zero exit and the launch-failure prefix (`FFmpegExtractStubTests.swift:44-92`). The seek stub pins the requested `-ss` values, the drop on a past-end timestamp and the drop on a non-zero exit that still left a file behind (`FFmpegSeekStubTests.swift:69-96`). The dedupe tests pin the last-kept comparison, the token-set similarity at threshold 1.0, trimming, the blank-frame drop, the past-hour stamp and the image-token count (`VideoDedupeTests.swift:47-95`).

The gap that matters is in the seek stub: it records only the `-ss` value, never where `-ss` sits relative to `-i`, so a seek that moved to an output seek, or passed a wrong input path, would pass every test in this PR. The extract stub's filter-chain assertion is tautological because it compares against the same function `extract` calls, but an existing real-ffmpeg test pins the literal string. None of the gaps lets a wrong frame or a wrong time through the suite today; each is a follow-up.

## Correctness risks

1. **The seek stub does not pin `-ss` before `-i`, so an output seek would pass.** The stub finds the value after `-ss` and records only that value (`FFmpegSeekStubTests.swift:33-38`); it never records the position. `seek` places `-ss` before `-i` for an input seek (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:146`), and the doc comment says why: it jumps to the nearest keyframe instead of decoding the whole file per frame (`FFmpegFrameSource.swift:136-138`). Move `-ss` after `-i` and the stub still writes the same file at the same value, the `ss.txt` assertion still matches (`FFmpegSeekStubTests.swift:81-82`), and the frame and time assertions still pass. Real ffmpeg then still writes the right frame and exits 0 (measured), but decodes from the start for every timestamp. No test in the tree asserts the position. Severity: a performance regression, not a wrong frame, but the stub cannot tell the two apart.

2. **The seek stub never validates the input path.** `testSeekDropsPastTheEndAndKeepsWrittenFrames` builds a `video` URL (`FFmpegSeekStubTests.swift:71`) but never writes that file, and the stub ignores `-i` entirely (`FFmpegSeekStubTests.swift:26-45`). A `seek` that passed the wrong `-i`, or no `-i`, would still produce the expected frames. The real-ffmpeg test `testExplicitTimesYieldOneFrameEachInOrder` uses a real clip (`Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:110-120`), so the path is covered there, but the stub file alone cannot catch it.

3. **The seek stub cannot show `-frames:v 1`, `-q:v 2`, `-an` or `-sn`.** It always writes exactly one file to its last argument and exits 0 below 5 (`FFmpegSeekStubTests.swift:39-44`), so a broken `seek` that dropped `-frames:v 1` still passes. Only the `-ss` value and the fact that the output path is the last argument are pinned. `seek` builds those flags at `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:146-147`. Dropping `-frames:v 1` is not harmless with a real binary: ffmpeg 6.0 writes the first image, then refuses a second write to the same name and exits 234 (measured), so the exit check at `FFmpegFrameSource.swift:153` would drop every requested frame. The real-ffmpeg `testExplicitTimesYieldOneFrameEachInOrder` (`FFmpegFrameSourceTests.swift:110-120`) would catch that, but it skips where ffmpeg is not installed (`FFmpegFrameSourceTests.swift:20`), and this stub file alone cannot.

4. **The extract stub ignores `-vf` and `-frames:v`, and its filter assertion is tautological.** `frameStub` writes three fixed `.jpg` files and a `notes.txt`, and prints two metadata lines regardless of its arguments (`FFmpegExtractStubTests.swift:30-42`). The argument assertion does pin the exact list (`FFmpegExtractStubTests.swift:57-64`), but the `-vf` element is compared against `FFmpegFrameSource.filterChain(threshold: 0.3)` (`FFmpegExtractStubTests.swift:59`), the same function `extract` calls (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:100`), so a wrong filter string still passes this test. The literal is pinned only by `FFmpegFrameSourceTests.testFilterChainMatchesSpec` (`FFmpegFrameSourceTests.swift:88`). Because the stub ignores `-frames:v`, this test also cannot show that `maxFrames` caps the output; that is pinned by the real-ffmpeg `testMaxFramesCapsKeptFrames` (`FFmpegFrameSourceTests.swift:54-60`). Severity: low, since both properties are pinned elsewhere.

5. **The extract fallback invents seconds, and PR #127 does not assert the warning.** `extract` gives frames past the printed timestamps their list index as seconds and writes a warning to stderr (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:130-133`). `testExtractArgsTimesAndFiles` pins the fallback values `[0, 1.5, 2]` (`FFmpegExtractStubTests.swift:50-51`) but does not capture the warning, which goes to the test process's stderr. A regression that dropped the warning would still pass this file. The current tree adds a `warn` sink and `FFmpegWarningSinkTests` (`Tests/CheapshotCoreTests/FFmpegWarningSinkTests.swift:51-63`), so the gap is closed later, not by PR #127.

6. **The seek stub's past-end model is an assumption about ffmpeg.** The stub treats a timestamp of 10 or more as "exit 0, no file" (`FFmpegSeekStubTests.swift:39-44`), and `seek` keeps a frame only when the exit is 0 and the file exists (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:153`). If a future ffmpeg writes a frame past the end, `seek` would keep it at the requested time, and the stub would still pass because it hard-codes the no-file case. The real-ffmpeg `testTimeBeyondEndIsSkipped` (`FFmpegFrameSourceTests.swift:123-130`) checks this against whatever ffmpeg the test machine has, and ffmpeg 6.0 behaves as the stub assumes: exit 0, no file, for `-ss 99` on a 4 second clip (measured). So this is version drift, not a defect.

7. **`seek` accepts any exit-0 file without checking it decodes.** `seek` appends a pair on exit 0 plus file existence (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:153`); the stub writes empty files (`FFmpegSeekStubTests.swift:40`) and the test only checks existence (`FFmpegSeekStubTests.swift:79-80`). The public `frames()` path filters through `loadJPEG` in `Cursor.next()` (`FFmpegFrameSource.swift:40`, `:166-169`), so a corrupt file is dropped before it reaches a caller, but `seek` itself only promises that the file exists, not that it decodes. Not a leak, but worth knowing.

## Test gaps

1. **No test pins `-ss` before `-i`.** The seek stub records only the value (`FFmpegSeekStubTests.swift:33-38`). An argument assertion like the extract test's (`FFmpegExtractStubTests.swift:57-64`) would close it. This is the one gap that could hide a real regression, because no other test in the tree asserts the position.

2. **The seek stub does not create or check the input video.** `testSeekDropsPastTheEndAndKeepsWrittenFrames` points at `tmp/clip.mp4` (`FFmpegSeekStubTests.swift:71`) but never writes it, so a wrong `-i` path passes.

3. **The seek stub does not pin the full seek argument list.** `-frames:v 1`, `-q:v 2`, `-an` and `-sn` are never parsed or asserted (`FFmpegSeekStubTests.swift:26-45`), so a broken arg list passes.

4. **The extract filter-chain assertion is tautological.** It compares against `FFmpegFrameSource.filterChain` itself (`FFmpegExtractStubTests.swift:59`); the literal string is pinned only by `FFmpegFrameSourceTests.swift:88`.

5. **The extract stub ignores `-frames:v`, so `maxFrames` wiring is not shown by PR #127** (`FFmpegExtractStubTests.swift:30-42`). It is pinned by `FFmpegFrameSourceTests.swift:54-60` with a real ffmpeg.

6. **No test loads a real JPEG through the stub.** `testLoadJPEGOnPlainTextReturnsNil` covers only the nil case (`FFmpegSeekStubTests.swift:109-113`), and the stub writes empty files (`FFmpegSeekStubTests.swift:40`), so the positive `loadJPEG` path (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:166`) is exercised only by the real-ffmpeg tests (`FFmpegFrameSourceTests.swift:44-50`).

7. **The dedupe tests do not distinguish "last kept" from "last seen".** A blank frame is dropped before the similarity check (`Sources/CheapshotCore/Video/VideoTranscriber.swift:60-62`), so `lastText` stays the pre-blank screen. `testPaddedTextIsTrimmedAndABlankFrameIsDropped` has a blank frame (`VideoDedupeTests.swift:72`) but its next frame is a new screen, so both "last kept" and "last seen" give the same result (`VideoDedupeTests.swift:75-76`). No test feeds a blank frame and then a repeat of the pre-blank screen to prove the repeat is still dropped.

8. **The dedupe tests pass `redactor: nil`, so they do not cover the kept-only redaction count** (`VideoDedupeTests.swift:49`, `:62`, `:73`; the count is at `Sources/CheapshotCore/Video/VideoTranscriber.swift:65-67`). That is covered by `VideoTranscriberTests.testRedactionsCountOnlyKeptFrames` (`Tests/CheapshotCoreTests/VideoTranscriberTests.swift:92-100`), not by PR #127.

9. **The dedupe tests do not cover the failure paths.** `failedFrames` is only asserted 0 (`VideoDedupeTests.swift:55`), and no frame fails OCR, so the all-fail throw (`Sources/CheapshotCore/Video/VideoTranscriber.swift:69-70`) and the timeout rethrow (`:53`) are not exercised here. `VideoTranscriberTests.swift:36-90` covers them.

10. **The scripted OCR counter is not thread-safe.** `Script` holds a plain mutable `n` (`VideoDedupeTests.swift:32-38`). Today `transcribe` pulls frames and calls OCR serially (`Sources/CheapshotCore/Video/VideoTranscriber.swift:47-49`), so it is safe; if OCR ever runs concurrently the counter races and the test becomes flaky. Minor.

## Follow-ups

1. **Add a full-argv assertion to the seek stub.** Record `"$@"` to a file the way the extract stub does (`FFmpegExtractStubTests.swift:33`) and assert that `-ss` precedes `-i`, plus `-frames:v 1`, `-q:v 2`, `-an`, `-sn` and the input path. This closes risks 1, 2 and 3 and test gaps 1, 2 and 3 in one change.

2. **Create a tiny input file in the seek tests, or check the `-i` argument in the argv assertion,** so a wrong path fails without a real video.

3. **Make the extract stub honour `-frames:v`** (write only N files) so `maxFrames` wiring is shown without a real ffmpeg, and either assert the literal filter string or note that `FFmpegFrameSourceTests.swift:88` already pins it.

4. **Add a dedupe test for "blank frame, then a repeat of the screen before the blank"** to distinguish last-kept from last-seen (risk 7 / gap 7).

5. **Optionally write a minimal real JPEG in a stub** (assembled from parts, per the repo fixture rule) so `loadJPEG`'s positive path is covered without a real ffmpeg (gap 6).

6. **Keep these tests macOS-only and independent of a real ffmpeg.** They start a child process, so `#if os(macOS)` is correct (`FFmpegExtractStubTests.swift:1-2`, `FFmpegSeekStubTests.swift:1-2`), and their value is that they run on a Mac with no ffmpeg installed.

## Verdict

sound with follow-ups

The stubs are close enough for the behaviours they claim: exit status, file presence, `pts_time` parsing, the index-seconds fallback, the stderr tail, dedupe, the stamp and the token count. The extract path is pinned well. The seek path is pinned on values but not on argument position or the input path, so an output seek or a wrong `-i` would pass every test in this PR, and no other test in the tree asserts the `-ss` position either. A dropped `-frames:v 1`, which real ffmpeg turns into an exit 234 and so a lost frame, is caught only by the real-ffmpeg tests, which skip where ffmpeg is not installed. The extract filter assertion is tautological, but the literal is pinned by an existing test. None of the gaps lets a wrong frame or a wrong time through the suite today; each is a follow-up.
