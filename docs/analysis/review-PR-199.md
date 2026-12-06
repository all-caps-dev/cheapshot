# Advisory review: PR #199, a code-built rule name is rewritten to a plain token (CHE-350)

Reviewed commit: `870a5209c8abf9da44a60e2ed1c7b00735e4c5b8`, "Replace non-token characters in a code-built rule name (CHE-350) (#199)", 2026-12-05 06:50 -0500.
Scope: advisory only. This is not a pre-push-review and it ships nothing. The commit changes `Sources/CheapshotPortable/Redaction/Rule.swift`, `RuleFile.swift`, adds `Tests/CheapshotPortableTests/RuleNameTests.swift`, and adds one CHANGELOG bullet.
Line numbers: `Rule.swift`, `RuleFile.swift`, `RuleNameTests.swift` and the cited helper files were read at the current tree (origin/main `6f0ac742`). `Rule.swift` and `RuleFile.swift` are unchanged between `870a5209` and the current tree for the lines cited here; the citations are current-tree lines.

## Summary

The commit makes `Rule.init` replace every Character outside ASCII letters, digits, `_` and `-` with `_` (`Sources/CheapshotPortable/Redaction/Rule.swift:56-64`), adds `Rule.isPlainName` and `Rule.isPlainNameCharacter` (`Rule.swift:71-79`), and routes `RuleFile`'s existing name check through the shared predicate (`Sources/CheapshotPortable/Redaction/RuleFile.swift:179-185`). It adds `Tests/CheapshotPortableTests/RuleNameTests.swift:8-63` and a floor of 5 in `scripts/test-floors/redaction/RuleNameTests`.

The change cannot remove a hit. `Redactor.hits(of:in:)` chooses spans from `rule.pattern`, `rule.matcher` and `rule.validator` and never reads `rule.name` (`Sources/CheapshotPortable/Redaction/Redactor.swift:512-545`). The name is used only to build the `[NAME]` token and the report key (`Redactor.swift:320-338`). So every hit still becomes a token. The token is now always non-empty and free of newlines, brackets, spaces and non-ASCII characters, so it cannot split a line or end the placeholder early.

On the file path, `Rule.isPlainName` is logically identical to the inline predicate it replaces: the same `isASCII` plus letter/digit/`_`/`-` test (`RuleFile.swift:183-185`, `Rule.swift:77-79`). A `--rules` file still refuses the same names with the same error, and `RuleFile` still rejects duplicates (`RuleFile.swift:186-188`).

The one real weakness is caller-visible naming: a code-built name is now silently rewritten, so a caller that keys on the original string loses it, and two distinct names can merge into one report key. Neither outcome loses a redaction. Details below.

No tests were run for this review; it is a read of the code and tests.

## Correctness risks

1. **A silent rename changes the caller-visible count key.** `Rule.init` rewrites the name (`Rule.swift:63-64`), and `Redactor.replace` stores the count under the rewritten name (`Redactor.swift:333`). A caller that passes `Rule(name: "MY.RULE", ...)` and then reads `report.counts["MY.RULE"]` now gets nil; the count is under `"MY_RULE"`. The existing test at `Tests/CheapshotPortableTests/MarkupDecodeTests.swift:694` already builds `"MY.RULE"` but asserts only that the secret is gone, not the key, so it does not catch the change. This is the intended fix, but it is a behaviour change for library callers. Masking is unaffected.

2. **Colliding sanitized names merge report counts.** `Rule.swift:63-64` maps distinct names to the same token: `"A B"` and `"A_B"` both become `"A_B"`, and `Redactor.swift:333` adds both under one key. `RuleFile` rejects duplicates after uppercasing (`RuleFile.swift:186-188`), but the code path has no such guard. The text is still fully redacted; only per-rule attribution is wrong.

3. **A sanitized name can equal a builtin name, which changes how `Redactor` classifies the rule.** `Redactor.builtinKeys` identifies a builtin by `name + "\0" + pattern` (`Redactor.swift:26`, `46-47`). A code-built custom rule named `"AWS.KEY"`, which the commit now rewrites to `"AWS_KEY"`, with the AWS_KEY builtin's pattern is classified as a builtin and loses the fence-free second reading (`Redactor.swift:88`, `140-141`); before the commit only a name already equal to a builtin's (`"SECRET"`) could do that. Builtins never cross a newline by contract (`Redactor.swift:20-21`), so for a rule that reads like the builtin that second reading would find nothing extra and no hit is lost. The key ignores `matcher` and `validator`, though: a rule with a builtin's name and pattern but its own newline-crossing `matcher` (`hits` uses the matcher, not the pattern, `Redactor.swift:514-519`) loses the hits that reading would have added.

