# Notes: video transcription pipeline, frame source to text (CHE-654)

Advisory note. Read-only: no source or test file changed, and neither `swift build` nor any
test was run for this write-up. Sources examined: `Sources/CheapshotCore/Video/FrameSource.swift`,
`Sources/CheapshotCore/Video/FFmpegFrameSource.swift`,
`Sources/CheapshotCore/Video/VideoTranscriber.swift`, the CLI caller in
`Sources/CheapshotCLI/Runner.swift` (`ffmpegTranscriber` and `runVideo`), the option parser in
`Sources/CheapshotCLI/Options.swift`, and the video tests under `Tests/CheapshotCoreTests` and
`Tests/CheapshotCLITests`. Line numbers are from this worktree at origin/main e5a2ec19 (the cited
sources and tests are unchanged since a63fa96d, where this note was first written). An
earlier inventory of the same path, `docs/analysis/test-gaps-video.md` (CHE-569), was written
against an older tree (6f0ac742); where its line numbers differ, this note is the current one.

## Purpose

`cheapshot --video` turns a screen recording into timestamped text: candidate frames in, OCR and
redaction, near-duplicate screens dropped, a transcript out. The pipeline has three layers.

1. `FrameSource` is the seam. `Sources/CheapshotCore/Video/FrameSource.swift:12-14` declares one
   method, `frames(of:maxFrames:)`, returning an `AsyncThrowingStream` of `VideoFrame`
   (`Sources/CheapshotCore/Video/FrameSource.swift:4-8`: a time and a `CGImage`). The comment at
   `Sources/CheapshotCore/Video/FrameSource.swift:10-11` says why it is image-typed rather than
   path-typed: Vision wants a `CGImage` and the app has no temp directory to manage.
2. `FFmpegFrameSource` is the CLI implementation. It runs ffmpeg once with scene detection into a
   temp directory it owns, streams the JPEGs as `CGImage`s one at a time, and deletes the
   directory when the stream ends (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:8-10`).
   It is macOS only, because it starts a child process (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:1-3`),
   and it is not sandbox-safe; the comment at the same lines says the app will use AVFoundation
   in a later phase.
3. `VideoTranscriber` is the engine. Its own summary is at
   `Sources/CheapshotCore/Video/VideoTranscriber.swift:21`: frames, OCR, redaction, drop screens
   too similar to the last one, timestamped segments. It produces a `VideoTranscript`
   (`Sources/CheapshotCore/Video/VideoTranscriber.swift:10-19`) with the segments, how many
   frames were read, how many failed, the image tokens those frames would have cost as pixels,
   and a `RedactionReport`.

The CLI wires the two together in `ffmpegTranscriber`
(`Sources/CheapshotCLI/Runner.swift:985-989`): it builds `FFmpegFrameSource(sceneThreshold: opts.scene, times: opts.frameTimes)`
and a `VideoTranscriber` with the run's dedupe threshold, minimum OCR confidence and redactor.
The defaults live in `Sources/CheapshotCLI/Options.swift:32-34` (`scene = 0.25`, `maxFrames = 200`,
`dedupe = 0.90`, `frameTimes = nil`) and in `VideoTranscriber.init`
(`Sources/CheapshotCore/Video/VideoTranscriber.swift:36-39`, `dedupe = 0.90`, `minConfidence = 0.3`,
`redactor: Redactor()`), with the default OCR closure calling
`OCR.recognizeLayout(image:minConfidence:banded:)` unbanded
(`Sources/CheapshotCore/Video/VideoTranscriber.swift:37`).

## Flow

1. The CLI checks the path exists and fails with `no such video` before the source runs
   (`Sources/CheapshotCLI/Runner.swift:993-997`).
2. `VideoTranscriber.transcribe(_:maxFrames:)` iterates `source.frames(of:maxFrames:)`
   (`Sources/CheapshotCore/Video/VideoTranscriber.swift:47`). The frame source receives the cap
   unchanged, which the CLI takes from `--max-frames` (`Sources/CheapshotCLI/Options.swift:263`)
   and defaults to 200 (`Sources/CheapshotCLI/Options.swift:32`).
