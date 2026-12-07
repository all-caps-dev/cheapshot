# Notes: OCR.swift checked pass and coverage logic (CHE-638)

Read-only analysis of `Sources/CheapshotCore/OCR/OCR.swift`, written at `a63fa96d`; every citation
is to the current tree origin/main `e5a2ec19`, which adds `CHEAPSHOT_READ_BUDGET` (#231). Advisory
notes for the weekend ds-nightly trial. No source file was changed.

## Summary

`OCR.recognizeLayoutChecked` runs one layout read, then decides whether to run a second read and
which of the two to keep, using a fast Vision probe as the coverage yardstick
(`Sources/CheapshotCore/OCR/OCR.swift:268`, `Sources/CheapshotCore/OCR/OCR.swift:295`). The retry
exists for cold-start Vision failures: macOS `aned` compiles the accurate recognizer on first use,
and a cold pass can return no lines or drop lines without an error
(`Sources/CheapshotCore/OCR/OCR.swift:249`, `Sources/CheapshotCore/OCR/OCR.swift:261`).

"Coverage" in this file means place, not line count. `ReadCoverage.isThin` counts a fast-probe box
as read when at least half its area lies under the union of the read's boxes, and calls the read
thin when fewer than 85 percent of usable probe boxes are covered, with fewer than 5 usable probe
boxes treated as noise (`Sources/CheapshotPortable/OCR/ReadCoverage.swift:15`,
`Sources/CheapshotPortable/OCR/ReadCoverage.swift:17`,
`Sources/CheapshotPortable/OCR/ReadCoverage.swift:19`,
`Sources/CheapshotPortable/OCR/ReadCoverage.swift:43`). The area test is deliberate because the
fast pass splits rows into extra boxes, so a count comparison would misjudge a healthy read
(`Sources/CheapshotPortable/OCR/ReadCoverage.swift:8`).

A thin read is refused by mask, not printed as if complete: `Masker` throws when
`checked.thin` is set (`Sources/CheapshotCore/Mask/Masker.swift:1022`), and the text path still
prints the kept lines while reporting `thin` in its JSON
(`Sources/CheapshotCLI/Runner.swift:753`), which the Read hook turns into a warning
(`plugin/hooks/cheapshot-read.sh:1078`).

TLDR: The checked path is a cold-start retry plus a coverage gate. It probes with the fast
recognizer, retries on empty, cold-short or thin reads, keeps the pass that leaves fewer probe
boxes unread, and marks a still-thin read so mask refuses it.

## Flow

1. The public entry makes a fresh `ReadBudget`, so one read has one clock
   (`Sources/CheapshotCore/OCR/OCR.swift:269`, `Sources/CheapshotCore/OCR/VisionGate.swift:88`).
   Since #231 a `ReadBudget()` that names no total is a user read and takes
   `OCR.userReadBudget`, which a valid `CHEAPSHOT_READ_BUDGET` raises
   (`Sources/CheapshotCore/OCR/VisionGate.swift:108`). The classifier `isScreenshotLike` runs
   first (`Sources/CheapshotCore/OCR/OCR.swift:274`).
2. The first run is `recognizeLayout`, which itself calls `recognize` and then re-reads monospace
   runs (`Sources/CheapshotCore/OCR/OCR.swift:165`, `Sources/CheapshotCore/OCR/OCR.swift:174`).
   On a banded image it reads bands, merges them with the whole pass, and keeps unread boxes out
   of the text output (`Sources/CheapshotCore/OCR/OCR.swift:123`,
   `Sources/CheapshotCore/OCR/OCR.swift:139`, `Sources/CheapshotCore/OCR/OCR.swift:138`).
3. `checked` records the first run's seconds and, on a banded read, the whole-image request's own
   line count and seconds (`Sources/CheapshotCore/OCR/OCR.swift:297`,
   `Sources/CheapshotCore/OCR/OCR.swift:300`). It then runs the fast probe
   (`Sources/CheapshotCore/OCR/OCR.swift:301`). A failed probe is run once more before judging
   (`Sources/CheapshotCore/OCR/OCR.swift:302`).
4. `needsRetry` combines three triggers: main's cold or empty trigger fed the probe count or the
   whole-read stats, the empty branch on the full pass, and `ReadCoverage.isThin` on the first
   pass's boxes (`Sources/CheapshotCore/OCR/OCR.swift:354`,
   `Sources/CheapshotCore/OCR/OCR.swift:355`, `Sources/CheapshotCore/OCR/OCR.swift:356`).
5. `shouldRetry` retries an empty pass when the image is screenshot-like or the pass was cold,
   whatever the classifier says (`Sources/CheapshotCore/OCR/OCR.swift:364`). A non-empty pass is
   retried only when the image is screenshot-like, the pass was cold, and the count is under
   0.85 of a probe with at least 5 lines (`Sources/CheapshotCore/OCR/OCR.swift:365`,
   `Sources/CheapshotCore/OCR/OCR.swift:367`).
