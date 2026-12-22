# Contracts across component boundaries

These models isolate assumptions that connect stages. They describe the code
at 88f65a3 plus two independent proposals, the two-worker differential test
(5ea9a35) and the layout shortcut (ff73a24). Each model was
transcribed by hand. A checked theorem applies to its model. OS primitives,
Foundation and external hosts remain assumptions.

## What was checked

| Boundary | Result | Scope and source |
| --- | --- | --- |
| Binary result to Read hook | Proved in Lean | In the JSON emission and final status portion of Runner.runImages, zero requires both emission success and zero failed inputs. Only zero reaches the normal read shape check, with separate hook and binary timeouts (cheapshot-read.sh lines 1722–1729). |
| A JSON payload means the command passed | Counterexample in Lean | With successful emission and one failed input the final status is 1. Runner.swift lines 1139–1159 permit that ordering. |
| Image items to proxy output | Proved in Lean for ordered collection | A successful conversion of the entire list preserves position and cardinality. One missing conversion precludes a successful list. Assumes the adapter preserves the input sequence and forwards only on success. |
| Host forwarding and accounting | Tested | Both fake engines exercised conversion, failed reads and accounting on engine errors. The agy suite checks multiple images in order. Codex checks one local image. |
| Approval offer to grant | TLC model checked | One offer for one path, one approval attempt. Model Approve assumes serialized load, removal and save in pixels-batch.pl lines 110–150. Expiry and validation are abstract Boolean outcomes. |
| Ticket to checked copy | TLC model checked | Two readers can both observe a candidate. Only the successful rename can proceed to verification (PixelsTicketStore.swift lines 241–285). The model assumes a unique claim name and a single ticket generation. |
| Verified temporary to published file | TLC model checked | At most one of two contenders wins an exclusive placement, after verifying its temporary file. Publish.swift lines 163–233 recheck file identity. The abstraction groups exclusive link, rename and create as acquisition. |
| Ledger batch framing | Proved in Lean for framing | For complete batch appends, concatenating encoded batches preserves order and the last record ends in LF (Ledger.append(contentsOf:), lines 322–331). The optional separating newline belongs to the prior fragment. Two complete batches repairing the same tail insert one extra LF. Assumes a known last byte and contiguous writes. Single-entry append has no tail repair. |
| A failed write leaves the ledger unchanged | Counterexample in Lean | A three-byte write of the two JSON numbers 1 and 20, each followed by LF, leaves the first row and the digit 2. Ledger reports a short write without rolling back. |
| Custom rules to built-ins | Proved in Lean for a fold | The first loop splits at the custom rule count given the same full compiled list for cue lookahead, global indices and one initialization. Pass text, report, fence tracking and typed/spaced caches through unchanged at the split. This does not justify separate redactor calls (Redactor.swift lines 160–310). |
| Blank buffer to pixel reads | Proved in Lean | Given the successful length check and a four-byte aligned iteration, the fourth channel is in bounds. Two accepted samples in one channel differ by at most four. |
| All accepted pixels differ by at most two | Counterexample in Lean | First channel 100, then 98 and 102. BlankCheck compares to the first, not pairwise. |
| Token estimates to resized edges | Proved in Lean for integer arithmetic | Positive edge ceiling formulas agree. Both patch counts are at most 92 after the edge checks, so their product is at most 8,464. Bisection shrinks its interval and the terminal lower bound is maximal given monotone fits and a valid bracket. Floating aspect rounding is outside this lemma. |
| Minimum-width shortcut to median | Proved in Z3 over reals | A passing bound implies acceptance given positive minimum ≤ median ≤ maximum. Rejecting on that bound is unsound. Widths 10, 10.2, 10.301 pass the median test. The Swift oracle tests cover actual floating behavior. |
| Fence count between text runs | Proved in Z3 for the transition | Starting closed with zero counts, transitions plus a possible final close equal twice the number of runs opened. Z3 checks initialization and preservation. |
| Fenced line slots | Proved in Lean | Removing fence markers from the modeled indices leaves exactly the original consecutive indices in order (Layout.textParts). |
| Classifier to CI gate | Proved in Z3 for one job | With valid status values and no cancellation, the scheduler and aggregate agree on when a skip is allowed. The aggregate applies the predicate to every required job. |
| Parallel differential to serial comparison | Proved in Lean and Z3 for indices | Lean proves unique decomposition. Z3 also checks both directions against the finite lane lengths for a nonempty oracle list. Assumes independent computations, thread-safe scanners and redactors, and a join before reads. Eager evaluation before shape checks is outside the model. |

## Limits

Claims.tla checks three separate initial states and two clients. TLC explored
61 distinct states with five invariants. Stuttering is allowed. There is no
liveness claim. The model stops after one generation and does not simulate
crashes, replacement of a file after a check, lock semantics, post-failure
cleanup, or retries with a fresh name. Finish abstracts the identity, session,
time and content checks appropriate to that operation. A pass does not
establish the truth of those checks. The model assumes a successful save.
Seals on records (Seal.swift) are also a premise, not a cryptographic result.

On Linux the proxy suites, plugin/tests/test-hook.sh, plugin/tests/test-originals.sh and
scripts/test-ci-test-gate.sh passed with synthetic fixtures. On macOS the
following tests passed against baseline sources, 130 cases in total.
They exercise the implementation independently of the models.

- GoldenTests, GoldenRulesTests and RuleFileTests.testRejectsBadRegex
- LedgerMigrationResumeTests and MetadataScrubJPEGTests
- PixelsTicketStoreTests and PublishTests

In particular this model run did not exercise live external hosts or real
approval records.

## Reproduce

From this directory with Lean 4.37.1, Z3 5.5.0 and TLC 2026.12.16 on PATH, run
the following commands. Lean should exit successfully without placeholders.
Z3 should print unsat, sat, unsat, unsat, unsat in that order. Only the second
query asks for an example. TLC should finish with no invariant violation.

```sh
lean Arithmetic.lean
```

```sh
lean Boundaries.lean
```

```sh
z3 Bounds.smt2
```

```sh
tlc -workers 1 -config Claims.cfg Claims.tla
```
