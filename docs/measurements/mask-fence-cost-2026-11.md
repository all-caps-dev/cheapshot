# Mask fence cost measurement, 2026-11

- macOS: Version 27.2.1 (Build 26B131)
- CPU count (active processors): 12
- Git commit (HEAD when measured): dcb925c
- Rerun: CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/mask-fence-cost-2026-11.md swift test --filter MaskFenceCostMeasurementTests
- Compared: `Masker.boxes(layout:plain:textOutput:redactor:minConfidence:)`, best of 3, on synthetic pages.
- Build: debug (`swift test`), so the absolute times are not release times; only the shape across rows is meaningful.
- Scope: the pure half only (`Masker.boxes`), not a whole mask round. The card's +4% at 500 and +14% at 1,600 were for the whole round, Vision included, so the fence share is a smaller percentage there; this table isolates the pure half, so its percentages are larger.
- Redactor: one custom KEY rule, not the builtin set, so the numbers show the fence path rather than the cost of every builtin rule.
- Fixture: 2000 synthetic lines per page. `fences / 2` isolated fenced lines, each adding an opening and a closing ```. Every tenth line is under the 0.3 floor, and two hundred fixed plain lines hold a fake key assembled at runtime, so the redaction work is the same on every page and the fence lines are the only difference. No Vision and no image: the pure half only.

## Table

| Fence lines | Total lines | Boxes | Best of 3 (ms) | µs per line | Change vs 2 fences |
|---|---|---|---|---|---|
| 2 | 2000 | 400 | 237.0 | 118.5 | +0.0% |
| 100 | 2000 | 400 | 243.3 | 121.6 | +2.6% |
| 500 | 2000 | 400 | 275.8 | 137.9 | +16.3% |
| 1600 | 2000 | 400 | 365.8 | 182.9 | +54.3% |

The 1600-fence page took +54.3% against the 2-fence page on this build. The fence lines are the only difference between the pages, so the change is the fence path's cost at this size.

## Proposed trim (not implemented)

The fence path rebuilds the page's readings for each pass. `boxes` reads the layout, the floor-filtered layout, both plain passes and the text output, and every `flag` call redacts the same line texts again; `renderedBoxes` also builds a probe entry for every part, so a page with many fences makes each pass longer. The measured change from 2 to 1600 fence lines is +54.3% on this debug build.

Trim: reuse per-line redactions across reads. Cache `redactor.redact(line)` by the line's text for one `boxes` call and hand the cache to each `flag`. The layout, the floor-filtered layout, the two plain passes and the text output repeat the same line texts, so the cache removes the repeated per-line redactions after the first pass. Expected saving: the repeated per-line redaction work is a large share of the measured increase; the 1,600-fence row's probe alone holds about 3,600 entries and each pass redacts them again, so the 1,600-fence row should drop back toward the 2-fence row. The fence-specific probe build and line-up work is untouched, so the saving is a fraction of the measured delta, not all of it. The exact share is for the differential run to confirm.

Before the trim lands, a differential fuzz must prove, on seeded pages with fences, faint lines and blank lines, that the boxes are identical to today's as a set (same rects, same reasons) and that the leak oracle in `MaskFenceLayoutTests` still reports nothing. A trim may never paint less than main.
