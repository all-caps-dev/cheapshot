# Test gaps: video frame sources and transcriber (CHE-569)

Read-only analysis. Sources examined: `Sources/CheapshotCore/Video/FrameSource.swift`,
`Sources/CheapshotCore/Video/FFmpegFrameSource.swift`,
`Sources/CheapshotCore/Video/VideoTranscriber.swift`. Tests matched by grep across
`Tests/CheapshotCoreTests` and `Tests/CheapshotCLITests`. No source or test file was changed,
and neither `swift test` nor ffmpeg was run. Tree: current tree origin/main 6f0ac742 (a
test-gap inventory, so there is no reviewed commit); line numbers are checked against it.

## Summary

The video path is well covered on its happy paths and on the CHE-412 timestamp-repair work:
real-clip extraction, explicit seeks, pts parsing (including NaN and infinity), the temp-dir
lifecycle for drained and early-released streams, transcriber dedupe, redaction counting,
failed-frame counting and Vision timeouts all have direct tests. The gaps cluster in error and
degraded-input branches that no test drives: the seek launcher's failure path, cleanup when
`extract` throws inside `frames()`, a frame file that cannot be decoded, a machine with no
ffmpeg at all, a temp base that cannot be created, malformed ffmpeg stdout, and the empty
stream and `maxFrames` pass-through on the transcriber. None of these is a redaction
regression risk; all are failure-reporting or cleanup paths. Ranked by what a user would
notice, the seek launch failure, the `frames()` throw cleanup and the undecodable-frame skip
come first.

## Covered

Every entry gives the source branch and the test that reaches it.

- `FrameSource.swift:12-14`: protocol declaration only, no executable branches, nothing to
  cover.
- `FFmpegFrameSource.swift:26` TempDir deinit and `:42` drained-dir deletion: reached by
  `FFmpegFrameSourceTests.swift:39` (three-change clip, no leftover dir), `:54` (max-frames
  cap), `:64` (early release), `:110` and `:123`.
- `FFmpegFrameSource.swift:57-65` init, including the `times` dedupe and sort at `:62`:
  `FFmpegSeekStubTests.swift:53` (deduped and sorted), `:57` (nil), `:61` (empty).
- `FFmpegFrameSource.swift:71-74` defaultTempBase TMPDIR branch and fallback:
  `FFmpegTempBaseTests.swift:12`, `:16`, `:22`.
- `FFmpegFrameSource.swift:77-79` standardErrorWarning: `FFmpegWarningSinkTests.swift:66`
  captures the exact stderr line.
- `FFmpegFrameSource.swift:84-87` findFFmpeg PATH hit: `FFmpegSeekStubTests.swift:102`.
  `:88-89` fallback locations: `FFmpegFrameSourceTests.swift:92`.
- `FFmpegFrameSource.swift:95-97` filterChain: `FFmpegFrameSourceTests.swift:87` pins the
  whole string.
