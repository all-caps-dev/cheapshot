# Review of PR #6: `--frames-at` and `--chapters` for cut-free screens

Advisory review of squash commit `157ccf4`, merged. Nothing in this document ships code; no
source or test file was changed. Read with `git log -p -1 157ccf4`, `git diff 157ccf4~1 157ccf4`,
and the current tree at `e6b98f94` (no file cited here changed between `973bc57e`, where the
review was written, and `e6b98f94`). Concrete inputs were run through a build of `e6b98f94`.

Line numbers below are the current tree. The constructs the commit added sit at
Options.swift:165-171 and FFmpegFrameSource.swift:133-151 in `157ccf4`; the code is unchanged in
the current tree apart from the warning sink added later to `extract`.

**Scope.** The parser for `--frames-at` and `--chapters` (Options.swift:73-117, 283-289, 346,
367), the seek path (FFmpegFrameSource.swift:97-98, 149-166), the tests the commit added
(OptionsTests.swift:164-215, FFmpegFrameSourceTests.swift:108-130), and the docs
(video.md:96-117, README.md:54).

**TLDR:** Parsing is solid on the three named cases: out-of-order times are sorted, duplicates
are collapsed, bad formats are rejected with a clear message, and a time past the end is dropped
without failing the run. Two real risks survive: the seek path throws away ffmpeg's stderr, so a
time that fails for any reason is dropped as silently as a time past the end, and a run where every
time fails says only "no frames extracted"; and `--max-frames` is silently ignored when times are
set. The tests never assert what ffmpeg was actually told to do,
and never check that the frame returned is from the requested second. Verdict: sound with
follow-ups.

## Summary

The commit adds `Options.frameTimes` (Options.swift:33), parsed from `--frames-at`
(Options.swift:283-287) or from a yt-cc `meta.json` through `--chapters`
(Options.swift:288-289, `chapterMidpoints` at 98-117). `Options.parseTimestamp` (73-93) accepts
`SS`, `SS.s`, `MM:SS` and `HH:MM:SS`, rejects a fraction on any field but the last, and rejects a
minutes or seconds field of 60 or more. The parser trims each comma-separated entry and then
sorts and dedupes the result through `Set` (287). Both flags are refused without `--video` at
Options.swift:367, and `Runner.ffmpegTranscriber` passes the times into
`FFmpegFrameSource(sceneThreshold:times:)` (Runner.swift:945).

On the named focus cases:

| Case | Behaviour | Where |
|---|---|---|
| Out of order | Accepted, sorted ascending | Options.swift:287; FFmpegFrameSource.swift:62 |
| Duplicates | Accepted, collapsed by `Set` | Options.swift:287; FFmpegFrameSource.swift:62 |
| Past the end | ffmpeg writes no file, entry dropped, run continues | FFmpegFrameSource.swift:163; tested at FFmpegFrameSourceTests.swift:121-128 |
| Bad format | `UsageError`, e.g. `1:2:3:4`, `-4`, `1:60`, empty string | Options.swift:76-90; tested at OptionsTests.swift:174-179, 182-188 |
| No chapters | `UsageError: --chapters: no chapters in ...` | Options.swift:107; tested at OptionsTests.swift:206-215 |

The seek path (FFmpegFrameSource.swift:149-166) runs one ffmpeg per requested second with `-ss`
before `-i`, `-frames:v 1`, and writes `s_%05d.jpg`. It reports the requested time rather than the
container pts (163). The tests added are `testExplicitTimesYieldOneFrameEachInOrder` and
`testTimeBeyondEndIsSkipped` (FFmpegFrameSourceTests.swift:108-130), plus the parser and chapter
tests (OptionsTests.swift:164-215).

The implementation does what the docs claim for the happy path. The risks below are about the
paths the docs do not describe: what happens when ffmpeg itself fails, what `--max-frames` means
when times are set, and what the chapter file is assumed to contain.

## Correctness risks

