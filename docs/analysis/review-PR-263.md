# Review: PR #263 (6b581787): OCR cold-start retry, FIFO checks in the text and image lanes, ledger session rows, OCR banding warm-up

Advisory review of merged PR #263, squash commit 6b581787 on main, which carries four cards
(CHE-653, CHE-355, CHE-481, CHE-365) and the review fixes from the pre-push, Neon, Claude bot and
rebase rounds. Read only; no source file was changed for this review. Line numbers are from commit
6b581787. Later commits on main have moved them (by origin/main 6947794c, `Sources/CheapshotCore/Pipeline/Pipeline.swift`
is +168/-27, `Sources/CheapshotPortable/Ledger/Ledger.swift` +50/-10 and `CHANGELOG.md` +149/-5
against the commit), so a citation below is the commit's line, not today's line.

## Summary

The commit makes three product changes and one test-harness change:

1. `Sources/CheapshotCore/OCR/OCR.swift` adds a `transient` flag to `OCR.Failure` (OCR.swift:18-29),
   set only by `performUnbounded` for a Vision `perform` throw (OCR.swift:493-495), and gives
   `checked` a one-retry path for a thrown failure that is transient and lands at or after
   `coldSeconds` (OCR.swift:304-325). A timeout, a spent budget, a warm error and a failure that
   `perform` did not throw are not retried (OCR.swift:309-321). A second throw fails the read
   (OCR.swift:324), and the thin check's own retry can still run after a cold-error retry, so a read
   runs at most three passes (OCR.swift:338-342, documented at OCR.swift:386-397).
2. `Sources/CheapshotCore/Pipeline/Pipeline.swift` replaces the text lane's stat-then-open with a
   non-blocking open plus fstat on the descriptor it reads (Pipeline.swift:803-823,
   Pipeline.swift:833-858), refuses a FIFO or socket before opening it, and adds the same refusal to
   the image lane before decoding (Pipeline.swift:357-386). A regular image file is decoded through
   a `CGDataProvider` over the checked descriptor (Pipeline.swift:371-378, Pipeline.swift:873-899),
   with the path loader kept as the fallback for what ImageIO cannot decode (Pipeline.swift:379-381).
3. `Sources/CheapshotPortable/Ledger/Ledger.swift` adds `sessionLabel` (Ledger.swift:512-524), which
   quotes a tagged session id in the `--by-session` table when it would read like the real `TOTAL`
   row or the real `(untagged)` bucket, when it already starts with a quote, or when, after control and format scalars are shown as `?`
   and the id is trimmed, it still holds a scalar outside printable ASCII (so `a\nb` prints bare as
   `a?b`). The real rows stay bare (Ledger.swift:536-541), and the change is
   display only; the stored id and the JSON `session` field are untouched (Ledger.swift:160,
   Ledger.swift:442-462).
4. `Tests/CheapshotCoreTests/OCRBandingTests.swift` adds a class-level Vision warm-up with three
   attempts, three seconds apart (OCRBandingTests.swift:92-114), plus three tests for it
   (OCRBandingTests.swift:119, :124, :137).

The change meets the four cards' stated goals in the shapes described above. The redaction
invariant holds: the cold-retry path only sets `retried` true, and `Redact` and `Masker` treat
`retried` as an extra fail-closed signal (`Sources/CheapshotCore/Redact/Redact.swift:267`,
`Sources/CheapshotCore/Mask/Masker.swift:1032`), so the new path can add refusals, never remove
paint. The ledger change is display only. The image decode is pinned pixel-equal to the path loader
across PNG, JPEG and HEIC at EXIF orientations 1 to 8, plus one two-frame TIFF at orientation 6
(Tests/CheapshotCoreTests/PipelineFIFOTests.swift:193). No existing expected output was edited; the
new by-session labels leave the plain-ASCII ids in the existing `LedgerTests` table pins bare
(`Tests/CheapshotPortableTests/LedgerTests.swift:242`, :294).

## Findings