3. Inside `FFmpegFrameSource.frames(of:maxFrames:)` (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:99-112`):
   it finds ffmpeg (`:100`, `findFFmpeg` at `:82-91`: PATH first, then `/opt/homebrew/bin`,
   `/usr/local/bin`, `~/.local/bin`, `/usr/bin`), checks the video exists (`:103`), and makes a
   `TempDir` under `tempBase` (`:105`), which by default is `$TMPDIR` when set and non-empty, else
   the user temp folder (`:67-74`).
4. Frame extraction is one of two paths (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:106-107`):
   scene detection (`extract`, `:114-173`) or explicit seeks (`seek`, `:178-195`) when
   `--frames-at` or `--chapters` gave times (`Sources/CheapshotCLI/Options.swift:289`, `:291`).
   Scene detection runs ffmpeg with `fps=4,mpdecimate=...,select=eq(n\,0)+gt(scene\,<threshold>),metadata=print:file=-`
   (`filterChain`, `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:95-97`), `-fps_mode vfr`,
   `-frames:v <maxFrames>` and JPEG output at quality 2 (`:117-123`). The seek path runs one
   ffmpeg per requested second with `-ss` before `-i` (`:181-186`) and keeps a frame only when
   the process exits 0 and wrote the file (`:192`).
5. `extract` parses `pts_time:` from stdout into per-frame times (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:139-148`),
   lists the `.jpg` files sorted (`:149-150`), and pairs each file with a time (`:151-167`).
   Frames are chosen by scene change, so an index is not seconds; a frame with no readable time
   takes the previous measured time, and frames after the last measured one fall back to their
   index but never below the last measured time (`:151-167`). A run with missing timestamps warns
   through the `warn` sink (`:169-171`), whose default writes one line to stderr (`:76-79`).
6. The frames come back as an unfolding stream backed by `Cursor`
   (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:110-111`, `:29-45`): one JPEG is loaded
   per pull with `loadJPEG` (`:205-208`), so a large recording is never all in memory (`:109`).
   The cursor holds the only reference to the `TempDir`; draining it deletes the directory
   immediately (`:42`), and releasing an unfinished stream deletes it in `deinit` (`:26`).
7. Back in the transcriber, each frame goes to the OCR closure
   (`Sources/CheapshotCore/Video/VideoTranscriber.swift:48-49`), its lines are joined by
   `Layout.text` (`:57`), and the text is redacted when a redactor is present (`:58-59`).
8. Empty text is dropped (`Sources/CheapshotCore/Video/VideoTranscriber.swift:60-61`), and a
   frame whose text is at least `dedupe` similar to the last kept one is dropped (`:62-63`, with
   `similarity` at `:77-83`: token-set Jaccard overlap). Kept frames become `VideoSegment`s
   (`:63-64`).
9. Redaction counts are merged into the run report only for kept frames
   (`Sources/CheapshotCore/Video/VideoTranscriber.swift:65-67`), so the total describes the
   transcript the user got rather than every duplicate screen that was OCR'd and dropped (`:65-66`).
10. The CLI formats each segment as `[mm:ss]` plus text (`Sources/CheapshotCLI/Runner.swift:1013`),
    with `stamp` giving `mm:ss` or `--:--` for a time with no `Int` value
    (`Sources/CheapshotCore/Video/VideoTranscriber.swift:87-89`). It prints the text, or a JSON
    object with `segments`, `frames`, `failed_frames`, `redactions`, `image_tokens` and
    `text_tokens` (`Sources/CheapshotCLI/Runner.swift:1015-1021`), and records a ledger row with
    `mode: "video"` whose `inputs` is the read frame count, not the extracted count
    (`Sources/CheapshotCLI/Runner.swift:1025`).

## Edge cases

Each item names the branch and what it does. Where a branch is unproven by a test, that is said
in "Test coverage".

- Missing ffmpeg: `frames()` throws a `Failure` naming PATH and the fallback locations
  (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:100-102`).
- Missing video file: `frames()` throws `no such video <path>`
  (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:103`). The CLI catches this earlier with
  its own `no such video` message (`Sources/CheapshotCLI/Runner.swift:993-997`).
- ffmpeg launch failure in `extract`: `could not launch <path>: <reason>`
  (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:126`).
- ffmpeg non-zero exit in `extract`: the message carries the exit status and the last six stderr
  lines (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:134-137`).
- ffmpeg launch failure in `seek`: the same `could not launch` throw
  (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:189`). A non-zero exit or a missing
  output file drops that timestamp instead of failing the batch (`:192`), so one bad entry
  cannot fail a run (`:176-177`).
- Temp directory cleanup on a throw: the comment at
  `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:104` says `dir` is released on the way out
  and `deinit` removes it; that covers a throw from `extract` or `seek` at `:106-107`. A
  `TempDir.init` failure (`:22-25`) throws before anything is made, so there is nothing to
  remove.
- A frame file ffmpeg wrote but `loadJPEG` cannot decode: `Cursor.next` skips it and moves to the
  next one (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:39-41`). That skip is silent:
  it does not reach `failedFrames` or `frameCount` in the transcriber, which only count OCR
  failures and OCR successes (`Sources/CheapshotCore/Video/VideoTranscriber.swift:54-56`).
