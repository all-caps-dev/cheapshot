# Proofs

Rules the code relies on without saying so, or says only in a comment, checked with proof tools at 0.7.3. `sh docs/proofs/run.sh` checks them all in about a minute. CI does not run it: its runners do not have the tools.

Every proof is about a hand translation of the Swift, not the Swift itself. If the code changes, the translation has to change with it.

- **Proven**: the tool accepts the statement for every input that meets the conditions in the row.
- **Checked in full**: every case up to the stated size was tried.
- **Counterexample**: the statement is false, and the tool shows a case.

## Bands (`Bands.plan`, `isCut`), Lean

| Rule | Result |
|---|---|
| Every band lies inside the image | Proven |
| Every pixel row of an image taller than one band is in some band | Proven |
| On an image taller than one band, a line up to 186 px tall is whole in some band, clear of the cut margin | Proven, for line edges at any fraction of a pixel |
| 186 px is the most | Proven: for every k, a line 186 + 2/k px tall on a 2,000 px image is cut in every band |
| The plan has more than 40 bands exactly when the image is over 12,992 px tall | Proven |

## Counts and tokens (`Redactor.correctedCounts`, `Tokens.resizedSize`), Lean

| Rule | Result |
|---|---|
| Correcting the counts never empties a report that names something, leaves no count below 1 and adds no name | Proven |
| It raises no count, except to lift one to 1 | Proven when nothing owed is negative; the code only ever counts debts up |
| An image that has to shrink gets a size that fits, and one pixel longer does not fit | Proven for a wide image whose rounding gives a long edge of 1 a short edge of 1, and the full width the full height |
| A size that fits never costs more than the tier's cap | Proven |

## Reading order (`Layout.readingOrder`), Lean

| Rule | Result |
|---|---|
| The comparison is an order ("the order stays total", says its comment) | Counterexample: of three lines with the same left edge and tops of -infinity, NaN and +infinity, the first ties with the second and the second with the third, but the first comes before the third |
| Comparing `left(p.top) < left(q.top)` instead would be an order | Proven |

OCR drops boxes that are not finite, so no page that was read gets there, and tests hold the present behaviour fixed. The code is left as it is.

## Paint (`Masker`), Z3

In exact arithmetic: the rounding of Doubles is not covered. Boxes here have a width and a height.

| Rule | Result |
|---|---|
| Every image pixel a box touches is filled | Proven |
| A box that one `dedupe` drops is painted by the box that covers it, 3.5 px past every side or up to the image edge | Proven |
| The padded inner box stays inside the padded outer one, as `dedupe`'s comment says | Proven for a box fully inside. Counterexample with the half pixel of slack `covered` allows |
| With that slack, at most 2 px of padding is lost on any side | Proven |
| Cutting a painted box out of one it overlaps loses no point outside the paint | Proven |

## The Vision gate (`VisionGate`), TLC

| Rule | Result |
|---|---|
| The counts of stuck requests, and of those in the current run, are exact; no counter goes negative | Checked in full for 8 requests one at a time and 5 together |
| Nothing is refused once every request is back, and an abandoned request never counts as answered in time | Same |
| At most 4 requests are stuck at once | Checked in full for 8 requests one at a time. Counterexample when requests overlap, as the source comment says |
