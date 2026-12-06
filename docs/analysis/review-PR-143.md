# Advisory review: PR #143, a Bearer token with / or + is redacted whole (CHE-250)

Reviewed commit: `2f201d0069030d0b00f302d4198c14bf8fbcbf44`, "Redact a Bearer token with / or + whole (CHE-250) (#143)", 2026-12-04. It is an ancestor of the current tree, origin/main `6f0ac742`. Advisory only; it ships nothing. Every file:line below is at `2f201d00` unless marked "current tree". The builder's review was a static read. The builder reports two filtered test runs at the current tree, `CheapshotPortableTests.GoldenTests/testGoldenCases` (69 cases, pass) and `CheapshotPortableTests.RedactorTests/testLongBearerRunDoesNotStopLaterBearer` (pass); not rerun in the review. The morning review ran `Redactor().redact` from scratch builds of `Sources/CheapshotPortable` at `2f201d00~1`, `2f201d00` and `6f0ac742` on a seeded differential of 9,000 synthetic `Bearer <body><separator><tail>` lines; risks 1 and 2 below rest on that run.

## Summary

PR #143 changes eight files. `Sources/CheapshotPortable/Redaction/Rule.swift:241` replaces the BEARER token class with RFC 6750's b64token (`[A-Za-z0-9._~+/\-]{15}` then `[A-Za-z0-9._~+/\-]+={0,64}`); the comment at `Rule.swift:236-240` records the CHE-250 and stack reasons. The commit adds golden case 69 (`Tests/CheapshotPortableTests/Golden/cases/69-bearer-base64.txt:1-12`, expected `Tests/CheapshotPortableTests/Golden/expected/69-bearer-base64.txt:1-12`), raises the golden floor to 69 (`Tests/CheapshotPortableTests/GoldenTests.swift:26`), adds a long-run regression test (`Tests/CheapshotPortableTests/RedactorTests.swift:687-703`), raises the RedactorTests floor to 33 (`scripts/test-floors/redaction/RedactorTests:1`) and makes the floor check read that number instead of hard-coding it (`scripts/test-check-test-floors.sh:59`), and writes one CHANGELOG entry (`CHANGELOG.md:26`).

For the Bearer run itself the change is strictly wider than main: main's class was `[A-Za-z0-9._\-]` with `{16,}` (`Rule.swift:231` at `2f201d00~1`), the new class is a superset, and the `={0,64}` padding is new, so every span main's BEARER redacted is still redacted by BEARER. No existing golden expected output changed. The rule is case-insensitive by the `Rule` default (`Rule.swift:44`), and `[ \t]+` keeps it on one line, so the `--json` line count cannot move. The whole redactor's output can still shrink, because the new BEARER now ends on `=` padding that TOKEN used to start from: a token with `=` in the middle shows its tail on the current tree where main hid it (risk 2, confirmed by the differential).

## Correctness risks

1. **A silent ICU match failure is still unguarded for every other counted loop.** `hits(of:)` calls `matches(in:)` with no failure signal (`Sources/CheapshotPortable/Redaction/Redactor.swift:488`, `:500`), and `RedactionReport` carries only counts (`Redactor.swift:3-7`); `compileFailures` covers compile time only (`Redactor.swift:13`). This commit fixes BEARER's `{16,}` and its unbounded `=*`, but `BASIC_AUTH` still runs `{6,}` (`Rule.swift:244`), `TOKEN` runs `{20,}` (`Rule.swift:351`) and `JWT` runs `{8,}` three times (`Rule.swift:219`), so a long run of Basic characters or of TOKEN characters elsewhere in a document can still silence those rules for the rest of it, with nothing in the report to say so. Observed on the current tree (TOKEN is `{20,}` at current tree `Rule.swift:439`): a 480,000-character TOKEN-class line before `x <24-character mixed-case token>` leaves that token in the clear, though it is `[TOKEN]` on its own, and a 400,000-character `Basic` run is not redacted itself. Severity: medium; pre-existing, not introduced here. The `{n}` then `+` precedent is already in the tree (`Rule.swift:103-105`).