1. **Seek failures lose their cause (medium).** `seek` reads ffmpeg's stderr and discards it
   (FFmpegFrameSource.swift:161) and only appends a frame when the process exited 0 and the file
   exists (163). A non-zero exit, a decode error or a permission error produces no frame, no
   warning and no throw, exactly like a time past the end. `extract` does the opposite and throws
   with the last six stderr lines (125-128). If every timestamp fails, the CLI does not report
   success: `frames(of:)` returns an empty stream (97-102), and the runner's older zero-frame
   guard exits 1 with `cheapshot: no frames extracted` (Runner.swift:965-968). Measured: random
   bytes saved as `junk.mp4` and a clip cut to a third of its bytes both give `cheapshot: no
   frames extracted`, exit 1, with `--frames-at`, while scene mode on the same `junk.mp4` prints
   ffmpeg's `moov atom not found` line. So the all-fail case is visible but unexplained, and a
   partial failure (one bad time among good ones) exits 0 with a frame missing and nothing said.
   This is the widest gap in the change.

2. **`--max-frames` is ignored when times are set (medium).** `frames(of:maxFrames:)` sends the
   times straight to `seek` and never passes `maxFrames` (FFmpegFrameSource.swift:97-98), and
   `seek` has no cap parameter (149). `--max-frames` is documented as a cap on how many frames a
   recording contributes (video.md:91). With `--chapters` on a 40-chapter talk the cap does
   nothing: 40 ffmpeg processes run and 40 frames are OCR'd. `--frames-at` with a long list
   behaves the same. Measured: `--video clip.mp4 --frames-at 0,1,2,3 --max-frames 1` reads 4
   frames. Either honour the cap in `seek` or reject the combination with a usage
   error, and say which in the docs.

3. **The no-video error names the wrong flag, and the two flags silently override each other
   (low).** Options.swift:367 throws `--frames-at needs --video` even when the user typed only
   `--chapters`. The check cannot tell which flag set `frameTimes`. The same line means
   `cheapshot --chapters meta.json` alone gives a message about a flag the user never typed
   (measured: `cheapshot: --frames-at needs --video`).
   Separately, `--frames-at` and `--chapters` in one command are accepted with the last one
   winning (283-289) and no clash error. The current tree added clash checks for `--list-rules`
   (Options.swift:328) but not for these two.

4. **`--frames-at` is silently ignored beside `--text` and `--ledger` (low).** `Options.parse`
   returns the text command at Options.swift:365 and the ledger command at 360, both before the
   `frameTimes` check at 367. `cheapshot --text notes.md --frames-at 2:00` parses, runs the text
   command, and never mentions the ignored flag. The same applies to `--ledger` (both measured:
   each runs its own command and exits 0).

5. **`chapterMidpoints` assumes ordered, numeric, non-negative chapter starts (low to medium).**
   It reads `t` only as `NSNumber` (Options.swift:106), so a chapter whose `t` is a JSON string is
   dropped; if every `t` is a string the error is `no chapters in ...`, which is misleading when
   the file visibly has chapters. It never sorts the starts (113-116), so a meta.json whose
   chapters are out of order produces midpoints against the wrong successor: for `[{"t":60},
   {"t":0}]` the first midpoint is `(60 + 0) / 2 = 30`, which is after the chapter that follows
   it. A negative `t` passes straight through to `-ss` (FFmpegFrameSource.swift:156). yt-cc writes
   ordered, numeric, non-negative starts today, so this is a robustness gap rather than a live
   bug.

6. **The last chapter's midpoint can be past the end when `duration_string` is missing or
   unparsable (low).** The fallback is `last start + 60` (Options.swift:108-112), and the last
   midpoint is `(last + 60) / 2`, i.e. `last + 30`. If the video ends less than 30 s after the
   last chapter, that frame is dropped by the seek path (FFmpegFrameSource.swift:163) and the
   run silently produces one fewer frame than chapters. video.md:106 says `--chapters` reads
   "one frame per chapter"; it also says past-end times are skipped, so the two statements
   together are correct only if the reader notices the interaction. The same promise is weakened
   by the default dedupe: a chapter whose text matches the previous kept frame is dropped at
   VideoTranscriber.swift:62.