- `FFmpegFrameSource.swift:100-102` missing-ffmpeg guard: `FFmpegFrameSourceTests.swift:102`
  with an explicit bad path. `:103` missing-video guard: `FFmpegFrameSourceTests.swift:79`
  (`RunnerTests.swift:516` stops at the CLI's own guard, `Runner.swift:992`, before the source runs).
- `FFmpegFrameSource.swift:106-111` frames() with explicit times, scene extraction and the
  unfolding stream: `FFmpegFrameSourceTests.swift:110`, `:123`, `:39`, `:54`, `:64`.
- `FFmpegFrameSource.swift:126` extract launch failure ("could not launch"):
  `FFmpegExtractStubTests.swift:157`.
- `FFmpegFrameSource.swift:134-137` non-zero exit with the six-line stderr tail:
  `FFmpegExtractStubTests.swift:144`.
- `FFmpegFrameSource.swift:144-148` pts_time parsing, the unparseable `N/A` path and the
  non-finite rejection at `:147`: `FFmpegExtractStubTests.swift:44`, `:75`, `:99`, `:126`,
  and `FFmpegWarningSinkTests.swift:51`.
- `FFmpegFrameSource.swift:149-150` JPEG listing and the non-frame filter:
  `FFmpegExtractStubTests.swift:44` asserts `notes.txt` is not a frame.
- `FFmpegFrameSource.swift:155-167` the measured, previous-time and index fallback branches:
  `FFmpegExtractStubTests.swift:99` (middle gap), `:126` (trailing frames never run
  backwards), `FFmpegWarningSinkTests.swift:51` (short timestamp list).
- `FFmpegFrameSource.swift:169-171` missing-timestamp warning: `FFmpegWarningSinkTests.swift:51`
  (warns) and `:58` (silent when complete).
- `FFmpegFrameSource.swift:180-192` seek arguments, past-the-end drop, non-zero-exit drop and
  file check: `FFmpegSeekStubTests.swift:69`, `:87`.
- `FFmpegFrameSource.swift:205-208` loadJPEG returning nil on a non-image file:
  `FFmpegSeekStubTests.swift:109`; the non-nil decode is reached by the real-clip tests,
  `FFmpegFrameSourceTests.swift:39`.
- `VideoTranscriber.swift:49-54` OCR success, the ordinary-failure continue and the
  timed-out-frame throw: `VideoTranscriberTests.swift:36`, `:51`, `:64`, `:80`.
- `VideoTranscriber.swift:55-56` frame and token counting: `VideoTranscriberTests.swift:28`,
  `:36`, `VideoDedupeTests.swift:47`.
- `VideoTranscriber.swift:58-59` and `:67` redaction and the kept-frame-only count merge:
  `VideoTranscriberTests.swift:92`.
- `VideoTranscriber.swift:60-64` blank-text drop, dedupe drop and segment append:
  `VideoDedupeTests.swift:47`, `:60`, `:71`.
- `VideoTranscriber.swift:69-71` the all-frames-failed throw: `VideoTranscriberTests.swift:51`.
- `VideoTranscriber.swift:77-83` similarity: `VideoTranscriberTests.swift:102`,
  `VideoDedupeTests.swift:91`.
- `VideoTranscriber.swift:87-90` stamp, including the non-Int guard: `VideoTranscriberTests.swift:102`,
  `:113`, `VideoDedupeTests.swift:83`.
- CLI wiring: `RunnerTests.swift:801-855` drives the transcriber seam (stats, JSON,
  failed_frames, ledger inputs); `:516` covers the CLI's missing-file guard (`Runner.swift:992`,
  ahead of the source) and `:525` the real-source unreadable path (skipped without ffmpeg). `OCRCallerPinTests.swift:51` pins the unbanded `recognizeLayout`
  call at `VideoTranscriber.swift:37`.

## Not covered

Ranked by user impact. Each item names the source line, the test file or grep that found no
match, and a one-line test idea.

1. `FFmpegFrameSource.swift:189`: the `could not launch` throw inside `seek`. Grep for
   `could not launch` finds only `FFmpegExtractStubTests.swift:162`, which exercises
   `extract`, never `seek`. Test idea: call `seek` directly with a nonexistent ffmpeg path
   and assert a `Failure` whose message starts "could not launch". `frames(times:)` cannot reach
   it with a missing path, because the executable check at `:100` throws first.
2. `FFmpegFrameSource.swift:104-107`: temp-dir cleanup when `extract` throws inside
   `frames()`. The comment promises deinit removes it, but every `extract` test passes
   `into:` directly (`FFmpegExtractStubTests.swift:47`, `:89`, `:117`, `:139`), so no
   `TempDir` exists on the throw path. Test idea: run `frames()` against a stub ffmpeg that
   exits non-zero, catch the throw, and assert no `cheapshot-` directory remains.
3. `FFmpegFrameSource.swift:39-41`: Cursor.next skips a frame file whose `loadJPEG` returns
   nil. `FFmpegSeekStubTests.swift:109` tests `loadJPEG` directly and the frames tests use
   real JPEGs, so the skip-and-continue branch is never taken. Test idea: a stub that writes
   one zero-byte `.jpg` and one valid `.jpg`; assert only the valid frame is yielded.
4. `FFmpegFrameSource.swift:90-91` and `:100-102`: `findFFmpeg` returning nil when
   `ffmpegPath` is nil. `FFmpegFrameSourceTests.swift:102` passes an explicit bad path and
   `FFmpegSeekStubTests.swift:102` passes a PATH. The throw at `:101` is reached by
   `FFmpegFrameSourceTests.swift:102-106` (explicit bad path), but only as a throw: the
   message text is not asserted and `findFFmpeg` returning nil (`:90`) is never driven. Test idea: add a seam for the fallback list (or the environment) so
   `findFFmpeg` returns nil, then assert the "ffmpeg not found on PATH, ..." Failure.
5. `FFmpegFrameSource.swift:22-25`: `TempDir.init` createDirectory failure. Every test passes
   an existing writable temp base. Test idea: pass a `tempBase` that is an existing regular
   file; assert `frames()` throws and leaves nothing behind.
