# Review of PR #197: non-finite handling in `--json` and video pts times (CHE-412)

Advisory review of squash commit `a5b5312f`, merged. Nothing here ships code; no source or test
file was changed. I read `git log -p -1 a5b5312f`, the current tree at `6f0ac742`, and the tests
the commit added. Line numbers are from the current tree unless marked as commit lines. The mask
and video paths were not driven end to end: they need Vision OCR or ffmpeg input, so the failure
scenarios below are read from the code and the pinned tests, not measured.

**Scope.** `CLI.jsonBBox`, `CLI.jsonConfidence` and `CLI.maskBoxesJSON`
(`Sources/CheapshotCLI/Runner.swift`), the image boxes in `redactResultJSON`
(`Sources/CheapshotCLI/RedactCommand.swift`), the pts parse and fallback in
`FFmpegFrameSource.extract`, and `VideoTranscriber.stamp`. The questions: can the change mask or
redact less than before, can it fail open, and which cases do the new tests not pin.

**TLDR:** No paint or redaction logic changed; the fixes are reporting and timestamp safety.
`mask --json` now leaves out boxes that painted nothing and the video path rejects non-finite pts,
so nothing is hidden less. The remaining gaps are reporting inconsistencies and tests that bypass
the real OCR path. Verdict: sound with follow-ups.

## Summary

The commit changes three JSON builders. `jsonBBox` now converts each rounded edge with
`Int(exactly:)` and returns `[0, 0, 0, 0]` only when some edge has no Int value
(Runner.swift:184-187). That keeps a finite edge past Int32 exact again, as main did before
CHE-229, while a NaN, an infinity, or a value past Int64 still zeroes the box. `jsonConfidence`
returns `NSNull` for a non-finite confidence (Runner.swift:172-174), used by `lineJSON`
(Runner.swift:164). `maskBoxesJSON` builds each mask box through `Masker.painted` and leaves out a
rect that clips to empty, which is the same rect `Masker.paint` skips (Runner.swift:193-199,
Masker.swift:722), instead of trapping in `Int(inf)`. `box_count` still counts every box found
(Runner.swift:580-581).

The video side rejects a `pts_time` that parses as NaN or infinite, keeps a slot for it so later
frames stay paired with their own line, and gives an untimed frame the previous measured time or,
after the last measured one, `max(previous, index)` (FFmpegFrameSource.swift:143-171).
`VideoTranscriber.stamp` returns `--:--` for a time with no Int value (VideoTranscriber.swift:87-90).

No masking or redaction code changed. `Masker.paint` and `Masker.painted` are untouched
(Masker.swift:703-727), so the commit cannot paint or redact less than main. `jsonBBox`,
`jsonConfidence` and `maskBoxesJSON` are reporting only, and the video change affects transcript
labels, not which frames are kept: dedupe is by text similarity (VideoTranscriber.swift:62), and
the segment time is only written out (VideoTranscriber.swift:63, Runner.swift:1016). The docs note
the null confidence and the zeroed box (use.md:152-155).

The new tests cover the off-canvas and empty mask boxes (JSONNonFiniteTests.swift:19-38), a
non-finite confidence (JSONNonFiniteTests.swift:44-51), exact finite edges past Int32
(JSONNonFiniteTests.swift:58-64), non-finite and missing pts with slot alignment
(FFmpegExtractStubTests.swift:75-121), trailing frames that never run backwards
(FFmpegExtractStubTests.swift:126-142), and the stamp fallback (VideoTranscriberTests.swift:113-119).
The old `jsonEdge` helper and its test were removed with the helper, and `LineJSONEdgeTests` still
covers the zeroing cases (LineJSONEdgeTests.swift:26-71).

## Correctness risks