- A frame Vision fails on with an ordinary error: counted as `failedFrames` and skipped
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:54`). It is not in `frameCount` or
  `imageTokens` (`:13-16`, `:55-56`).
- A Vision timeout: fails the whole run, not one frame
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:50-53`). The comment there explains that a
  stuck request would make the gate refuse every later frame and pass as a near-empty transcript
  (CHE-135).
- Every frame failing OCR: throws `OCR failed on all N frame(s); last error: ...`
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:69-71`).
- An empty frame stream, or every timestamp past the end: no throw; the transcriber returns an
  empty transcript (`Sources/CheapshotCore/Video/VideoTranscriber.swift:69-73`), and the CLI
  turns that into `no frames extracted` with exit 1 (`Sources/CheapshotCLI/Runner.swift:1006-1010`).
- Unreadable or non-finite `pts_time`: `N/A` is dropped, and `nan` or `inf` are rejected as
  unreadable (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:139-148`, CHE-412). The frame
  keeps its slot so later frames stay paired with their own lines (`:140-143`), and the fallback
  time rules apply (`:151-167`). The warning says how many were guessed (`:169-171`).
- Non-UTF8 ffmpeg stdout: the decode falls back to `""` (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:144`),
  so no time is parsed and every frame takes a fallback time.
- Redaction off (`--raw`, a nil redactor): the redact step is skipped
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:58-59`) and the report is empty.
- Redaction on: the transcript text is what the redactor returned, never the raw OCR text
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:58-59`, `:63`), and the CLI prints only
  the transcript (`Sources/CheapshotCLI/Runner.swift:1023`).
- A non-finite or huge segment time: `stamp` returns `--:--` instead of trapping in `Int(_:)`
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:87-89`, CHE-412).
- A negative finite time: `stamp` reaches `String(format:)` and gives `00:-1` today
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:87-89`); no test pins it (see Follow-ups).
- `--frames-at` with an empty list never reaches `seek`: the parser throws the usage error
  `--frames-at: no timestamps` (`Sources/CheapshotCLI/Options.swift:288`), and `--chapters` with no
  chapters throws `--chapters: no chapters in <path>` (`Sources/CheapshotCLI/Options.swift:108`).
  Only a library caller passing `times: []` gets an empty `seek` result and an empty stream
  (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:178-195`).
- A frame skipped by dedupe or blank text: still counted in `frameCount` and `imageTokens`
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:55-56`), because those count frames read,
  not segments kept.
- A run stopped early (SIGKILL): the temp folder is under `$TMPDIR` when the MCP server gives
  each run a private one, which is what cleans up after a killed run
  (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:67-70`).

## Test coverage

Covered today, with the test that reaches each branch.

- Transcriber OCR success, ordinary failure, partial failure, all-failure and timeout:
  `Tests/CheapshotCoreTests/VideoTranscriberTests.swift:28` (blank frames count tokens but make
  no segments), `:36` (one failed frame, partial success), `:51` (all fail throws), `:64`
  (a timed-out frame fails the run and no later frame is read), `:80` (an ordinary failure counts
  as one failed frame).
- Redaction counted only for kept frames: `Tests/CheapshotCoreTests/VideoTranscriberTests.swift:92`.
- Dedupe, blank-text drop, trimming and segment times: `Tests/CheapshotCoreTests/VideoDedupeTests.swift:47`
  (duplicate dropped, new screen and return kept), `:60` (dedupe 1.0 drops a reordered duplicate),
  `:71` (padded text trimmed, whitespace frame dropped).
- `similarity` and `stamp`, including non-finite and huge times:
  `Tests/CheapshotCoreTests/VideoTranscriberTests.swift:102`, `:113`;
  `Tests/CheapshotCoreTests/VideoDedupeTests.swift:83`, `:91`.
- Real-clip extraction, the max-frames cap, early release, a missing clip and the filter chain:
  `Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:39`, `:54`, `:64`, `:79`, `:87`
  (these skip without ffmpeg except the pure ones).
- Explicit times, ordering and a timestamp past the end:
  `Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:110`, `:123`.
- `times` dedupe and sort, `seek` dropping a past-end entry and a non-zero exit, `findFFmpeg`
  on PATH, and `loadJPEG` on a non-image:
  `Tests/CheapshotCoreTests/FFmpegSeekStubTests.swift:53`, `:57`, `:61`, `:69`, `:87`, `:102`, `:109`.