6. At most one retry runs. A retry that throws keeps the first answer, except a spent budget,
   which fails the read (`Sources/CheapshotCore/OCR/OCR.swift:312`).
7. `keep` compares the passes by unread probe boxes when the probe has at least
   `ReadCoverage.minProbe` usable boxes, and otherwise by line count with ties to the first pass
   (`Sources/CheapshotCore/OCR/OCR.swift:323`, `Sources/CheapshotCore/OCR/OCR.swift:324`,
   `Sources/CheapshotCore/OCR/OCR.swift:329`). The returned `CheckedLayout` carries `thin` for
   the kept pass (`Sources/CheapshotCore/OCR/OCR.swift:315`).
8. Every Vision request goes through `perform` and `bounded`, which cut each request's deadline to
   the remaining budget and refuse any answer that lands after the budget is spent
   (`Sources/CheapshotCore/OCR/OCR.swift:426`, `Sources/CheapshotCore/OCR/OCR.swift:437`,
   `Sources/CheapshotCore/OCR/OCR.swift:449`, `Sources/CheapshotCore/OCR/OCR.swift:456`).
   `VisionGate` runs the request on its own thread and abandons it after a cancel grace
   (`Sources/CheapshotCore/OCR/VisionGate.swift:44`,
   `Sources/CheapshotCore/OCR/VisionGate.swift:77`).

TLDR: Flow is classify, read, probe, decide, optionally retry once, pick a pass by probe coverage
or line count, then hand the result to mask, which refuses a thin read.

## Thresholds and constants

