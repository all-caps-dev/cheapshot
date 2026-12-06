# Advisory review: PR #203, cookie and Bearer redaction leaks (CHE-472, CHE-473, CHE-474, CHE-475)

Reviewed commit: `55092af1e1f0c23e2262b5ea60a663bd54e8c7a7`, "Redaction leaks: cookie and Bearer fixes (CHE-472, CHE-473, CHE-474, CHE-475) (#203)", 2026-12-05.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the squash commit `55092af1`, its parent `4de2e49f`, and the current tree. Line numbers below are at `55092af1`. On the current tree the CHANGELOG entry cited is line 27 (line 25 at `55092af1`), and the source and test files have later commits, so their line numbers differ there.
Test evidence: `swift build` passed. Filtered runs on the current tree (`6f0ac742`, which includes later commits): `CookieChainTests` 55 tests, 0 failures; `RedactorTests` 38 tests, 0 failures; `GoldenTests` 4 tests, 0 failures; `CookieChainDifferentialTests` 5 tests, 0 failures, with 0 losses in every arm (40,000 strings for the two JSON arms, 60,000 for the three cookie arms), including the `b86e4e0` oracle. The differential run is on the current tree, not `55092af1` alone.

## Summary

PR #203 closes four leaks: a `$`-led cookie attached to curl's `-b` (CHE-472, `CookieChain.swift:964-970`), a Cookie value that opens with an escaped quote (CHE-473, new `escapedQuoteRanges` at `CookieChain.swift:1041-1062`), JSON cookie values with looser openings (CHE-474, a third `jsonPass` at `CookieChain.swift:466-469` and the loose opener at `:542-577`), and a Bearer token whose tail follows a placeholder (CHE-475, new `BearerTail.swift` and a `Rule(name: "BEARER", ...)` at `Rule.swift:240-241`). The squash also carries review fixes: a linear Bearer scanner, a looser Bearer word boundary, a count take-back for swallowed placeholders (`Redactor.swift:304-314`), and prose guards on the new Bearer rule.

The design is additive by construction. The CookieChain changes union a new reading into the existing readings (`CookieChain.swift:441`, `:456`, `:466-469`), and `union` only merges (`CookieChain.swift:400-410`). The Bearer change adds a rule before the plain BEARER rule (`Rule.swift:240-241` then `:255`); the absorbing rule's span starts at the same `Bearer` and ends at or past the plain rule's span (`BearerTail.swift:37-64`), and the plain rule still runs on the text the absorbing rule leaves. So no path can mask less than the parent. The differential suite on the current tree agrees: 0 losses against every frozen main copy, including `b86e4e0`.

No fail-open path was found. A Bearer run the new scanner declines is still read by the plain BEARER rule (`Rule.swift:255`), and a Cookie reading that declines adds nothing rather than replacing a range. The one force-unwrap, `typed!` at `Redactor.swift:117`, is reached only when `plainHits` is non-empty, and `typed` is set on the line above (`Redactor.swift:116`).

The tests pin the four named shapes (`CookieChainTests.swift:818`, `:829`, `:1159`, `RedactorTests.swift:94`) and the long-run and many-placeholder stress cases (`RedactorTests.swift:731`). No CHANGELOG entry was added, and `CHANGELOG.md:25` still says a single-quoted JSON value is not read, which CHE-474 now reads (`CookieChainTests.swift:1159`).

## Correctness risks

1. **No reduction found, and it is structural.** The CookieChain additions are unions (`CookieChain.swift:441`, `:456`, `:466-469`), so every range the parent produced is still produced; `union` merges and never drops (`CookieChain.swift:400-410`). The CHE-472 block leaves the non-`$` path exactly as it was: with `q == p + 1`, the checks at `CookieChain.swift:966` are the old `u[p+1]` checks and `opensWithPair(q, dash: true)` at `:967` (`:826-837`). The Bearer absorbing rule (`Rule.swift:240-241`) replaces a span from `Bearer` through the b64 run and padding (`BearerTail.swift:37-64`), which covers the plain rule's span (`Rule.swift:255`), and the plain rule still runs after. This is the answer to "can it mask less than before": no.