7. **The reported time is the requested time, not the frame's pts (low, intentional).** The
   comment at FFmpegFrameSource.swift:50-52 and the append at 163 label a frame with the second
   that was asked for. Input seek plus ffmpeg's default accurate seek should land on that second,
   but for a container where accurate seek degrades to keyframe seek the frame can be earlier,
   and the transcript then attributes text to a time when it was not on screen. Nothing in the
   tests checks the frame content, so this cannot be caught today (Test gap 2).

8. **An empty segment in `--frames-at` is skipped rather than rejected (nit).** `raw.split` uses
   the default `omittingEmptySubsequences` (Options.swift:285), so `1:00,,2:00` parses as two
   times and a trailing comma is accepted (measured: `1:00,,2:00` and `1:00,` both parse). Only an all-empty value reaches the `no timestamps`
   error (286).

9. **Hours are capped below 60 (nit).** The check at Options.swift:84-86 applies to every field
   before the last, including the hours field of `HH:MM:SS`, so `60:00:00` is rejected (measured).
   Harmless for real videos, but the doc comment at Options.swift:73-74 says "minutes and
   seconds", not hours.

10. **A top-level JSON array reports "not JSON" (nit).** Options.swift:102-104 casts to
    `[String: Any]`; a valid JSON array fails that cast and gets `--chapters: not JSON`, which is
    untrue (measured with `[1,2]`). A "not a JSON object" message would be accurate.

## Test gaps

1. **No test asserts the arguments `seek` sends to ffmpeg.** FFmpegFrameSourceTests.swift:108-130
   runs a real ffmpeg and checks only the reported times, the image width and the temp-dir
   cleanup. There is no injectable runner or argv spy, so a change that moved `-ss` after `-i`,
   dropped `-an`/`-sn`, changed `-frames:v 1`, changed `-q:v`, or renamed the output file would
   stay green as long as one frame per requested time still came out. The input-seek versus
   output-seek choice, which the commit comment at FFmpegFrameSource.swift:146-148 rests on, is
   untested.

2. **No test checks that the returned frame is from the requested second.** `makeClip` builds
   four one-second colour segments, red, green, blue, white (FFmpegFrameSourceTests.swift:24-29),
   which is exactly the fixture needed to assert content. The test only asserts the width (116)
   and the requested times (118); the times come from the code under test and the width is the
   same for every frame of the clip, so neither shows which second ffmpeg returned. A seek that always landed on frame 0 would pass every added test.

3. **No test of the seek failure path.** `testMissingVideoThrowsAndLeavesNothing` covers a
   missing file (79-85) and `testMissingFFmpegThrows` covers a missing binary (102-106), but no
   test feeds a corrupt or unreadable video through the times path, or one bad time among good
   ones, which is Correctness risk 1.

4. **No test that `maxFrames` interacts with times.** Both added tests pass `maxFrames: 200`
   (114, 127) and never assert what happens with a smaller cap, which is Correctness risk 2.

5. **No duplicate-timestamp test.** OptionsTests.swift:164-168 uses four distinct times;
   `Array(Set(...))` at Options.swift:287 is unexercised for duplicates. FFmpegFrameSourceTests
   does not pass a duplicate either, so the init dedupe at FFmpegFrameSource.swift:62 is only
   covered incidentally by sorting.

6. **No test for the empty segment or the fractional clock forms.** `1:00,,2:00`, `1:02.5`,
   `1.5:30` and `60:00:00` are all untested (OptionsTests.swift:182-188).

7. **No test for the chapter edge cases.** OptionsTests.swift:193-215 covers ordered chapters
   with a valid `duration_string` and a file with no chapters key. Missing: out-of-order starts,
   duplicate starts, a missing or unparsable `duration_string` (the `+60` fallback at
   Options.swift:108-112), a string `t`, a negative `t`, and a last chapter whose midpoint is past
   the end (Correctness risks 5 and 6).