| Constant | Value | Where | Role |
|---|---|---|---|
| `requestDeadline` | 25 s | `Sources/CheapshotCore/OCR/OCR.swift:34` | Most one Vision request may take; equal to the read budget, and raised with it by a valid `CHEAPSHOT_READ_BUDGET` (`Sources/CheapshotCore/OCR/VisionGate.swift:110`). |
| `readBudget` | 25 s | `Sources/CheapshotCore/OCR/OCR.swift:48` | Total Vision time for one image read, all requests together, unless `CHEAPSHOT_READ_BUDGET` raises it. |
| `readBudgetEnvironmentKey` | `CHEAPSHOT_READ_BUDGET` | `Sources/CheapshotCore/OCR/OCR.swift:60` | Opt-in longer budget for CLI and MCP reads; can only raise, invalid values are ignored (`Sources/CheapshotCore/OCR/OCR.swift:64`). |
| `maxReadBudget` | 100 s | `Sources/CheapshotCore/OCR/OCR.swift:61` | Ceiling for `CHEAPSHOT_READ_BUDGET`. |
| `warmBudget` | 60 s | `Sources/CheapshotCore/OCR/OCR.swift:80` | Budget for `cheapshot warm` only. |
| `coldSeconds` | 3 s | `Sources/CheapshotCore/OCR/OCR.swift:251` | A pass slower than this is treated as a cold start. |
| `shortRatio` | 0.85 | `Sources/CheapshotCore/OCR/OCR.swift:255` | Cold pass line count below this share of the probe is short. |
| `minProbeLines` | 5 | `Sources/CheapshotCore/OCR/OCR.swift:257` | Below this the ratio is noise. |
| `ReadCoverage.boxShare` | 0.5 | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:15` | Area share that makes a probe box read. |
| `ReadCoverage.minShare` | 0.85 | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:17` | Share of probe boxes that must be covered. |
| `ReadCoverage.minProbe` | 5 | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:19` | Fewer usable probe boxes is never thin. |
| `Bands.height` | 512 px | `Sources/CheapshotPortable/OCR/Bands.swift:18` | Band height for tall images. |
| `Bands.maxBands` | 40 | `Sources/CheapshotPortable/OCR/Bands.swift:25` | Tallest image the banded reader accepts; over it the read is refused before any request (`Sources/CheapshotCore/OCR/OCR.swift:102`). |
| screenshot floor | 200 x 200 px and 0.5 flat share | `Sources/CheapshotCore/OCR/OCR.swift:397`, `Sources/CheapshotCore/OCR/OCR.swift:398` | Classifier for retry eligibility. |
| hook watchdog | 30 s | `plugin/hooks/cheapshot-read.sh:59` | Must fire after the read budget and before the 120 s hook timeout, as the OCR comment states (`Sources/CheapshotCore/OCR/OCR.swift:39`). |
| cancel grace | 2 s | `Sources/CheapshotCore/OCR/VisionGate.swift:31` | Wait after cancel before a request is abandoned. |

Two numbers are pinned in more than one place on purpose: `shortRatio` and `minProbeLines` mirror
`ReadCoverage.minShare` and `ReadCoverage.minProbe` (`Sources/CheapshotCore/OCR/OCR.swift:255`,
`Sources/CheapshotCore/OCR/OCR.swift:257`). The hook's read budget is deliberately not overridable
by environment, because a larger value could outlast the hook and fail open
(`Sources/CheapshotCore/OCR/OCR.swift:44`). Since #231 a CLI or MCP read may raise it from 25 s up
to 100 s with `CHEAPSHOT_READ_BUDGET` (`Sources/CheapshotCore/OCR/OCR.swift:53`,
`Sources/CheapshotCore/OCR/OCR.swift:64`), and both plugin hooks unset the variable before they run
the binary (`plugin/hooks/cheapshot-read.sh:63`, `plugin/hooks/cheapshot-warm.sh:44`), which
`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift` pins. At the default budget a cold
start of 25 to 41 s can outlast it, and that read fails with a retry message rather than returning
pixels (`Sources/CheapshotCore/OCR/OCR.swift:30`, `Sources/CheapshotCore/OCR/OCR.swift:31`).

TLDR: The thresholds make a thin read one that leaves more than 15 percent of at least 5 probe
boxes uncovered, and a cold short read one under 85 percent of the probe count after 3 s.

## Open questions

1. Is a second probe attempt after a failed first one (`Sources/CheapshotCore/OCR/OCR.swift:302`)
   worth its share of the budget, given that a nil probe already forces a retry? The behaviour is
   pinned (`Tests/CheapshotCoreTests/OCRRetryTests.swift:194`,
   `Tests/CheapshotCoreTests/OCRRetryTests.swift:201`,
   `Tests/CheapshotCoreTests/OCRRetryTests.swift:216`) and the comment gives the reason, a passing
   re-probe spares a full retry (`Sources/CheapshotCore/OCR/OCR.swift:291`); its time cost is not
   measured anywhere.
2. `keep` prefers coverage over line count, so a retry with fewer, merged lines can win
   (`Sources/CheapshotCore/OCR/OCR.swift:327`). That is the intent, pinned both ways
   (`Tests/CheapshotCoreTests/OCRRetryTests.swift:265`,
   `Tests/CheapshotCoreTests/OCRRetryTests.swift:275`). Open: can a retry that covers more probe
   boxes still drop text the probe itself missed but the first pass read? The line-for-line rule
   in `recognizeLayout` (`Sources/CheapshotCore/OCR/OCR.swift:196`) answers a different question
   (a region replacement), and the comment on `keep` explains why a count rule was dropped here
   (`Sources/CheapshotCore/OCR/OCR.swift:318`).
3. On a banded read the cold trigger reads only the whole-image request's stats
   (`Sources/CheapshotCore/OCR/OCR.swift:353`). The comment names one case where main would retry
   and this would not (`Sources/CheapshotCore/OCR/OCR.swift:348`). Does the probe's thin check
   cover that case in practice?
4. The classifier accepts any image at least 200 x 200 px whose 4 most common 12-bit colours cover
   half the thumbnail (`Sources/CheapshotCore/OCR/OCR.swift:396`,
   `Sources/CheapshotCore/OCR/OCR.swift:402`). Could a flat-sky photo with no text pass as
   screenshot-like, so its empty pass is retried and spends budget? The tests pin a UI shape and a
   per-pixel noise photo (`Tests/CheapshotCoreTests/OCRRetryTests.swift:377`,
   `Tests/CheapshotCoreTests/OCRRetryTests.swift:387`), not a flat photo.
5. Mask refuses a thin read (`Sources/CheapshotCore/Mask/Masker.swift:1022`) while the text path
   prints the kept lines and reports `thin` (`Sources/CheapshotCLI/Runner.swift:753`). This looks
   intended: mask refuses because unread rows were never flagged and would show
   (`Sources/CheapshotCore/Mask/Masker.swift:1020`), while the Read hook gives a thin text read
   the same warning as a retried one (`plugin/hooks/cheapshot-read.sh:1078`). Worth a line in the
   docs rather than a code change.
6. `CheckedLayout.thin(emitting:)` measures another page against the same probe
   (`Sources/CheapshotCore/OCR/OCR.swift:243`). It needs no `usableCount` check of its own:
   `ReadCoverage.isThin` treats a nil probe as thin and applies the usable-box floor itself
   (`Sources/CheapshotPortable/OCR/ReadCoverage.swift:44`,
   `Sources/CheapshotPortable/OCR/ReadCoverage.swift:46`), and a stub that ran no probe keeps
   `thin` as it was (`Sources/CheapshotCore/OCR/OCR.swift:244`). Settled; kept here for the record.

TLDR: The open items are about probe cost, whether coverage-first keeping can lose text the probe
missed, the one banded retry gap, and classifier false positives; the text path's warning versus
mask's refusal and the `thin(emitting:)` floor are by design.
