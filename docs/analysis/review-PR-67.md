# Review: PR #67, the Cookie chain reads past malformed segments (CHE-132)

Advisory review of merged squash commit `d9ac040d` (PR #67). Nothing ships from this document.
Line numbers are from the tree at `d9ac040d` unless marked otherwise; "current tree" and "on
main" mean origin/main `566127e3`. The Cookie code has moved on since (PRs #72, #79, #80, #81,
#112, #135, #169, #170), so a line here can point at code that has since been extended; the
finding is about the commit under review. Behaviour marked "measured" was run through
`cheapshot --json --text` built from `e6b98f94` in the morning review, so it shows main as of that commit (the Cookie
code is unchanged at `566127e3`), not `d9ac040d`; everything else is read from the code.

## Summary

The commit keeps the Cookie rule's `\G`-chained regex as the rule's own pass and adds
`CookieChain`, a hand-written linear scanner whose ranges are registered as `Rule.lateMatcher`
and replaced only after every other rule has run (`Rule.swift:220-223`,
`Sources/CheapshotPortable/Redaction/CookieChain.swift:114-115`,
`Sources/CheapshotPortable/Redaction/Redactor.swift:94-107`). The scanner reads past the segment
shapes that end the chained regex: a segment with no `=`, `;;`, a JSON value, a value with a
space (`CookieChain.swift:7-11`), and an unclosed quote (rule 4, `CookieChain.swift:44-47`;
tests at `CookieChainTests.swift:26-60`).

Which malformed segments still stop the chain:

1. A refused head with no `;` before the next cue or the line end. Rule 8's resync looks only for
   `;` (`CookieChain.swift:286-299`), and a refused unquoted head goes straight there
   (`CookieChain.swift:409-411`). `Cookie: theme=dark sid=<value>` is the documented example:
   `dark` fails `Validators.secretValue` (under six characters, `Validators.swift:148-150`), there
   is no `;`, and the later pair is never read (`CHANGELOG.md:29`). Main left the same value in
   the clear, so this was a remaining gap, not a regression. It has since been closed: PR #80
   (`85b3121a`, rule 13, loose pairs) reads `a=b sid=<v>` with a dropped `;`, pinned at
   `CookieChainTests.swift:463` in the current tree; measured on main,
   `Cookie: theme=dark sid=<v>` prints `Cookie: theme=dark sid=[SECRET]`.
2. A line end. Resync stops at LF or CR and the chain never crosses a line
   (`CookieChain.swift:286-299`, rule 11 at `CookieChain.swift:80-81`; test at
   `CookieChainTests.swift:143-147`). A lone CR counts too (`CookieChain.swift:131`): measured on
   main, `Cookie: a=b;` then CR then `sid=<v>` keeps the value, by design.
3. The header's own closing quote when the header quote Q is `"`. Rule 6d ends the chain there
   (`CookieChain.swift:391-397`; test at `CookieChainTests.swift:50-52`). This is parity with
   main, pinned deliberately.
4. A cue whose pair is not read (no `=` before the next cue) and has no `;` before that cue:
   the chain ends and the next cue starts its own (`CookieChain.swift:67-69`, `301-305`). That
   is how `Cookie: foo-Cookie: sid=<value>` is read (`CookieChainTests.swift:91`).
5. Inside cut mode (a refused value holding a cue), a head stops at the next cue and the chain
   resumes there (`CookieChain.swift:361-371`). This does not stop the chain: pairs between two
   cues inside the refused value are still read, through 6b (`CookieChain.swift:379-385`). Measured
   on main, `Cookie: next="https://x/?Cookie:a=b;sid=<v>;c=<v2>&Cookie:z=1"; b=c` redacts both
   `sid` and `c`. It only cuts a head short at a cue, and the regex pass still covers what it
   took (rule 12's case, `CookieChain.swift:82-91`), so it cannot hide less than main.

Can late hits ever hide less than before: no, by construction, for the builtin pipeline. The
rule's plain pass is the identical old pattern (the old `cookieValue` string moved unchanged into
`CookieChain.valuePattern`, `CookieChain.swift:107`, and `referencePattern` reuses it,
`CookieChain.swift:114-115`), run at the same position with the same validator
(`Redactor.swift:74-108`), so every span main replaced is still replaced. The scanner's extra
ranges are recorded in `FenceTrack.pending` and applied at the very end (`Redactor.swift:94-107`,
`143`), after every later rule has read the text. `FenceTrack.apply` merges overlapping spans,
folds any token it covers whole, and never emits a partial token (`Redactor.swift:227-277`), so a
late hit can only turn more text into a token. The measured cost is labels and counts, not
visibility; the CHANGELOG names the cost as "labels only" (`CHANGELOG.md:29`), and the counts
follow the labels (risk 2). The argument has two unproven edges, both below: the interaction
with custom rules, and report counts when a token is folded.

## Correctness risks

- **The late-hit track is shared with custom fence-free rules, and the mix is untested.**
  `FenceTrack` is created for custom fence-free hits (`Redactor.swift:72-93`) and for Cookie late
  hits (`Redactor.swift:98-107`); `shift` widens a pending span around a token it overlaps and
  `apply` folds that token whole (`Redactor.swift:210-220`, `240-252`). The committed differential
  test strips `lateMatcher` from the builtins and uses no custom rules
  (`CookieChainTests.swift:251-256`), so no test has both kinds of pending entry at once. The
  code path is reasonable but unproven. Risk: low to medium.
- **Report counts understate when a late span folds a later rule's token.**
  `apply` takes back the folded token's count and adds one for its own span
  (`Redactor.swift:262-268`). For `Cookie: retry=<accepted value> after <card number>` the tail
  reaches the line end (`CookieChain.swift:413-426`), CARD fires first and places `[CARD]`
  (`Rule.swift:271`), then the Cookie span folds it: the text hides the digits under `[SECRET]`,
  but the report shows `SECRET 1` and no CARD. Measured on main: `Cookie: retry=<v> after
  <card>` prints `Cookie: retry=[SECRET]` with redactions `{"SECRET": 1}`. The counts match the
  tokens in the text, and the CHANGELOG documents the label cost (`CHANGELOG.md:29`: "a card
  number after `card=` is `[SECRET]`, not `[CARD]`"), but it does not say the count moves with
  the label, so a caller that reads `--json` counts for card numbers sees none. No test asserts
  counts on this path (`CookieChainTests.swift:279-294` and `RedactionGapTests.swift:56-64`
  compare text only). Risk: low, documented for labels, undocumented for counts.
- **`scannerRanges` alone is not a superset of the old regex, by design.**
  Rule 12 documents the case (a cut stretch reached through rule 8) and the floor in
  `ranges(in:)` covers it (`CookieChain.swift:82-91`, `200-233`). The redactor does not use the
  floor; it relies on the regex plain pass being exactly main (`Redactor.swift:94-98`). That
  holds today, but the safety of the late path depends on keeping that plain pass unchanged.
  Dropping the regex pass would leave rule 12's case in the clear; making the Cookie rule's own
  pass the scanner (even `CookieChain.ranges(in:)`, which has the floor) would place its hits
  early, where a tail can take a later rule's cue word. Each is already caught for its pinned
  shape: the floor case through the whole redactor (`CookieChainTests.swift:92-99`; measured on
  main, still `[SECRET]`) and the BANK_ACCT cue-word cases (`CookieChainTests.swift:74-77`). The
  dependency is pinned by those examples, not in general. Risk: low.
- **A caller-supplied `lateMatcher` is unvalidated.** It is a Swift closure, so only a library
  caller building a `Rule` can set one; a `--rules` file cannot (in the current tree only
  `Rule.swift`, `Redactor.swift` and `CookieChain.swift` name it in Sources). The new public
  field is documented as "Not validated" (`Rule.swift:36-41`) and the redactor only filters for non-empty and convertible
  ranges (`Redactor.swift:100`). A custom matcher that returns a range holding a newline would
  still be safe through `lineKeepingToken` (`Redactor.swift:271`), but one that returns unsorted
  or overlapping ranges relies on `apply` sorting them (`Redactor.swift:229-252`). The builtin
  scanner guarantees rule 11 (`CookieChain.swift:80-81`); nothing holds a custom matcher to it.
  Risk: low.

## Test gaps

- **The 1.4 million line differential is not in the repo.** The CHANGELOG cites it as evidence
  (`CHANGELOG.md:29`), but the committed differential at this commit is 600 seeded lines
  (`CookieChainTests.swift:274-296`), so the claim cannot be reproduced from a test here. Later,
  PR #79 (`cce23a9f`) added `CookieChainDifferentialTests.swift`, which runs on both platforms:
  60,000 strings per fuzz test (400,000 with `CHEAPSHOT_LARGE_FUZZ=1`) against frozen copies of
  later mains (current tree, lines 1-5 and 18-19); each frozen redactor keeps the builtin's own
  pattern, this regex, and swaps only the late hits (lines 35-41). PR #103 floored
  it in CI and PR #120 moved its Windows run into its own job. The one-off 1.4 million line run
  itself is still not reproducible.
- **No coverage of custom rules with the late path.** The differential builds both redactors from
  `Rule.builtin` (`CookieChainTests.swift:251-256`), so `Redactor(customRules:)`
  (`Redactor.swift:61-64`), where custom rules run before the Cookie rule and can change the
  text the scanner reads, is never exercised. A custom rule that itself sets `lateMatcher` is
  also untested.
- **No count or label assertion where a late span folds a token.** The differential compares
  text only (`CookieChainTests.swift:279-294`); the count take-back at
  `Redactor.swift:262-268` has no test that pins the `SECRET 1, CARD 0` outcome.
- **A lone CR as a line end is never seeded.** The seeded fragments hold `"\n"` and `"\r\n"`
  (`CookieChainTests.swift:194`), and the CR in `"\r\n"` is always followed by LF, but
  `isLineBreak` treats a lone CR as a line end (`CookieChain.swift:131`) and rule 11 forbids CR
  in a range (`CookieChain.swift:80-81`), so a CR ending a segment is a distinct path with no test
  in this file. Measured on main, the chain stops there as designed (summary item 2).
- **Astral characters are not tested at the 4096 code point cap.** `accepts` skips surrogate
  pairs while counting code points (`CookieChain.swift:182-190`), but the seed holds one emoji
  (`CookieChainTests.swift:196`) and never near the cap, so the boundary is unproven.
- **The floor has only two pinned cases.** `ranges(in:)` and the `union` merge
  (`CookieChain.swift:200-233`) are asserted directly on two non-empty inputs
  (`CookieChainTests.swift:100-101`, `240`; line 241 is a line with no cue). The seeded superset test aims at `scannerRanges` alone
  (`CookieChainTests.swift:176-209`), not at `ranges` versus the oracle.
- **No fence interaction test.** Every differential input is one unfenced line
  (`CookieChainTests.swift:274-278`), so the path where a custom fence-free hit and a Cookie late
  hit share `FenceTrack` is untested.

## Follow-ups

1. None for the no-`;` gap (`Cookie: theme=dark sid=<value>`): PR #80 closed it with rule 13
   (summary item 1). The `CHANGELOG.md:29` "Known and not changed" note for it is history now.
2. Pin the report-count behaviour with a test, or document in the CHANGELOG that a folded token
   reports its own rule as zero.
3. Mostly done later: `CookieChainDifferentialTests.swift` (PR #79) runs on both platforms with
   a `CHEAPSHOT_LARGE_FUZZ=1` mode. What is left is to note in the CHANGELOG that the 1.4 million
   line run was a one-off, or to point at the large-fuzz mode as its reproduction.
4. Add one test that mixes a custom fence-free rule with a Cookie late hit, and one for a custom
   rule with its own `lateMatcher`.
5. Seed a lone CR and a surrogate pair at the 4096 boundary in `testScannerCoversTheChainedRegex`.
6. Consider an assertion that `CookieChain.ranges(in:)` covers the oracle on seeded input, not
   only on the two pinned floor cases.

## Verdict

**Verdict: sound with follow-ups.**

The construction argument holds: the old regex is still the rule's own pass, the scanner's extra
ranges are applied last, and the fold logic cannot emit a partial token, so the builtin pipeline
cannot show text main hid. The two PR #32 side effects are closed and pinned
(`RedactionGapTests.swift:38-64`). The remaining risks are an unproven custom-rule interaction,
report counts that follow the `[SECRET]` label when a token is folded, and a design dependency
pinned only by examples; the known no-`;` gap that predated the commit was closed later by
PR #80. None of them hides less than main. The test gaps above are worth closing, but none blocks
the merge.