4. **The allowed `-` is not accepted by the placeholder-shape readers.** `Rule.isPlainName` permits `-` (`Rule.swift:77-79`), but `Validators.referenceShapes` treats only `[A-Z0-9_]+` as already redacted (`Sources/CheapshotPortable/Redaction/Validators.swift:242`), and `BearerTail.placeholderEnd` accepts only an upper-case letter, digits and `_` (`Sources/CheapshotPortable/Redaction/BearerTail.swift:86-91`). A rule named `"MY-RULE"` therefore writes a `[MY-RULE]` token that is not recognized as already-redacted, so a later rule may redact it again, or a Bearer run glued to it may not be absorbed. A second redaction masks more or merges a count; a Bearer tail that is not absorbed is not masked at all, since the plain BEARER rule stops at `[` (`Rule.swift:292`), so that tail shows, as on main (review-PR-203 risk 5). The same holds for a code-built name with a lowercase letter, which `isPlainName` permits (`Rule.swift:77-79`) and `Rule.init` does not uppercase (`RuleFile` does, `RuleFile.swift:182`). This predates the commit because `RuleFile` already allowed `-`.

5. **The empty-name fallback collides with a real name.** `Rule.swift:63` turns `""` into `"_"`, and `"_"` is itself a valid plain name (`Rule.swift:73-75`), so an empty name and an explicit `"_"` rule share one report key. The empty case is otherwise fixed: `[]` is not the already-redacted shape and could be redacted again, as the comment at `Rule.swift:61-62` says.

## Test gaps

1. **Multi-scalar Character replacement is not pinned.** `Tests/CheapshotPortableTests/RuleNameTests.swift:9` claims "one per Character", but the cases at `RuleNameTests.swift:11-21` do not include a combining sequence. `Rule(name: "e\u{0301}x")` is one Character plus `x`, so it should become `"_x"`; the reject test at `RuleNameTests.swift:37` checks only that `isPlainName` refuses it, not what `init` maps it to.

2. **Colliding names are not pinned.** `RuleNameTests.swift:52` checks one rule's counts; no test builds two rules whose names sanitize to the same token, for example `"A B"` and `"A_B"`, and checks the merged key.

3. **All-non-plain and whitespace-only names are under-pinned.** `RuleNameTests.swift:20` covers `""` only. A name of three spaces (`"___"`), a lone combining mark (`"_"`), and a lone emoji are not pinned.

4. **The CLI JSON and Pipeline line paths are not exercised.** `RuleNameTests.swift:50-51` pins a text-level split count only. The fail-closed `Pipeline.withheld` path (`Sources/CheapshotCore/Pipeline/Pipeline.swift:126`, `253-255`) and `Runner.lineJSON` (`Sources/CheapshotCLI/Runner.swift:160-203`) are not run with a non-plain rule name, so the claim that `--json` stays aligned rests on the text-level proxy.

5. **The version 2 object form is not pinned in `RuleNameTests`.** `RuleNameTests.swift:57-62` exercises `RuleFile.parse` (version 1) only. The bad-name error text for both file forms, strict and not, is pinned elsewhere (`Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:84-92`, via `bothForms`), so this is a placement gap, not a coverage gap. Low value.

6. **`isPlainName` acceptance edges are not pinned.** `RuleNameTests.swift:40` checks only `"a-Z_09"`; `"-"` alone, `"_"` alone, and a leading digit are not pinned.

7. **`Redactor(rules:)` with a non-plain name is not tested.** `RuleNameTests.swift:48` uses `Redactor(customRules:)`. Both go through `Rule.init` (`Redactor.swift:38-64`), so this is minor.

## Follow-ups

1. **Document the rename and the report-key change.** The CHANGELOG bullet at `CHANGELOG.md:89` names the `A\nB` case; add one sentence that any non-plain name is rewritten and that `report.counts` follows the rewritten name, so callers know to key on `rule.name` after construction, not on the string they passed.

2. **Decide whether colliding sanitized names should warn or be rejected**, mirroring `RuleFile.swift:186-188`. Today the code path silently merges them (`Rule.swift:63-64`, `Redactor.swift:333`).

3. **Consider whether `-` should stay in the plain set.** If not, the sanitizer should map it to `_` so every token is recognized by `Validators.referenceShapes` (`Validators.swift:242`) and `BearerTail.placeholderEnd` (`BearerTail.swift:86-91`). This is a separate decision because `RuleFile` has always allowed `-`.

4. **If macOS per-suite gating is wanted for this suite, add `scripts/test-floors/redact-portable/RuleNameTests`.** Today the floor is only in `scripts/test-floors/redaction/RuleNameTests` (content `5`), which `scripts/check-redaction-tests.sh` reads in the windows-core job (`.github/workflows/ci.yml:216`). The macOS test-core job runs the suite through plain `swift test` (`.github/workflows/ci.yml:63`) but has no per-suite floor for it. The commit message's "floor 4" is stale against the file's `5`.

5. **Note the existing test rename.** `Tests/CheapshotPortableTests/MarkupDecodeTests.swift:694` builds `"MY.RULE"` and now gets `"MY_RULE"`; the test still passes because it does not assert the key. A comment there would stop a future reader from assuming the name is preserved.

## Verdict

sound with follow-ups.

No correctness risk can mask or redact less than main or fail open: the name is not consulted when spans are chosen (`Redactor.swift:512-545`), and the token is always a non-empty plain token (`Rule.swift:63-64`, `Redactor.swift:324`). The file path is unchanged (`RuleFile.swift:183-185`). The follow-ups are about caller-visible naming and report-key behaviour (risks 1, 2, 5), a benign classification edge (risk 3), a pre-existing `-` inconsistency (risk 4), and test coverage for the JSON path (gap 4).