2. **The swallowed padding costs a later TOKEN hit, and the tail of a token with `=` inside it shows.** On main, a Bearer match stopped before `=`, so at TOKEN's turn the text was `[BEARER]=<tail>`; TOKEN's lookbehind `(?<![A-Za-z0-9_\-+/=.])` passes at the `=` because the preceding `]` is outside the class, and `{20,}` counts the `=` (`Rule.swift:351`). Now the `=` run is inside `[BEARER]` (`Rule.swift:241`) and BEARER ends there, so TOKEN must start after it. Two shapes, both confirmed on the current tree against main (`2f201d00~1`) with the differential above:
   - `Bearer <16+ token characters>=<tail>`, where the tail is under 20 characters but reached `{20,}` with the `=` run: main printed `[BEARER][TOKEN]`, the current tree prints `[BEARER]<tail>` (for example a 19-character tail after one `=`, or an 18-character tail after `===`).
   - `Bearer <16+ token characters>=/<tail>`, a tail of any length: TOKEN's candidate now starts with `/`, which `Validators.looksLikeSecret` refuses as an absolute path (`Validators.swift:367`; current tree `:498`), so a 40-character random tail stays visible. Main's candidate started at `=` and was accepted.
   About 9% of the differential's lines with an `=` after the body (466 of 5,389 over three seeds) showed text main hid; none of the 3,611 lines without one did. A bare `Bearer` line is affected; an `Authorization: Bearer` header is not, because an earlier rule takes the whole header value. The RFC 6750 reading is that `=` ends the token, but OCR and pasted tokens put `=` mid-run, and this redactor's contract is never to hide less than main. Severity: medium; a regression of this PR, still present on the current tree.

3. **The 16-character minimum is on the body, not the token.** `Rule.swift:241` needs 15 class characters plus one more before the `=` padding, so a valid 16-character padded token (`<15 body characters>=`) is not matched at all and its padding is not consumed. Main's `{16,}` had the same minimum, so this is not a regression; it is a gap the CHE-250 goal leaves open. Severity: low.

4. **The accepted-cost list in the CHANGELOG is missing a bare filename.** `CHANGELOG.md:26` names paths, a word run with a `/` and a table rule, but a plain filename of 16 or more token characters (`Bearer requirements.txt`, `Bearer docker-compose.yml`) is redacted too, by the same general rule. Safe, prose only. Severity: low.

5. **Padding past 64 `=` stays visible.** `CHANGELOG.md:26` documents it, and `=` carries no secret, so the output is still safe; the redacted span is just not always the whole token. Severity: none, but see test gap 2.

## Test gaps

1. **No test pins the 15/16 boundary.** The golden prose cases are 5 and 6 characters (`Tests/CheapshotPortableTests/Golden/cases/69-bearer-base64.txt:4-5`), and no case is a run of exactly 15 or exactly 16. The `{15}` then `+` rewrite at `Rule.swift:241` is guarded only by golden 69's longer tokens, so a future `{14}` or `{16}` would pass the suite.

2. **No test pins the 64-`=` bound.** The long-run test uses 400,000 and 2,000,000 `=` (`Tests/CheapshotPortableTests/RedactorTests.swift:691-703`), so it exercises the bound, but it asserts only the later token, never that the first 64 `=` were consumed and the rest left.

3. **The long-run test never asserts that the long run itself is redacted.** `Tests/CheapshotPortableTests/RedactorTests.swift:687-703` checks only `hasSuffix("\nAuthorization: [BEARER]")`; a change that stopped matching the long run but kept the later token would pass.

4. **The one-line pin does not include Bearer.** `testNewRulesStayOnOneLine` covers `password=`, `+44` and `Basic` across a newline (`Tests/CheapshotPortableTests/RedactorTests.swift:99-104`) but not `Bearer`, so the `[ \t]+` choice at `Rule.swift:241` is unpinned for this rule.

