# Advisory review: PR #125, pins for mask parsing, chapter midpoints and usage text (CHE-162..164)

Reviewed commit: `d46b4c8c6eb676d1c66f7115d2d7b34846c9039e`, "tests: pin mask parsing, chapter midpoints and usage text (CHE-162..164) (#125)", 2026-12-03 04:26 -0500.
Scope: advisory only. This is not a pre-push-review and it ships nothing. The commit adds three test files and changes nothing under `Sources/` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift`, `OptionsMaskParseTests.swift`, `UsageTextTests.swift`, 267 insertions). Because no source file changes, it cannot redact or paint less than main.
Line numbers: `Sources/CheapshotCLI/Options.swift` and the three test files are unchanged between `d46b4c8` and the current tree (origin/main `e6b98f94`), so the citations hold at both. `Sources/CheapshotCLI/Output.swift` gained four lines after this commit (the three-line `cheapshot warm` block in `3544e93`, #123, and the `-h, --help` line in `b6960e0`, #138); current-tree lines there are given below and the pins do not depend on those additions.
Evidence: the builder reports a filtered green run of the three classes (`ChapterMidpointsTests` 10 tests, `OptionsMaskParseTests` 8, `UsageTextTests` 4); its log does not show the run. The CLI results quoted in risks 5 and 6 and test gap 5 were measured in the morning review with a debug build of `e6b98f94`.

## Summary

The commit pins `Options.parseMask` (`Sources/CheapshotCLI/Options.swift:124-172`), `Options.chapterMidpoints` (`Options.swift:98-117`) and `Output.usage()` (`Sources/CheapshotCLI/Output.swift:11-102`). The assertions are exact: whole `UsageError` messages through `UsageError` equality, whole `Command` values through `Options` equality, and exact `TimeInterval` arrays. That is the right shape for a pin, and it does catch the regressions the comments name, including the strict `>` duration comparison (`ChapterMidpointsTests.swift:79-83` against `Options.swift:110`) and the whole-token matcher that stops `--clipboard-out` standing in for `--clipboard` (`UsageTextTests.swift:50-58`).

The coverage is strongest on the negative and fallback edges and weakest on the positive side of each boundary. The duration tests pin equality, shorter and unparsable, but never a duration a fraction above the last start. The mask tests pin the floor rejection at 0.1, but never acceptance at exactly 0.3 or 1.0. Chapter order, duplicate starts and boolean `t` are all unpinned. None of these gaps hides a current defect; they are places where a future change would slip through green.

## Correctness risks

1. **The duration boundary is pinned on one side only.** `Options.swift:110` replaces the 60 s fallback when `parsed > starts.last!`. `ChapterMidpointsTests.swift:79-83` proves that equality keeps the fallback, so a `>` to `>=` change fails. Nothing pins the positive side: a change to `parsed > starts.last! + 0.5`, or to a different fallback window, still passes `ChapterMidpointsTests.swift:99-103` (3600 vs 1800) and `ChapterMidpointsTests.swift:105-109` (60 vs 10.5). A fractional duration such as `0:30.5` against a last start of 30 is never exercised.

2. **Chapter order is trusted and only ordered input is tested.** `chapterMidpoints` reads `starts` in file order (`Options.swift:106`) and computes each midpoint against the next entry as written (`Options.swift:113-116`). Every fixture is ascending (`ChapterMidpointsTests.swift:62-67`, `70-76`, `99-103`). A future sort would pass all of them, and an out-of-order `meta.json` would still produce non-monotonic midpoints with no pin to say whether that is intended. A negative `t` is also untested; with two negative starts the first midpoint is negative, which is a legal `TimeInterval` that the runner may not expect.

3. **The boolean `t` quirk is documented but not pinned.** `Options.swift:106` accepts any `NSNumber`, and JSON booleans bridge to `NSNumber`, so `{"t": true}` becomes a start at 1.0. `ChapterMidpointsTests.swift:91-92` says so but deliberately leaves it unpinned, so a future change that rejects booleans passes every test.

4. **The mask confidence floor boundary is unpinned.** `Options.swift:155-157` accepts exactly 0.3 (`n >= Options(command: .help).minConfidence`) and `Options.swift:150-152` accepts exactly 1.0. The tests use only 0.5 as an accepted value and 0.1 as a rejected one (`OptionsMaskParseTests.swift:30-42`, `67-72`). A `>=` to `>` change would reject 0.3 and stay green.

5. **A negative `--min-conf` never reaches the message the test pins.** `value()` in `parseMask` refuses any token starting with `-` (`Options.swift:130`), so `mask --min-conf -0.1 a.png` reports `mask: --min-conf needs a value`, not `mask: --min-conf must be between 0 and 1: -0.1`. The bounds message pinned at `OptionsMaskParseTests.swift:70-71` is reachable only for a value that does not start with `-` and is non-numeric, non-finite or above 1: `abc`, `nan` and `1.5` all print it, `-0.1` does not (measured). Exit status is 2 either way, so this is a message contract issue, not a redaction change.

6. **Mask's `--out` bidi refusal rests on an unpinned library detail.** `parseMask` refuses `CharacterSet.controlCharacters` (`Options.swift:141`), which is Unicode categories Cc and Cf, so it already refuses bidi overrides and isolates (U+202E, U+2066) and tag characters as well as C0 controls; it is broader than `redact`'s `--out-dir` guard (`OutputNaming.containsRefusedCharacter`, `Options.swift:510-515`), since it also refuses U+200D and U+FEFF, which `redact` accepts on purpose (CHE-138). Measured: `mask --out` with U+202E or U+200D in the path prints `mask: --out must not contain control characters`, exit 2. The test pins only U+0007 (`OptionsMaskParseTests.swift:74-77`), so swapping the guard for a C0-only or Cc-only check would let a bidi override into a printed mask path with every test green.

7. **`testEveryListedFlagIsKnownToTheParser` proves naming, not acceptance.** It treats any error that is not `unknown option <flag>` as success (`UsageTextTests.swift:35-44`), so a flag that exists but is refused for another reason passes. The doc comment is honest about this; the risk is only that a reader over-trusts the name.

8. **The forward list omits flags the reverse test covers.** `required` (`UsageTextTests.swift:13-20`) has no `-h`, `--help`, `--via` or `--no-text-files`. The class comment says such a flag is not caught (`UsageTextTests.swift:8-11`), which was true at the commit. `UsageReverseDriftTests.swift:44-51`, which landed after this commit in `b6960e0`, now reads every parser flag out of `Options.swift` and closes that hole, so the comment is stale at the current tree rather than wrong at the commit.

## Test gaps

1. **A duration a fraction above the last start.** No fixture uses `duration_string` just past `starts.last`; `Options.swift:110` and `ChapterMidpointsTests.swift:79-83` cover only equal, shorter, unparsable and far longer.

2. **Out-of-order and duplicate chapter starts.** `Options.swift:106,113-116`; every fixture at `ChapterMidpointsTests.swift:62-67` is ascending and distinct.

3. **A negative or zero `t`.** `Options.swift:106` performs no validation; `ChapterMidpointsTests.swift:62-67` uses 0 and 30 only.

4. **A boolean `t`.** `Options.swift:106`; the quirk is named at `ChapterMidpointsTests.swift:91-92` but not asserted.

5. **`--chapters` without `--video`.** `Options.swift:367` throws `--frames-at needs --video` for that case (measured: `cheapshot --chapters meta.json` prints it, exit 2), and no test reaches it; `ChapterMidpointsTests.swift:62-67` always supplies `--video`.

6. **`--min-conf` at exactly 0.3 and exactly 1.0.** `Options.swift:150-157`; `OptionsMaskParseTests.swift:67-72` uses 0.1, 0.5 and `abc` only.

7. **A negative `--min-conf` through `parseMask`.** `Options.swift:130` turns it into `needs a value` before the bounds check; `OptionsMaskParseTests.swift:67-72` never passes a negative number.

8. **`--out` edge values.** An empty string, a path that is exactly `.png` (a hidden file, whose `pathExtension` is empty), and a value starting with `-` are all unpinned; `Options.swift:130,166` and `OptionsMaskParseTests.swift:50-61`.

9. **Duplicate `--out` or `--rules`.** `parseMask` keeps the last value (`Options.swift:138-146`), unlike `parseRedact`, which refuses two different values (`Options.swift:517-519`, `536-538`). No mask test gives either flag twice (`OptionsMaskParseTests.swift:30-42`).

10. **A bare `-` positional.** `Options.swift:160` treats it as an unknown option because it has a `-` prefix, so `mask -` cannot mean stdin; `OptionsMaskParseTests.swift:30-42` covers only `--` and `-odd.png`.

11. **Bidi or tag characters in `--out`.** `Options.swift:141` refuses them today (Cf is in `CharacterSet.controlCharacters`), but `OptionsMaskParseTests.swift:74-77` pins only U+0007, so that refusal is untested.

12. **The `warm` subcommand in the usage text.** `required` (`UsageTextTests.swift:13-20`) pins `allow` and `mask` but not `warm`. The `cheapshot warm` block exists only after this commit (`Sources/CheapshotCLI/Output.swift:46-48`), so this gap is at the current tree, not at `d46b4c8`.

## Follow-ups

1. Add a positive-side duration fixture, for example `{"chapters": [{"t": 0}, {"t": 30}], "duration_string": "0:30.5"}` expecting `[15, 30.25]`, next to `ChapterMidpointsTests.swift:79-83`. That pins the strict comparison from both sides.
2. Decide whether out-of-order chapters should be sorted or refused, then pin the decision with an out-of-order fixture against `Options.swift:113-116`.
3. Pin `--min-conf` 0.3 as accepted and 1.0 as accepted (`OptionsMaskParseTests.swift:67-72`), and either make `parseMask` report the bounds message for a negative value or pin the current `needs a value` result (`Options.swift:130`).
4. Pin a bidi override (U+202E) and a tag character in `mask --out` next to `OptionsMaskParseTests.swift:74-77`, so the refusal `Options.swift:141` gives today cannot be narrowed silently.
5. Pin `--chapters` without `--video` and, if the message should name `--chapters`, change `Options.swift:367` and the pin together.
6. Refresh the `UsageTextTests` comment (`UsageTextTests.swift:8-11`) to name `UsageReverseDriftTests.swift:44-51` as the reverse check, and add `warm` to `required` if the forward list is meant to cover every subcommand.
7. Optional: make `parseMask` refuse two different `--out` or `--rules` values as `parseRedact` does, or pin last-wins (`Options.swift:138-146`).

## Verdict

sound with follow-ups
