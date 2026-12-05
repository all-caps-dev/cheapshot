# Advisory review: PR #40, apply the rule selection (CHE-60)

Reviewed commit: `4410ee49` ("CHE-60: apply the rule selection; Golden/rules cases (#40)",
merged Sat Nov 28 2026). Current tree at origin/main cb45f325. `RuleSelection.swift`,
`RuleCatalog.swift` and `RuleFile.swift` line numbers below are from the commit unless the current
tree is named, because this review is of the PR. The current tree adds `partial`/`partialByName` to
RuleSelection and a `dependencies` list to RuleCatalog (54e90296, "--preset, --all-rules,
--list-rules and weakened-run marks"), plus the `--preset`/`--all-rules` CLI flags and the weakened-run
stderr mark in Runner; those are noted where they change a claim. This is an advisory read only:
no source or test file was changed. Nothing here replaces `pre-push-review`.

The focus of the review is: can the selection drop a rule it should keep, and what the Golden/rules
cases do not cover. Every claim is a code read unless marked. The builder reports that
`swift test --filter GoldenRulesTests` ran on its tree with 11 tests and 0 failures; not rerun in the
review.

## Summary

The commit turns the rules file v2 parser (CHE-59, 72fa67b6) into the selection one run uses.
`RuleSelection.resolve` (Sources/CheapshotPortable/Redaction/RuleSelection.swift:58-87 at 4410ee49)
takes three things: the parsed contents (`RuleFileContents`), a `--preset` override and a
`RuleTogglePolicy` (`honour` / `allRules` / `locked([.credentials])`), and returns one object:
`customRules` (enabled, in file order), the `preset` in force, and `disabled` (built-in names switched
off, in catalog order). `rules` (RuleSelection.swift:35-37) is custom rules first, then `Rule.builtin`
filtered by the disabled set, so several rules of one name (SECRET x9, PHONE x2, STRIPE_KEY x2,
OPENAI_KEY x2, IPV4 x2, as of the commit) all go off together. `Redactor(selection:)` (RuleSelection.swift:94-99) builds the redactor from that order.

The selection mechanics:

- The `--preset` override replaces the file's `preset` but the file's `disabled` list still applies
  (RuleSelection.swift:63, 79-80, comment at :52-54). The override is case-insensitive and must name
  a built-in or one of the file's user presets; anything else throws `PresetError` (RuleSelection.swift:64-71).
- The preset is resolved built-in first, then user presets (RuleSelection.swift:79). A user preset
  that shadows a built-in one is refused by the parser (RuleFile.swift:133-136 at 4410ee49), so the
  order cannot silently pick the wrong one.
- `locked(groups)` subtracts the locked groups' names from the disabled set (RuleSelection.swift:81-82),
  so a preset or a file's `disabled` list cannot turn a locked group off.
- `allRules` wins over every toggle and preset: it returns `preset = everything` and an empty
  `disabled`, but the file's custom rules still apply (RuleSelection.swift:73-75). An
  unknown `--preset` still throws under it, on purpose (RuleSelection.swift:64-71, comment at :55-57).
- Only built-in names are ever filtered by presets or `disabled`; custom rules are never filtered
  (RuleSelection.swift:37, :60, :79, and the test at GoldenRulesTests.swift:96-101 at 4410ee49).
- `isWeakened` is `!disabled.isEmpty` (RuleSelection.swift:32); the name is honest and nothing calls it
  at this commit yet.

The failure direction is toward more redaction: the rule file is parsed strictly for a named file
(throws on any problem) and leniently for the default file (unknown preset or name warns and is
ignored), and `RuleSelection` receives only the resolved data. The test at
GoldenRulesTests.swift:140-147 at 4410ee49 (`testLockedGroupsStayOn`) pins the Q5-C switch; the
test at :129-138 pins the dropped-preset fallback to everything.

The commit's own notes: ROUTING's description (RuleCatalog.swift:83 at 4410ee49) now says that turning
ROUTING off also stops BANK_ACCT catching an account number without an account word, because BANK_ACCT's
MICR cue is the `[ROUTING]` placeholder (Rule.swift:272 at 4410ee49, current tree :376; the comment
at Rule.swift:269-271 at 4410ee49 says the cue is `[ROUTING]`). Six Golden/rules cases were added
(`01-one-preset`, `02-two-names-off`, `03-group-off`, `04-custom-rule-off`, `05-user-preset`,
`06-preset-override`), all strict-parsed, all also checked under `--all-rules`; plus a unit-level set
of 11 tests. The redaction gate went 64 to 75 (scripts/check-redaction-tests.sh:9-10 at 4410ee49).
The squash-message counts ("all 62 golden cases", "Redaction gate: 70 tests") do not match the diff
(63 cases pinned at GoldenRulesTests.swift:24, 75 expected tests).

Test-level hygiene: Golden/rules cases are loaded with `strict: true` (GoldenRulesTests.swift:55-57),
the same strictness the CLI uses for a named file. The rules cases pin the happy paths; the lenient
default-file path is pinned only at the unit level (`testDroppedPresetMeansEverything`).

## Correctness risks

1. **A dropped shadowing user preset degrades to the built-in preset, which can keep fewer rules on
   than the file asked for (lenient default-file path).** The parser soft-warns and drops a user
   preset whose name is a built-in preset's name (RuleFile.swift:133-136 at 4410ee49). The selection
   then resolves the file's `preset` field against the built-in first (RuleSelection.swift:79): a file
   `{"version": 2, "preset": "secrets-only", "presets": {"secrets-only": {"disabled": ["IPV4"]}}}` in
   the default slot keeps only the credentials group, because `secrets-only` resolves to the built-in,
   whose `disabled` set is every non-credential name (RuleCatalog.swift:96-97 at 4410ee49). The user
   preset the file actually defines (keep everything but IPV4) is gone, and the run is weaker than the
   file intended. The strict named-file path avoids this (the parse throws, RuleFile.swift:133-136).
   The warning says only "ignoring the file's version" (current RuleFile.swift:136), so the user must
   infer that the built-in preset applies. This is the one path in the change that can drop a rule the file said to
   keep, and it is exactly the lenient path the default file exists for.
   - Severity: low to medium, lenient default-file only; not reachable through a named file.
   - Fix direction (follow-up, not in this review): when a shadowing user preset is dropped, also drop
     the file's `preset` field, which resolves to `everything` (the documented failure direction), or
     refuse the file. Note: no production code calls `RuleSelection.resolve` at this commit; the risk
     materialises when the CLI wires it in.

2. **`--preset=everything` is not an escape hatch.** The override replaces only the preset, never the
   file's `disabled` list (RuleSelection.swift:63, 79-80 at 4410ee49, comment at :52-54). A file with
   `disabled: ["EMAIL"]` plus `--preset=everything` still runs with EMAIL off. This is documented in
   the code comment, so it is a deliberate design, but it is also easy to misread: a caller expecting
   `--preset=everything` to mean "all rules" is wrong in exactly the silent direction (rules off).
   No unit test or golden case pins this (see Test gaps, item 5).

3. **A custom rule named like a built-in is never filtered, deliberately and pinned only for the
   off case.** `rules` filters `Rule.builtin` by name and never touches custom rules
   (RuleSelection.swift:35-37); only the off-case is pinned (GoldenRulesTests.swift:96-101 at
   4410ee49). A custom `EMAIL` alongside the built-in `EMAIL` still has the built-in on: both run, the
   custom one first and winning any overlap (the same semantics as the unnamed case, pinned at
   GoldenRulesTests.swift:88-92), and both report under the same name. That is defensible, but the
   interaction is unpinned and invisible in the weakened-run mark.
   - Severity: low; the weakened case cannot hide the custom rule (verified by the test that keeps
     the custom rule on under `secrets-only`), and the on case cannot drop the custom rule either.

4. **`allRules` silently discards the file's toggles.** The file's `preset` and `disabled` are dropped
   entirely (RuleSelection.swift:73-75 at 4410ee49) while the custom rules apply unchanged. That is
   the intended Q5-A behavior for agent reads (mask and the hook), but a user who passes a file and
   then `--all-rules` (or a caller that defaults to `allRules`) is not told the file was ignored;
   the only mark is the absence of a weakened notice. Note that at this commit nothing calls the
   selection, so this is a design statement, not a bug.

5. **The selection trusts the parser for `disabled` expansion.** `RuleCatalog.resolve` (RuleCatalog.swift:127-135
   at 4410ee49) expands `group:<group>` in the `disabled` list at parse time, so `RuleSelection` never
   has to re-check names. It re-filters its own output with `RuleCatalog.names.filter` (RuleSelection.swift:84-85),
   so an unknown name in a preset or a user preset would be silently dropped rather than reported.
   The parser guards both paths (RuleFile.swift:111-119 at 4410ee49), so only a hand-built
   `RuleFileContents` could reach this, which is the test-only path.
   - Severity: low; code read, no path found in production.

6. **Nothing calls the selection at this commit.** The squash message itself notes "Nothing calls it
   yet" (CHE-60 bullet). The selection is pinned by unit and golden tests only; the CLI wiring (the
   `--preset` / `--all-rules` flags, the weakened-run stderr mark, `--list-rules`) landed in the next
   commit (54e90296, "CHE-61: ..."). So the code was never run through a real redaction path at merge
   time; the first production exercise of it was the one right after. This is a process note, not a
   defect; the commit's tests pass on the current tree (no caller in the tree at 4410ee49; the first
   caller is current Runner.swift:106-108, from 54e90296).