1. **The cold retry does not reach the ~25 s CRImageReaderError that the changelog names, under the
   default read budget.** `checked` retries only a transient failure (OCR.swift:321), and
   `bounded` converts any request failure into `Failure(outOfBudget: true)` once
   `budget.remaining <= 0` (OCR.swift:479-483, `spent()` at OCR.swift:468-474). A
   default user read has a 25 s read budget and a 25 s request deadline (OCR.swift:39, :53), so a
   cold Vision start that throws `CRImageReaderError` 1 at about 25 s arrives at or after the budget
   is spent, or the gate's cut deadline fires first (VisionGate.swift:66-80, the deadline is
   `min(requestDeadline, remaining)` at OCR.swift:478). In either case `checked`'s first
   catch rethrows the failure (OCR.swift:309-312) and no retry runs. Input or state that shows it:
   a first read with no `CHEAPSHOT_READ_BUDGET`, a cold compile that throws at about 25 s. The
   retry fires whenever the error lands with any budget left (at 24 s it still starts, with about
   1 s to run), or when `CHEAPSHOT_READ_BUDGET` raises the total (OCR.swift:55-74). The changelog claim
   "such as `CRImageReaderError` error 1 at about 25 s" (CHANGELOG.md:21) and the test note "before
   any cheapshot budget is spent" (Tests/CheapshotCoreTests/OCRColdRetryTests.swift:5-7) describe
   the raised-budget case, not the default one. The new tests cannot catch this: their stub `run`
   (OCRColdRetryTests.swift:37-46) advances a plain clock and never consults a `ReadBudget`, so the
   `bounded` conversion and a retry with a nearly spent budget are not exercised.
2. **Every Vision `perform` error is marked transient, so a deterministic Vision failure at or after
   three seconds is retried once and fails again.** `performUnbounded` throws
   `Failure(..., transient: true)` for any `handler.perform` error (OCR.swift:493-495), and
   `checked` retries any transient failure at or past `coldSeconds` (OCR.swift:321). Input or state
   that shows it: a decoded image whose `perform` fails deterministically at 4 s, for example a
   Vision-side failure on a valid but unusual bitmap under load (a corrupt or unsupported file never
   gets this far: it fails at ImageIO decode in `Pipeline.readImage`, before Vision runs). `transient` is true, the elapsed time is past `coldSeconds` (OCR.swift:256), so the retry
   runs, throws the same error at about 4 s, and the read fails (OCR.swift:324) after roughly 8 s
   and two request slots instead of 4 s and one. The commit deliberately keeps only a failure
   `perform` did not throw, such as a band that could not be cut, out of the retry
   (Tests/CheapshotCoreTests/OCRColdRetryTests.swift:86-95); a deterministic `perform` error cannot
   be told from a cold compile, so this is a cost, not a wrong result.
3. **The image lane's path fallback still opens by name, so a path swapped to a FIFO in that window
   can still block.** The regular-file branch decodes through the checked descriptor, but when that
   decode returns nil the code falls back to `ImageLoader.load(path: path)` (Pipeline.swift:379-381),
   which opens by path (`Sources/CheapshotCore/OCR/ImageLoader.swift:15-17`, :49-51, and the AppKit
   fallback at :117-130). Input or state that shows it: a regular file that ImageIO cannot decode
   from the descriptor (an SVG, which goes through the AppKit fallback) whose path is replaced by a
   FIFO between the `fstat` at Pipeline.swift:366 and the fallback at Pipeline.swift:379; the
   fallback's open waits for a writer. This is documented as a known limit in the changelog
   (CHANGELOG.md:22), so it is a residual, not a regression.
4. **The CLI's explicit `--text` lane is not covered by the FIFO fix and still opens by path.**
   `Runner.runText` reads a named file with `FileManager.default.contents(atPath: path)`
   (Sources/CheapshotCLI/Runner.swift:622), which opens the path and blocks on a FIFO with no writer.
   Input or state that shows it: `cheapshot --text pipe.log` on a FIFO. The commit's fix reaches
   `Pipeline.readTextFile` (Pipeline.swift:803-823) and the image lane (Pipeline.swift:357-386) but
   not this separate lane. Pre-existing and outside the card's stated text and image lane scope, so
   it is a follow-up, not a defect introduced here.