1. **`maskBoxesJSON` and `Masker.paint` use different predicates (low).** `maskBoxesJSON` drops a
   painted rect that is empty or has any non-finite edge (Runner.swift:196). `Masker.paint` skips
   only an empty rect and fills anything else (Masker.swift:722-723). Failure scenario: a
   `MaskBox` whose painted rect is non-empty but carries a non-finite edge would be filled by
   `paint` and left out of `boxes[]`, so `boxes` under-reports what the image actually masked
   while `box_count` still counts it (Runner.swift:581). This is a defensive gap rather than a
   live bug: `painted` intersects with a finite canvas (Masker.swift:703-706), so a non-empty
   result is finite, and the guard is unreachable through that path.

2. **`redact --json` still lists an unpainted box as `[0, 0, 0, 0]` (low).** The image redact
   lane maps every box through `Masker.painted` and `jsonBBox` without the omission that
   `maskBoxesJSON` now applies (RedactCommand.swift:641-645). Failure scenario: a box wholly off
   the canvas becomes `CGRect.null`, `jsonBBox` returns `[0, 0, 0, 0]` (Runner.swift:184-187), and
   the payload carries a box that painted nothing, while the same box in `mask --json` would be
   absent. This predates the PR and is pinned as the intended `redact` behaviour
   (RedactCommandTests.swift:347-362), so it is an inconsistency between two commands, not a
   regression. Nothing is redacted less; a consumer cannot tell this box from a genuine
   degenerate one.

3. **The confidence null path is wider in the docs than in the real pipeline (low).** OCR drops a
   line when `confidence >= minConfidence` is false (OCR.swift:472, OCR.swift:121), so a NaN
   confidence never reaches `lineJSON`; only an infinite confidence survives the filter and
   becomes `null` (Runner.swift:172-174). The new test feeds NaN directly to the helper
   (JSONNonFiniteTests.swift:44-51), which is valid for the helper but does not show the real
   input path. use.md:154 says "a NaN or infinite score", which overstates what a caller can see.
   The same change turns a previously failed run into a successful payload with a null field; a
   consumer that treated exit 1 as "do not trust this run" now accepts it. That is fail-open for
   reporting only, not for redaction.

4. **The new warning text does not match the fallback (low).** The warning says a frame after the
   last timed one takes "its index" (FFmpegFrameSource.swift:170), but the code takes
   `max(previous, index)` (FFmpegFrameSource.swift:165). Failure scenario: measured times `10, 40`
   over four files produce `[10, 40, 40, 40]` (FFmpegExtractStubTests.swift:141), so the last two
   frames took 40, not their indices 2 and 3. The warning's wording ("or its index after the last timed frame") is slightly off, since the
   time is never below the last measured one; the behaviour itself is the intended one.

5. **Slot alignment assumes every frame emits a `pts_time:` line (low).** The parser appends a
   slot only for a line that contains `pts_time:` (FFmpegFrameSource.swift:145). If ffmpeg emits a
   metadata line without that key, the slot is not appended and every later frame pairs with the
   previous line's time. The warning still fires when the list ends up shorter than the file list,
   because frames past `times.count` are counted as missing (FFmpegFrameSource.swift:161-164,
   169-170), but the earlier frames would carry a neighbour's time unflagged. ffmpeg's `metadata=print` emits `pts_time` for each
   frame, including `N/A`, so this is unlikely, but it is the one assumption the slot scheme
   rests on.

## Test gaps

1. No test exercises the finite-edge guard in `maskBoxesJSON` (Runner.swift:196). The mask tests
   cover a null rect and an empty rect only (JSONNonFiniteTests.swift:19-38). A non-empty painted
   rect with a non-finite edge cannot be built through `maskBoxesJSON`'s input: it computes the
   rect itself with `Masker.painted` (Runner.swift:195) against an integer canvas
   (Masker.swift:703-706, Correctness risk 1), so the guard can only be pinned by testing the
   predicate on its own.

2. No test serializes a mask payload whose boxes list is empty after omission. The empty-clip test
   checks the array count and stops (JSONNonFiniteTests.swift:33-38); only the off-canvas test
   calls `Output.json` (JSONNonFiniteTests.swift:28).