5. **The `=`-split shapes in risk 2 are unpinned.** No test runs `Bearer <token>=<tail>` or `Bearer <token>=/<tail>` against `Rule.swift:241` and states what happens to the tail, so the narrowing is invisible to the suite (still true on the current tree: no golden case or `RedactorTests` line has `=` before more token characters).

6. **No differential run against main's BEARER pattern.** The repo keeps frozen-main differentials for Cookie (`Tests/CheapshotPortableTests/Frozen/CookieChainMain*.swift`) and MarkupDecode, but the widening-only claim for BEARER rests on reasoning. A small differential fuzz would prove it and would have surfaced risk 2.

7. **The silent-failure path is pinned for BEARER only.** `Tests/CheapshotPortableTests/RedactorTests.swift:687-703` covers BEARER; `BASIC_AUTH` (`Rule.swift:244`), `TOKEN` (`Rule.swift:351`) and `JWT` (`Rule.swift:219`) have no long-run test (risk 1).

8. **No test pins the prose cost for a 16+ letter word.** `Tests/CheapshotPortableTests/Golden/cases/69-bearer-base64.txt:4-5` pins `Bearer token` and `Bearer and/or`, but not `Bearer characteristically`, the shape the CHANGELOG's general sentence covers.

## Follow-ups

1. Apply the `{n}` then `+` form, or a shared helper, to `BASIC_AUTH` (`Rule.swift:244`), `TOKEN` (`Rule.swift:351`), `JWT` (`Rule.swift:219`) and the other `{n,}` runs in `Rule.swift`, and add one long-run test per class.
2. Add the 15/16 boundary test and the 64/65 `=` test, both against `Rule.swift:241`.
3. Add `Bearer\n<token>` to `testNewRulesStayOnOneLine` (`Tests/CheapshotPortableTests/RedactorTests.swift:99-104`).
4. Fix risk 2 (its own card), with red tests for both shapes first. Two directions tried in scratch builds of the current tree, neither run against the suite: (a) taking the padding only when no token character follows it (`(?:={1,64}(?![A-Za-z0-9._~+/\-]))?`) is not enough: ICU backtracks into the `=` run, a 16th body character can still split a TOKEN run, and it breaks golden 69 line 3; (b) letting `=` join the open-ended run (`[A-Za-z0-9._~+/\-]{15}[A-Za-z0-9._~+/=\-]+` at `Rule.swift:241`, current tree `:292`, still a single-set `+` loop) closes every differential loss but also takes a `.` after the padding (golden 69 line 3, `==.`), so that expected output would change. The fix card should pick the shape on purpose and keep the long-run test green.
5. Fix the commit message's repeated "Golden case 68" to 69; the case added is 69, and case 68 is `68-placeholder-head-quoted-tail.txt` at this commit. Nit.
6. Add a bare-filename example (`Bearer requirements.txt`) to the accepted-cost sentence in `CHANGELOG.md:26`.
7. Consider a `RedactionReport` field that records a rule whose `matches(in:)` returned nothing, so a silent ICU failure surfaces instead of being inferred from the missing counts (`Sources/CheapshotPortable/Redaction/Redactor.swift:3-7`).
8. Add a BEARER differential against main, alongside the Cookie and Markup ones.

## Verdict

needs a fix

The Bearer run itself is strictly wider than main and the existing golden expected outputs are unchanged (the builder reports the long-run test and the golden suite green at the current tree; not rerun in the review). But the whole redactor hides less than main on `Bearer <token>=<tail>` and `Bearer <token>=/<tail>` (risk 2): confirmed on the current tree `6f0ac742` against `2f201d00~1`, where main hid the tail. That is a concrete regression of this PR and wants the fix in follow-up 4. The unguarded silent-failure class in other rules (risk 1) is pre-existing, not introduced here.
