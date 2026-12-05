# Advisory review: PR #38, CHE-58 RuleCatalog (commit 7c82e3c2)

Reviewed commit: `7c82e3c2b9efdad81540453343b3ca9acdb10713`, "CHE-58: RuleCatalog with groups, labels and the two built-in presets (#38)", 2026-11-28.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the current tree at `ee45fc9c` (origin/main has since moved to cb45f325; current-tree line numbers here are at ee45fc9c). Line numbers are from commit `7c82e3c2`, with current-tree line numbers given where a later commit changed the same code. `git diff 7c82e3c2~1 7c82e3c2` touches `.github/workflows/ci.yml`, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift` (new, 146 lines), `Tests/CheapshotPortableTests/RuleCatalogTests.swift` (new, 67 lines) and `scripts/check-redaction-tests.sh`. This review changes no source or test file. No `swift test` run; the machine is shared with other jobs. The redaction gate at the commit was bumped 41 to 47 (`scripts/check-redaction-tests.sh:10`), matching 2 Golden + 18 Redactor + 15 Validators + 6 RuleFile + 6 RuleCatalog.

Focus question (from the card): rules missing from the catalog or a preset, so a preset masks less than expected.

## Summary

PR #38 adds a catalog of one entry per built-in rule (37 entries at commit, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift:51-89`), each with a group (credentials 29, personal 3, financial 4, network 1), a plain label and a one-line description, plus two presets (`RuleCatalog.swift:94-98`): `everything` (default, disables nothing) and `secrets-only` (keeps credentials, disables the other three groups). Lookups (`entry(named:)`, `preset(named:)`, `resolve`) are ASCII-guarded before case folding, and `resolve` handles the `group:<group>` form. The commit message says the redaction gate runs 46 tests; the gate comment and script say 47 (`scripts/check-redaction-tests.sh:10`), and 2+18+15+6+6 = 47, so the message undercounts by one. Cosmetic.

At the commit, the catalog is complete and consistent with `Rule.builtin`: the test at `Tests/CheapshotPortableTests/RuleCatalogTests.swift:6-13` fails if a built-in has no entry, if an entry names no built-in, or if the catalog is listed in a different order than `Rule.builtin` (deduped). That test is the one thing standing between a future rule and a silent catalog gap; the current catalog order was re-verified by the IPV6 commit (`2d9cabf1`).

Later commits changed this code, so the commit-time shape is not the tree today: `IPV6` was added (`2d9cabf1`, current catalog line 88, network now `["IPV6", "IPV4"]`), the CLI wiring was added (`4410ee49`, `54e90296`, with `RuleSelection` and weakened-run marks), and the redaction gate moved from a fixed 47 to per-suite floors (`scripts/check-redaction-tests.sh` today, plus `scripts/test-floors/redaction/`). The current tree is cited where it matters.

## Correctness risks

1. **Rules that lean on another rule are not flagged at the commit.** `BANK_ACCT`'s pattern at `Rule.swift:246` (commit) has a lookbehind that matches an account word or `\[ROUTING\]`: `(?<=(?:\b(?:acct|account|a/c|micr)\b|\[ROUTING\])[^\n\d]{0,20})`. When `ROUTING` is switched off, `BANK_ACCT` still runs but catches only an account number next to an account word, losing the MICR cue. Any selection that turns `ROUTING` off weakens the run and the commit says nothing: the `ROUTING` entry (commit `RuleCatalog.swift:83`, "US ABA routing numbers that pass the checksum.") does not mention the dependency, and `secrets-only` disables the whole financial group so its disable cannot be told apart from the financial group's default. The subject preset does the same thing as the current tree's `dependencies` list (current `RuleCatalog.swift:101-107`: `BANK_ACCT` needs `ROUTING`, lost "no MICR cue"), which is what the current tree added in `54e90296` and surfaces as weakened-run marks (current `RuleSelection.swift:36-47`). At the commit, the only guard is a reader who knows the pattern. Risk: a user-defined preset that disables only `ROUTING` masks less than they expect, without a warning. Low severity because the built-in presets disable both, but the commit provides no tripwire for the third case.

2. **The preset `disabled` is a `Set<String>` (commit `RuleCatalog.swift:97`).** Set iteration order is nondeterministic, so any consumer that iterates it raw prints a different list on each run. At the commit no consumer existed (the CLI wiring came later), so this is latent. Every current consumer filters by catalog order (`RuleSelection.swift:100`, `let disabled = RuleCatalog.names.filter { off.contains($0) }`), which pins the output. Risk: a future `--list-rules` or a new caller iterating the raw set would produce unstable output. No action at this commit; worth keeping the discipline.

3. **The credentials group is classified by bucket, not by intent, and `secrets-only` keeps it all.** `PRODUCT_KEY` is a credential (commit `RuleCatalog.swift:81`) and `TOKEN` (the catch-all for keys with no known prefix, commit line 87) is a credential too. So "secrets-only" keeps both. That is the intended reading of the bucket, but a reader of the preset could expect `secrets-only` to mean "keys, tokens and passwords", not "keys and random-looking strings": `TOKEN` is the catch-all, including any long mixed-case string, which is the broadest rule in the catalog. Also unverified: whether keeping `PRODUCT_KEY` in the credentials group was a question Ryan answered; the entry description says "Windows and Office product keys" with no flag. Low.