## Test gaps

1. **No golden case for the preset + file's `disabled` union** (RuleSelection.swift:80). Case 01 uses a
   preset alone (one-preset), case 02 a `disabled` list alone, case 06 an override. No fixture has
   both a preset and a `disabled` list, so a regression that applies one but not the other would not
   be caught.
2. **No golden case for the locked policy** (RuleSelection.swift:81-82). The Q5-C switch is pinned only
   at the unit level (GoldenRulesTests.swift:140-147 at 4410ee49), never at the fixture level. No
   `Golden/rules/NN-locked-group/` exists.
3. **No golden case for the lenient default-file path.** Every rules case is strict-parsed
   (GoldenRulesTests.swift:55-57 at 4410ee49). A broken default file, an unknown name in a default
   file and a shadowing user preset in a default file are all outside the golden cases; the closest
   is the unit test `testDroppedPresetMeansEverything` (GoldenRulesTests.swift:129-138 at 4410ee49),
   which covers an unknown preset; the parser-level lenient cases are pinned in current
   RuleFileV2Tests.swift:101, :119 and :127, but not the selection for a shadowed `secrets-only`.
4. **No golden case for a custom rule sharing a built-in name while the built-in stays on.** Only the
   off case is pinned (GoldenRulesTests.swift:96-101 at 4410ee49), and no case checks the
   both-on case where the custom rule shadows the built-in (same placeholder, same count).