- `extract` arguments, pts parsing, the non-finite rejection, mid-list and trailing timestamp
  repair, the non-zero exit tail and the launch prefix:
  `Tests/CheapshotCoreTests/FFmpegExtractStubTests.swift:44`, `:75`, `:99`, `:126`, `:144`, `:157`.
- The missing-timestamp warning through the sink, and the default sink's exact stderr line:
  `Tests/CheapshotCoreTests/FFmpegWarningSinkTests.swift:51`, `:58`, `:66`.
- `defaultTempBase` and that the default source reads `TMPDIR`:
  `Tests/CheapshotCoreTests/FFmpegTempBaseTests.swift:12`, `:16`, `:22`.
- The OCR caller pin for the unbanded `recognizeLayout` call:
  `Tests/CheapshotCoreTests/OCRCallerPinTests.swift:51`.
- CLI: missing file as a JSON error entry, an unreadable real file, stats and JSON carrying
  `failed_frames`, and the ledger row counting read frames only:
  `Tests/CheapshotCLITests/RunnerTests.swift:516`, `:525`, `:840`, `:860`, through the seam at
  `Tests/CheapshotCLITests/RunnerTests.swift:819-835`.

Not covered, from reading the tests above.

1. The `could not launch` throw inside `seek` (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:189`).
   `Tests/CheapshotCoreTests/FFmpegExtractStubTests.swift:157` exercises `extract`, not `seek`,
   and `frames(times:)` cannot reach it with a missing path because the executable check at
   `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:100` throws first.
2. Temp-dir cleanup when `extract` throws inside `frames()`
   (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:104-107`). Every `extract` test passes
   `into:` directly (`Tests/CheapshotCoreTests/FFmpegExtractStubTests.swift:47`, `:89`, `:117`,
   `:139`), so no `TempDir` exists on that throw path.
3. The undecodable-frame skip in `Cursor.next`
   (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:39-41`). `loadJPEG` is tested directly
   (`Tests/CheapshotCoreTests/FFmpegSeekStubTests.swift:109`) and the frames tests use real
   JPEGs, so the skip-and-continue branch is not driven.
4. `TempDir.init` create failure (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:22-25`);
   every test passes an existing writable base.
5. An empty frame stream (`Sources/CheapshotCore/Video/VideoTranscriber.swift:69-73`):
   `Tests/CheapshotCoreTests/VideoTranscriberTests.swift:51` covers only the all-failed case.
6. The `maxFrames` pass-through (`Sources/CheapshotCore/Video/VideoTranscriber.swift:47`): the
   test sources ignore the argument or never let the cap bite.
7. `stamp(-1)`: no test pins the `00:-1` output
   (`Sources/CheapshotCore/Video/VideoTranscriber.swift:87-89`).
8. The `?? "unknown"` fallback in the all-failed message
   (`Sources/CheapshotCore/Video/VideoTranscriber.swift:70`) is unreachable today, because
   `failedFrames > 0` implies `lastError` was set at `:54`.

## Follow-ups

Advisory only. Nothing here changes behaviour in this note.

- Test 1 above (seek launch failure) is the one user-visible message with no test; a direct
  `seek(ffmpeg: "/nonexistent/...", ...)` call would prove it.
- Test 2 and 3 above cover cleanup and a silently skipped frame; both are stub-script tests in
  the existing `FFmpegExtractStubTests` style, with no ffmpeg needed.
- The undecodable-frame skip (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:39-41`) is
  invisible in every count the user sees: the transcriber counts OCR failures only
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:54`). If a skipped frame should be
  reported, the `FrameSource` seam would need to carry that count, which is a design change, not
  a test.
- `stamp` of a negative finite time gives `00:-1`
  (`Sources/CheapshotCore/Video/VideoTranscriber.swift:87-89`). Pinning it to `00:00` or `--:--`
  would change today's output, so it needs a decision before a test can pin it.
- The `?? "unknown"` at `Sources/CheapshotCore/Video/VideoTranscriber.swift:70` is dead code;
  either drop it or leave a comment saying why it stays. No test is warranted.
- The iOS app path has no `FrameSource` yet: `FFmpegFrameSource` is macOS only
  (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:1-3`) and the comment at `:8-10` says the
  app will use AVFoundation in a later phase. `VideoTranscriber` itself is portable; it takes
  any `FrameSource` (`Sources/CheapshotCore/Video/VideoTranscriber.swift:30`, `:36`).
- This note and `docs/analysis/test-gaps-video.md` overlap. That one is an older inventory at
  6f0ac742; if it is kept, its line numbers should be refreshed or it should point here.