8. **No test for the flag interactions.** `--chapters` without `--video` (does the message name
   `--frames-at`, Correctness risk 3), `--frames-at` with `--chapters` (which wins),
   `--frames-at` with `--text` or `--ledger` (silently ignored, Correctness risk 4), and
   `--frames-at` with a positional file (OptionsTests.swift:171-173 covers only the last one).

9. **No test for an empty `times` array at the frame source.** `FFmpegFrameSource(times: [])`
   takes the `times.map` branch (FFmpegFrameSource.swift:97), returns an empty stream, and never
   falls back to scene detection. The CLI cannot produce an empty list (Options.swift:286), but
   the public initialiser can, and the difference between nil and empty is undocumented.

10. **No test for a negative time passed straight to the initialiser.** `FFmpegFrameSource`
    sorts and dedupes `times` (62) but does not reject negatives; the CLI rejects them at parse
    time (Options.swift:80), so only direct callers can send `-ss -1.000` to ffmpeg.

## Follow-ups

1. **Surface seek failures.** Keep stderr per run (FFmpegFrameSource.swift:161) and warn once
   when a requested time is dropped, naming the time and the last error line, through the
   `warn` sink `extract` uses at 140-142. If every timestamp fails and the file exists, throw
   `Failure` with the stderr tail, so the user sees why instead of the bare "no frames
   extracted" (Runner.swift:967). This closes Correctness risk 1.

2. **Honour or reject `--max-frames` with times.** The simpler fix is to pass `maxFrames` into
   `seek` and stop after that many frames; the alternative is a usage error at
   Options.swift:283-289 saying the cap does not apply with `--frames-at`/`--chapters`. Whichever
   is chosen, video.md:91 and 96-117 should say it. This closes Correctness risk 2.

3. **Name the flag the user actually used.** Track which of the two flags set `frameTimes` (a
   small enum on `Options`) and build the error at Options.swift:367 from it. Reject
   `--frames-at` together with `--chapters` instead of letting the last one win. This closes
   Correctness risk 3.

4. **Refuse, do not ignore, `--frames-at` beside `--text` and `--ledger`.** Move the check ahead
   of the early returns at Options.swift:360 and 365, or add it to the mode clash logic the
   current tree already has at 310-321. This closes Correctness risk 4.

5. **Validate the chapter file.** Sort the starts before computing midpoints, reject a `t` that
   is not a finite non-negative number with a message naming the chapter index, and accept a
   numeric string `t` if yt-cc ever emits one (Options.swift:106, 113-116). This closes
   Correctness risk 5.

6. **Make the last-chapter fallback honest.** Either use `duration_string` only and skip the last
   chapter when it is absent, or clamp the midpoint to the duration. Document the `+60` guess in
   video.md:111-117 and note that default dedupe can drop a chapter frame. This closes
   Correctness risk 6.

7. **Add the tests in Test gaps 1 to 3 at minimum.** A colour assertion at 0.5 s (red) and 2.5 s
   (blue) on the existing clip proves the seek lands on the requested second; an injected runner
   closure proves the argv; a truncated clip proves the failure path. The chapter and flag tests
   in gaps 5 to 8 are cheap table tests and can land with the same change.

8. **Fix the two nits.** Skip empty comma segments with an error rather than `split`'s default
   (Options.swift:285), and change the "not JSON" message at 103-104 to "not a JSON object".

## Verdict

sound with follow-ups

The parsing half of the commit is correct for the cases the card asked about: out-of-order times
are sorted, duplicates are collapsed, past-end times are dropped without failing the run, and bad
formats are rejected with a message that names the input. The chapter path produces the midpoints
the docs describe for a well-formed yt-cc file, and the no-chapters case fails closed with a
clear error. The change redacts nothing new, so it cannot hide more than main.

The risks worth acting on are the unexplained seek failures (risk 1) and the ignored frame cap
(risk 2), both of which affect what the user sees rather than what is redacted. The tests prove
the happy path but not the ffmpeg arguments or the frame content, so risks 1, 2 and 7 would all
stay green today. None of them justifies reverting the merge; they are follow-ups for the next
video change.