6. `FFmpegFrameSource.swift:144-145`: non-UTF8 stdout and a stdout line without
   `pts_time:`. Every stub prints UTF-8 pts lines (`FFmpegExtractStubTests.swift:30-42`), so
   the `?? ""` fallback is unexercised. The `continue` guard is reached only by the real-clip
   tests (`FFmpegFrameSourceTests.swift:39`, skipped without ffmpeg), because real
   `metadata=print` output also carries `lavfi.scene_score=` lines; no stub pins it. The
   stdout is decoded as one buffer, so a single invalid byte turns all of it into `""` and
   no time is parsed. Test ideas, two stubs: one whose stdout holds an invalid UTF-8 byte
   plus a pts line, asserting no time is parsed; one with valid UTF-8, a noise line and one
   pts line, asserting the valid time is parsed and the noise line skipped.
7. `FFmpegFrameSource.swift:149-150`: `extract` with zero `.jpg` files (and the `try?`
   fallback to `[]` when `contentsOfDirectory` fails). Test idea: a stub that writes only
   `notes.txt`; assert an empty result and no warning.
8. `FFmpegFrameSource.swift:106-107`: `frames(times: [])`. `FFmpegSeekStubTests.swift:61`
   only checks that init keeps the empty array; the empty `seek` run and its cleanup are not
   driven. Test idea: `frames(of:maxFrames:)` with `times: []` yields zero frames and removes
   the temp dir.
9. `FFmpegFrameSource.swift:178-195`: `seek` when every timestamp is past the end.
   `FFmpegFrameSourceTests.swift:123` keeps one valid frame, so the all-dropped case is not
   tested. Test idea: `frames(times: [99])` yields zero frames and leaves no directory.
10. `VideoTranscriber.swift:47`: the `maxFrames` pass-through to the frame source.
    `VideoTranscriberTests.swift:6-16` ignores the argument; `VideoDedupeTests.swift:21` honours
    it with `times.prefix(maxFrames)`, but every call passes 10 with at most four times, so the
    cap never bites and the wiring is unproven. Test idea: a recording source that asserts the
    value equals the `transcribe` argument.
11. `VideoTranscriber.swift:69-71`: an empty frame stream (`frameCount == 0`,
    `failedFrames == 0`) returns an empty transcript without throwing.
    `VideoTranscriberTests.swift:51` covers only the all-failed case. Test idea: a source
    that yields nothing; assert no throw, zero segments, zero counts.
12. `VideoTranscriber.swift:87-90`: `stamp` of a negative finite time reaches
    `String(format:)` and yields `"00:-1"`. Test idea: pin `stamp(-1)` to the intended
    output (clamp to `00:00` or treat as `--:--`).
13. `VideoTranscriber.swift:70`: the `?? "unknown"` fallback is unreachable, because
    `failedFrames > 0` implies `lastError` was set. No test can reach it without a new
    error path; note it rather than test it.
14. `VideoTranscriber.swift:82`: similarity of two disjoint non-empty sets. The line is
    reached with disjoint sets by `VideoDedupeTests.swift:47` (the new screen is kept), but no
    test pins the value; the direct assertions are 1.0, 0.5 and the empty cases
    (`VideoTranscriberTests.swift:103-106`). Test idea: `similarity("a", "b") == 0`.
15. `FFmpegFrameSource.swift:134-137`: non-zero exit with empty stderr, so the tail is `""`.
    `FFmpegExtractStubTests.swift:144` always prints eight lines. Test idea: a silent stub
    exiting 3; assert the message is exactly "ffmpeg exited 3\n".
16. `FFmpegFrameSource.swift:150`: only lowercase `.jpg` is counted; an uppercase `.JPG` is
    dropped. Low value: the output pattern `f_%05d.jpg` (`:123`) is always lowercase, so real
    ffmpeg never writes `.JPG`. Test idea: a stub writing both; assert only the lowercase file
    is returned.

## Follow-ups

- Suggested new test file: `Tests/CheapshotCoreTests/FFmpegErrorPathTests.swift` (macOS
  only), holding items 1 to 9 and 15 to 16 as stub-script tests. Stub scripts keep them
  ffmpeg-free and fast, matching the existing `FFmpegExtractStubTests` pattern.
- Suggested additions to `VideoTranscriberTests.swift`: items 10, 11 and 14. Item 12 needs
  a decision on the intended stamp of a negative time before it can be pinned.
- Item 13 (`?? "unknown"`) is dead code today. Either drop it or leave a comment saying why
  it stays; no test is warranted.
- Priority if only a few are added: 1, 2 and 3. They cover a user-visible failure message,
  a temp-dir leak on a failed run, and a silently skipped frame.
- No production code change is needed for any of these except possibly item 12, where
  pinning `stamp(-1)` to `00:00` or `--:--` would change today's `"00:-1"`; the other
  branches already behave as commented, they are just unproven.