5. **An empty result after a cold-error retry gets the CLI's "likely OCR failure" warning even for a
   photo that simply has no text.** `checked` sets `retried` true for the cold-error retry
   (OCR.swift:322), and `Runner` prints the warning for `retried && status == .empty`
   (Sources/CheapshotCLI/Runner.swift:700). Input or state that shows it: a photo with no text whose
   first pass throws a transient Vision error at or after three seconds; the warm retry returns
   empty, so `status` is `.empty` and `retried` is true, and the CLI says "no text found after a
   retry (a likely OCR failure)" although the image is simply blank. Before this commit a thrown
   first pass failed the read, so this message is new. Low: it is a message, and `Redact` and
   `Masker` only gain a fail-closed signal from the flag.

## Test coverage

Tests added or changed by the commit:

1. `Tests/CheapshotCoreTests/OCRColdRetryTests.swift`, new, 160 lines, 10 test methods:
   `testColdStartErrorIsRetriedOnceAndTheRetryIsKept` (:54),
   `testColdStartErrorAtTheThresholdIsRetried` (:66), `testWarmErrorIsNotRetried` (:75),
   `testDeterministicFailureAfterTheColdThresholdIsNotRetried` (:86), `testTimeoutIsNotRetried`
   (:96), `testBudgetStopIsNotRetried` (:106), `testARetryThatThrowsAgainFailsTheRead` (:116),
   `testTheRetryIsTimedOnItsOwn` (:126),
   `testAThinRetryAfterAColdErrorRetryIsTheLastPass` (:142) and
   `testANonVisionColdErrorIsNotRetried` (:155). Together they cover the retry success, the cold
   threshold boundary, the warm, timeout and spent-budget rejections, a deterministic non-perform
   failure, a second throw, the retry's own timing and the three-pass bound. They run through the
   `OCR.checked` stub seam (OCRColdRetryTests.swift:33-51), so no Vision call runs.
2. `Tests/CheapshotCoreTests/PipelineFIFOTests.swift`, new, 224 lines, with a class Vision warm-up
   (:22) and four test methods: `testAFIFOInTheTextLaneIsRefusedWithinSeconds` (:80),
   `testAFIFOInTheImageLaneIsRefusedWithinSeconds` (:97), `testRegularFilesAndLinksReadAsBefore`
   (:129) and `testTheDescriptorSourceDecodesLikeThePathLoader` (:193). They cover a FIFO and a link
   to one in the text lane, a FIFO and a link in the image lane through both `Pipeline.read` and
   `Pipeline.readImage`, regular files and links in both lanes, and pixel-equal and size-equal
   decoding through the descriptor source against the path loader for PNG, JPEG and HEIC at EXIF
   orientations 1 to 8, plus a two-frame TIFF and the lane's upright size for a quarter turn.
3. `Tests/CheapshotPortableTests/LedgerSessionRowTests.swift`, new, 118 lines, with four test
   methods: `testReservedSessionIdsPrintQuotedAndRealRowsStayDistinct` (:24),
   `testSessionLabelQuotesOnlyReservedIds` (:56),
   `testSessionLabelQuotesPaddedReservedIdsAndIdsThatStartWithAQuote` (:69) and
   `testPaddedAndPreQuotedIdsCannotPrintAsAnotherRow` (:96). They cover the reserved names, padding,
   a leading quote, lookalike letters (Cyrillic, fullwidth parentheses), invisible marks and
   blank-rendering letters, the real TOTAL and untagged rows, the JSON id staying verbatim, and two
   rows never printing the same session cell. The commit also adds the Windows redaction-gate floor
   file `scripts/test-floors/redaction/LedgerSessionRowTests` with the suite's count, 4.