2. **CHE-473 under-masks a value with a space, and masks nothing when the space is first.** `escapedQuoteRanges` stops the value at the first WS (`CookieChain.swift:1056`, with `isValueUnit` excluding WS at `:320`). `Cookie: uid=\"<v> more\"` masks `<v>` and leaves ` more\"`; `Cookie: uid=\" <v>\"` starts the value at the space, so `b == a` and no range is added (`CookieChain.swift:1055-1057`), and rule 13 reads the value as `\` alone. This is the same WS class rule 13 has, but it is not pinned by `CookieChainTests.swift:829-838`, whose values have no spaces.

3. **CHE-474 does not read a pair glued to a single quote.** The loose boundary adds only `dq` (`CookieChain.swift:490`), so `Cookie: a='b'p={"sid":"<v>"}` is not a boundary for the JSON pass, and rule 13 refuses the value `'b'p={`; `<v>` shows. The test covers `a="b"p=...` (`CookieChainTests.swift:1163`) but not the single-quote form.

4. **CHE-472's quoted `$`-led value with a space still shows its tail.** The cue is a `bareWord` region that ends at the first WS (`CookieChain.swift:964-970`, `:1070-1072`), so `curl -b$sid="<v>; t=<v2>"` masks `<v>` and leaves `<v2>`. This is the documented gap for the spaced and `-bsid=` forms (`CHANGELOG.md:29`), unchanged for the new `$` form; `CookieChainTests.swift:818-827` pins only `-b$sid=<v>` and the no-space `;t=` tail.

5. **The absorbing BEARER rule recognizes only uppercase `[NAME]` placeholders.** `placeholderEnd` requires an uppercase first unit and uppercase, digit or `_` after it (`BearerTail.swift:86-91`). A custom rule named with a lowercase letter (`Rule(name: "my-token")`, `Rule.swift:47`) places `[my-token]`, which the scanner does not count as a placeholder, so a Bearer tail glued to it stays as on main: the plain rule stops at `[` (`Rule.swift:255`). Not a regression, but the widening does not cover custom rule names.

6. **The count can stay one high, and never goes low.** `takeBackPlaceholders` spends the input's typed `[NAME]`s first (`Redactor.swift:304-314`), so a typed `[GITHUB_PAT]` elsewhere can absorb a take-back that belongs to a swallowed real placeholder, leaving `report.counts` one high. The code comment says so (`Redactor.swift:298-303`). This is a report-accuracy cost, not a redaction cost.

## Test gaps

1. **CHE-473: no test for a space inside or right after the escaped-quote opener.** `CookieChainTests.swift:829-838` uses `<v>` and `<v2>` with no spaces; neither `uid=\"<v> more\"` nor `uid=\" <v>\"` (risk 2) is pinned.

2. **CHE-474: no test for a single-quote glue or a single-quote JSON with a space after its opener.** `CookieChainTests.swift:1159-1168` covers `prefs=" {...}"` (`:1162`) and `a="b"p=...` (`:1163`), but not `a='b'p=...` (risk 3) or `prefs=' {...}'`, which the code reads (`CookieChain.swift:571-572`).

3. **CHE-472: no test for a quoted `$`-led value with a space.** `CookieChainTests.swift:818-827` covers `-b$sid=<v>`, `-sSLb$sid=<v>;t=<v2>`, the spaced form, `$'...'`, `$COOKIES` and `${JAR}`, but not `-b$sid="<v>; t=<v2>"` (risk 4).

4. **BEARER: no test for a custom lowercase rule name or the 64-unit name limit.** `RedactorTests.swift:94-129` uses built-in rule names only, and the uppercase shape and length cap at `BearerTail.swift:86-91` are unpinned (risk 5).

5. **The differential seeds do not include the new shapes.** At `55092af1`, `missedFrags` has `-bsid=` and `-sSLbsid=` but no `-b$sid=` (`CookieChainDifferentialTests.swift:177-182`), and the JSON `openings` have no `prefs='` and no `prefs=" ` (`CookieChainDifferentialTests.swift:234`). The fuzz proves no reduction, but it does not seed the new CHE-472 and CHE-474 shapes directly.

6. **No CHANGELOG entry for CHE-472 to CHE-475, and the single-quote line is stale.** `CHANGELOG.md:25` says "a single-quoted value (`prefs='{"sid":"<v>"}'`) is not read"; CHE-474 now reads it (`CookieChainTests.swift:1161`).

## Follow-ups

1. Add the tests in "Test gaps" 1 to 5; they are cheap and turn the known limits into pinned behavior.
2. Update `CHANGELOG.md` for CHE-472 to CHE-475 and correct the single-quote clause at `CHANGELOG.md:25`.
3. Decide the CHE-473 space behavior: skipping inline WS before the value, as the JSON loose pass does (`CookieChain.swift:560-564`), would read `uid=\" <v>\"` and mask the head of `uid=\"<v> more\"`; either way, add a test.
4. Consider adding `sq` to the loose boundary at `CookieChain.swift:490`, so `a='b'p={...}` is read.
5. Either widen the BEARER placeholder shape or document that only uppercase rule names are absorbed (`BearerTail.swift:86-91`).
6. Advance or extend the differential seeds for CHE-472 and CHE-474 (`CookieChainDifferentialTests.swift:177-182`, `:234`).

## Verdict

sound with follow-ups.

The four fixes do what the commit says, every path is additive, and the current tree's differential suite finds no loss against the frozen main copies. The follow-ups are tests for the WS and single-quote limits, a CHANGELOG entry, and two small shape decisions (the escaped-quote leading space and the uppercase-only placeholder).