3. No mask test pins `box_count` greater than `boxes.count`, which the commit now allows
   (Runner.swift:580-581). The mask assertions check only `box_count` (MaskTests.swift:128), while
   the redact lane asserts equality (RedactCommandTests.swift:546), so a consumer that copied that
   assumption would be surprised by `mask --json`.

4. `redact --json` with an off-canvas image box is pinned only as `[0, 0, 0, 0]`
   (RedactCommandTests.swift:347-362); no test pins whether an unpainted box should be listed
   at all, which is the choice Correctness risk 2 raises.

5. No OCR-level test shows that a NaN confidence is dropped before `lineJSON` (OCR.swift:472,
   OCR.swift:121). The new test builds `RenderedLine` values directly
   (JSONNonFiniteTests.swift:44-51), so it pins the helper, not the pipeline.

6. No test covers a pts list where every line is non-finite, which should fall through to the
   index fallback with no measured time (FFmpegFrameSource.swift:155-166). Each new stub has at
   least one finite time (FFmpegExtractStubTests.swift:83, FFmpegExtractStubTests.swift:109-113,
   FFmpegExtractStubTests.swift:135-136).

7. No test covers a metadata line that lacks `pts_time:` entirely, which would shift the slot
   pairing (FFmpegFrameSource.swift:145). The stubs print `pts_time:N/A` or a number for every
   line (FFmpegExtractStubTests.swift:109-113).

8. No test covers the trailing fallback when the index is larger than the previous measured time
   and larger than the real video duration, the case where `max(previous, index)` can still report
   a time past the end. The trailing test has previous greater than the index
   (FFmpegExtractStubTests.swift:126-142).

9. Finiteness of the extracted time is pinned (FFmpegExtractStubTests.swift:91-92), and the
   stamp is pinned (VideoTranscriberTests.swift:113-119), but no CLI test serializes the video
   `--json` `segments[].time` (Runner.swift:1016) with a hostile time.

## Follow-ups

1. Make `maskBoxesJSON` and `Masker.paint` share one predicate, or make `paint` apply the same
   finite check, and test that predicate directly with a non-empty rect that has a non-finite edge
   (Test gap 1); the case is unreachable through `maskBoxesJSON` itself. This closes Correctness
   risk 1.

2. Route the image boxes in `redactResultJSON` through `maskBoxesJSON`, or skip empty painted
   rects before `jsonBBox` (RedactCommand.swift:641-645). Update the test at RedactCommandTests.swift:347-362 to match (Test gap
   4). This closes Correctness risk 2.

3. Correct the warning at FFmpegFrameSource.swift:170 to say the frame takes the previous time or
   the larger of the previous time and its index, or change the fallback so trailing frames take
   the previous time uniformly. Add the trailing case from Test gap 8. This closes Correctness risk
   4.

4. Clarify use.md:154: a NaN confidence is dropped before output, so `null` appears for an
   infinite score, or keep NaN lines in OCR and let the null carry the signal. Add the OCR-level
   test (Test gap 5). This closes Correctness risk 3.

5. Document the `box_count` greater than `boxes.count` case for `mask --json` and pin it with a
   mask test (Test gap 3). The only current note is the CHANGELOG line at CHANGELOG.md:90; use.md
   has no `mask --json` field table.

6. Consider one shared JSON number sanitizer for every numeric field, including the video `time`
   at Runner.swift:1016, so a future non-finite time cannot fail a payload. Add the all-non-finite
   pts test (Test gap 6) and the video `--json` time test (Test gap 9).

## Verdict

sound with follow-ups

The named CHE-412 traps are closed without changing what is painted or redacted: `maskBoxesJSON`
only affects reporting, `jsonBBox` and `jsonConfidence` affect only the JSON, and the video change
only labels frames. The video fallback is now monotonic, which is safer than main's
`[10, 40, 2, 3]`. The remaining items are reporting consistency: `redact --json` still lists an
unpainted box as zeros, the mask omission predicate differs from `paint`, the warning text does
not match the fallback, and the NaN-confidence case is documented wider than it is reachable. None
of them can hide less than main; they are worth a follow-up PR with the missing tests.