4. `Tests/CheapshotCoreTests/OCRBandingTests.swift` adds `warmUpRetrying` (:92), the class `setUp`
   (:109) and three tests: `testTheClassSetUpRunsTheWarmUp` (:119),
   `testTheWarmUpRetriesAFailingRead` (:124) and `testTheWarmUpStopsAfterTheFewAttempts` (:137). The
   existing banded and mask assertions in the class are untouched.

Changed branches with no test:

1. The new retry against a real `ReadBudget`. The `OCRColdRetryTests` stub `run`
   (OCRColdRetryTests.swift:37-46) never reads a budget, so the `bounded` conversion of a transient
   error to `outOfBudget` when the budget is spent (OCR.swift:482-483) and a retry with a
   nearly spent budget are not exercised. Finding 1 lives in that gap.
2. Unix **socket** paths. `openNonBlocking`'s S_IFSOCK branches (Pipeline.swift:839, :846, :852)
   have no test; the FIFO suite covers S_IFIFO only, and no test in the tree passes a socket path to
   either lane.
3. The image lane's fallback **success** path (Pipeline.swift:379-381). `testUnreadableImageThrowsCannotReadImage`
   (`Tests/CheapshotCoreTests/PipelineTests.swift:232-240`) reaches the fallback but both decodes
   fail, and `ImageLoaderTests.testSVGStillLoadsThroughTheAppKitFallbackOnMacOS`
   (`Tests/CheapshotCoreTests/ImageLoaderTests.swift:196`) tests `ImageLoader` directly, not
   `Pipeline.readImage`. No test proves `readImage(path:)` still reads an SVG after the switch to
   the descriptor source.
4. `imageSource`'s failure paths: a failed `fcntl(F_DUPFD_CLOEXEC)` (Pipeline.swift:874-875) and a
   nil `CGDataProvider(directInfo:)` (Pipeline.swift:894-896) are untested.
5. The `orientedSize(src) ?? (decoded.width, decoded.height)` fallback (Pipeline.swift:378) is
   untested; the fixtures always carry orientation properties.
6. The character-device allowance in the image lane (Pipeline.swift:367-371, `src` nil and the path
   loader used) is untested. The text lane's device case is covered by the `/dev/zero` test
   (`Tests/CheapshotCoreTests/PipelineTests.swift:630-638`).
7. The ledger's pre-existing `a\nb` and `a?b` display collision is not asserted: `displayLabel` maps
   the newline to `?` (Ledger.swift:492-499), so both ids print `a?b` bare. This is older than the
   commit, and the new quoting does not change it.

## Verdict

The commit is sound and lands the four cards without weakening redaction or masking. The FIFO work
closes the stat-then-open hang in `Pipeline.readTextFile` and refuses a FIFO or socket in the image
lane before any decoder opens it, which is the bug the card found. The ledger change is display only
and keeps the real rows unforgeable, including lookalike and blank-rendering ids. The descriptor
decode is pinned pixel-equal and size-equal to the path loader across the formats and orientations
the tests cover, so the switch does not change what Vision reads or what the ledger bills.

The strongest residual is finding 1: under the default 25 s budget the retry cannot rescue the
~25 s cold error the changelog names, because `bounded` has already turned it into an
`outOfBudget` failure. That is a documentation and expectation gap more than a broken read (the
read still fails closed, as before), but the changelog's parenthetical should be narrowed to "when
the error lands with budget left, or when `CHEAPSHOT_READ_BUDGET` raises the total", or the retry
should be given a small budget carve-out. Finding 2's doubled latency for a deterministic Vision
error is a cost worth knowing. Findings 3 and 4 are the two remaining path-open windows, one
documented, one in the CLI's explicit `--text` lane.

Advisory: no blocker. For follow-up work, add a budget-aware cold-retry test (finding 1), a socket
test for `openNonBlocking` (coverage gap 2), and an SVG-through-`readImage` test (coverage gap 3),
and decide whether the CLI's `--text` lane should use `Pipeline.readTextFile` so it gets the same
FIFO refusal (finding 4).