5. **No case pins `--preset=everything` with a non-empty `disabled` list** (the risk 2 scenario), and
   no case pins the unknown `--preset` override error at the Golden level (unit-only:
   GoldenRulesTests.swift:122-127 at 4410ee49).
6. **No case combining `--preset` with a custom rule.** Case 04 has custom rules but no override, and
   case 06 has an override but no custom rules, so the override + custom-rule interaction (the
   override is resolved before the custom rules apply, and under `allRules` the custom rules still
   apply) is unexercised.
7. **The exact-count pins were brittle and broke twice.** The commit pins `names.count == 63`
   (GoldenRulesTests.swift:24) and "75 tests" in scripts/check-redaction-tests.sh:10. Golden cases #32
   and #44 broke the pins in turn (golden case 63 from #32 broke the original 62 pin, which this PR's merge fix set to 63; case 64 from #44 then broke the 63 pin), forcing a change to `>= 64` in #41 (current tree,
   GoldenRulesTests.swift:26). The script's exact count was later replaced by per-suite floors
   (current scripts/check-redaction-tests.sh:6-9).
8. **No case pins the `--all-rules` behavior for a case that has custom rules plus a weakened
   expectation**: case 04 (`04-custom-rule-off`) is the only case with custom rules, and its allRules
   check (GoldenRulesTests.swift:69-72 at 4410ee49) passes the file's custom rules through, which is
   the same as the plain redactor with custom rules. A custom rule with `enabled: false` is dropped by
   the parser and never reaches the selection; case 04's expected output leaves `INT-123456`
   unredacted (Golden/rules/04-custom-rule-off/expected.txt:5), which pins that the disabled custom
   rule never runs. What is left unpinned is a weakened expectation combined with custom rules under
   allRules.

## Follow-ups

1. Make the shadowing-user-preset fallback land on `everything` (or refuse the file) instead of the
   built-in preset (risk 1). This is the one change in this review that would actually change what a
   run does, and it is confined to the lenient default-file path. A strict named file already throws,
   so the strict path needs no change.
2. Pin `--preset=everything` against a non-empty `disabled` list (risk 2) with a unit test, and say
   in the docs that `--preset` replaces only the preset, never the disabled list. The behavior is
   correct, just unpinned.
3. Pin the custom-rule-named-like-a-built-in case with the built-in still on (risk 3). This is
   documentation and a unit test, not a behavior change.
4. Done on main: the Golden-case pin is a floor (`>= 64`, current GoldenRulesTests.swift:26) and the
   check script uses per-suite floors (current scripts/check-redaction-tests.sh:6-9). No action left.
5. Note the weakened-run mark limitation at this commit: no stderr/JSON/ledger mark exists yet, so
   a weakened run is silent. The mark landed in #41 and should be checked against the ROUTING case
   once it is wired.
6. Cosmetic: the squash message says "all 62 golden cases byte-identical" and "Redaction gate: 70
   tests", while the diff pins 63 cases and 75 tests (scripts/check-redaction-tests.sh:10 at 4410ee49,
   GoldenRulesTests.swift:24). Not a code change.
7. Consider whether `allRules` should say the file's toggles were ignored when an override is
   passed under it. Today the override is validated and then discarded (RuleSelection.swift:70-75 at
   4410ee49) with no visible effect on output.

## Verdict

sound with follow-ups

The mechanics are sound and deliberately fail toward more redaction: a
named file throws, an unknown preset in a lenient file falls back to everything, locked groups are
protected, and custom rules are never filtered by built-in names. The six golden cases cover the
happy paths and each doubles as an `--all-rules` check, and the unit tests pin the selection itself.
The one path that can drop a rule a file asked to keep (the shadowing user preset in the lenient
default-file path) is real but confined to that path and to the one unpinned case (risk 1). The
follow-ups are documentation, pinning and one fix, none of which block keeping the code as merged.
