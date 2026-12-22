# Proofs

Rules the code relies on without saying so, or says only in a comment, checked with proof tools after 0.7.3. `sh docs/proofs/run.sh` checks them all in about a minute. CI does not run it: its runners do not have the tools.

Every proof is about a hand translation of the Swift, not the Swift itself. If the code changes, the translation has to change with it.

- **Proven**: the tool accepts the statement for every input the model allows.
- **Checked in full**: every case up to the stated size was tried.
- **Counterexample**: the statement is false, and the tool shows a case.

| Rule | Where | Result | Tool |
|---|---|---|---|
| Every band lies inside the image, and every pixel row is in some band | `Bands.plan` | Proven | Lean |
| A line up to 186 px tall is whole in some band, clear of the cut margin; 186 is the most | `Bands.plan`, `isCut` | Proven | Lean |
| The plan has more than 40 bands exactly when the image is over 12,992 px tall | `Bands.plan` | Proven | Lean |
| Correcting the counts never empties a report that names something, leaves no count below 1, adds no name, and raises no count except to lift it to 1 | `Redactor.correctedCounts` | Proven | Lean |
| The resize search returns a size that fits, one pixel longer does not fit, and a size that fits never costs more than the tier's cap | `Tokens.resizedSize` | Proven, taking the short edge as any function of the long one | Lean |
| The comparison behind reading order is a real order | `Layout.readingOrder` | Counterexample in 0.7.3: tops of -infinity, NaN and +infinity. Proven for the comparison as it is now. OCR drops such boxes, so a real page never reached it | Lean |
| A box dropped as a duplicate is still painted, 3.5 px past every side | `Masker.dedupe`, `painted` | Proven in exact arithmetic; rounding of Doubles is not covered | Z3 |
| Every pixel a box touches is filled | `Masker.painted` | Proven, same limit | Z3 |
| Cutting a painted box out of another loses no point outside the paint | `Masker.minus` | Proven, same limit | Z3 |
| The padded inner box stays inside the padded outer one | `Masker.dedupe` | Proven for a box fully inside. Counterexample with the half pixel of slack `covered` allows: a pixel of padding is lost, never the box | Z3 |
| The gate's counters are exact and never negative, it refuses nothing once every request is back, and an abandoned request never returns a value as if in time | `VisionGate` | Checked in full for 6 requests one at a time and 5 together | TLC |
| At most 4 requests are stuck at once | `VisionGate` | Checked in full one at a time. Counterexample when requests overlap, which the source comment says | TLC |