4. **The commit-time catalog has no weakened-run concept.** A run with anything off (a file, a user preset, `--preset secrets-only`) prints a silent weakened result at this commit; the "weakened run" reporting came in `54e90296` (current `Runner.swift:84-88`, `Options.swift:376-392`). This is not a defect in the PR; it is a gap in the feature it was built for. The card says nothing ships from this review.

5. **`resolve` is deliberately not a preset lookup.** `resolve("secrets-only")` returns nil (a disabled-list item naming a preset is not a rule), which is correct but worth knowing: a user who writes `"secrets-only"` into a file's `disabled` list gets a warning, not a preset. Correct behavior by code (`RuleCatalog.swift:134` at the commit), though no test pins `resolve("secrets-only")`; commit `RuleCatalogTests.swift:45-46` pin only `NOT_A_RULE` and the empty string.

6. **ASCII guard is tight.** `isASCII` (commit `RuleCatalog.swift:138`) runs before any case folding in `entry(named:)`, `preset(named:)` and `resolve`, and `RuleCatalogTests.swift:50-66` pins it, including the one non-ASCII scalar that lowercases to an ASCII letter (the Kelvin sign, line 60 of the file). Full Unicode case mapping would turn `\u{17F}ecret` into SECRET; the guard correctly refuses. No risk here.

## Test gaps

1. **The credentials group is pinned by count, not by set (commit `RuleCatalogTests.swift:24`).** `testGroupSizesMatchThePlan` pins personal, financial and network as exact `Set`s but credentials as a count of 29. Admittedly, the per-group exact-set tests catch any swap of a rule between credentials and another group (the other group's set would change), so the practical undetectable mutation is a within-credentials rearrangement, which is harmless for presets. The real gap is that the count 29 itself is a magic number with no provenance: adding a legitimate credential forces an edit of this test, which is the intended behavior, but it is not documented as intentional, and a wrong count (say, 28) fails only that one assertion. Pin the exact credentials set and the count is redundant.

2. **No end-to-end test that a preset is applied.** At the commit, `RuleCatalog` is standalone: nothing in the binary reads it. The wiring came in `4410ee49` and `54e90296` (current `Sources/CheapshotPortable/Redaction/RuleSelection.swift:73-102`, and `Tests/CheapshotCLITests/RulesFlagsTests.swift`), which added its own tests. The catalog is verified in isolation; nothing pins that a rules file with `preset: "secrets-only"` actually disables the non-credentials groups in the produced redactor. That gap is closed by later commits, so it is not a finding against this PR; it is a boundary worth stating.

3. **`RuleGroup.label` is unverified (commit `RuleCatalog.swift:20-27`).** `testEveryEntryHasLabelAndOneLineDescription` (commit `RuleCatalogTests.swift:15-21`) pins each entry's own `label` and `description`, but nothing pins `RuleGroup.label` non-empty or the four labels matching the docs. A typo in a group label would ship silently. Minor.

4. **No test that the two built-in presets are the only presets, in the shape the CLI reads.** `testPresetsAreEverythingAndSecretsOnly` (commit `RuleCatalogTests.swift:30-38`) checks names, `everything`, `defaultPreset` and the exact credentials set, but not that the two presets are the whole universe (e.g., that there is no third preset smuggled in by a typo). `RuleCatalog.presets.map(\.name)` is checked to equal `["everything", "secrets-only"]`, so this is pinned. Noted as a pass, not a gap.

5. **No test for the current-tree shape.** The commit's tests do not exercise the `dependencies` list at all (it did not exist then). Current tests pin the network group as `["IPV6", "IPV4"]` (current `RuleCatalogTests.swift:27`) and the dependencies indirectly through `RulesFlagsTests` and `GoldenRulesTests`. A new dependency entry added to `RuleCatalog` (current line 104) is not pinned by a catalog test of its own; only the wiring tests see it. Minor.

## Follow-ups

1. **Keep the ROUTING/BANK_ACCT dependency in sync.** The current tree added the `dependencies` list (current `RuleCatalog.swift:101-107`) and a weakened-run mark (current `RuleSelection.swift:36-47`) and the ROUTING description now names the loss (current `RuleCatalog.swift:83`: "Off also stops BANK_ACCT catching an account number that follows one with no account word."). Any new rule that leans on another should get the same: an entry in `dependencies`, not just a comment.

2. **Pin the exact credentials set in the group-size test** (one line: replace the count 29 with an exact `Set`). Same test would then pin the count itself.

3. **Pin `RuleGroup.label` non-empty** in the same test pass.

4. **Keep preset `disabled` order out of consumer output.** Anything that iterates a preset's `disabled` set must sort by catalog order (`RuleSelection.swift:100` does this) rather than iterate the raw set.

5. **Fix the commit-message count** ("46 tests") if a later commit edits the gate comment; the gate comment and script say 47. Cosmetic, no change.

6. **Nothing ships from this review**; any finding worth fixing lands as its own card, not a change to this PR.

## Verdict

sound with follow-ups

The catalog is complete and consistent with `Rule.builtin` at the commit (the test enforces it), the ASCII guard is tight and pinned, and the one real risk at commit time is that rules leaning on another rule (BANK_ACCT on ROUTING) were not flagged; that was handled by later commits, which is why this is follow-ups, not a fix.
