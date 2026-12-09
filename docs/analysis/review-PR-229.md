# Review: PR #229 (e5a2ec19): redaction leak follow-ups from #228 (CHE-624, CHE-625, CHE-626)

Advisory review of merged PR #229, squash commit e5a2ec19 on main. Read only; no source file
was changed. Every line number below is anchored at this branch's base,
origin/main 2fa5326 (#256, #258, #259, #260 and #261 on top of df614ee7). Four of the five files under `Sources/CheapshotPortable/Redaction`, the three test files and
the three floor files are unchanged since the merge, so those numbers match e5a2ec19 too.
`Rule.swift` is not: 01c11e1 (#258, CHE-724) added 52 lines after its line 197, so its cites from :198 to :481 are 52
higher than at e5a2ec19 (the same commit split old :481 into two lines, so old lines from :482 on are 53 higher). `CHANGELOG.md` moved: the three entries this PR
added now sit under `## 0.7.0 (2026-12-08)` (CHANGELOG.md:16) at CHANGELOG.md:24, :25 and :26,
after #240 dated that release. The review weighs the five source files, the 610 lines of new
tests and the three raised floors as shipped.

## Summary

The commit closes four leak classes #228 left open, all of them "the tail after a mask shows"
or "a word edge never formed", plus the second-order cases three review rounds raised on this
branch.

| Leak | Fix, in one line | Anchor |
|---|---|---|
| A key inside a Bearer token, tail glued after the padding | a second, placeholder-aware scan of the same walk, wired as the placeholder rule's late hit | BearerTail.swift:87, :91-144; Rule.swift:339-340 |
| A Basic credential with token characters after its `=` padding | a late hit that reuses the Bearer tail reader and the Basic validator | BearerTail.swift:59-70; Rule.swift:369-371 |
| A value glued to a format character ICU's `\b` looks through | every rule whose pattern holds `\b` also reads a copy with those characters as spaces, as soft late hits | Redactor.swift:61-64, :114-143, :222-250 |
| A key with a soft hyphen inside it and another beside it, in markup | a third rendered view that keeps soft hyphens, plus per-word mixed readings, anchored, no unanchored fallback | MarkupDecode.swift:514-573, :1591-1606 |
| An account cue inside a secret value, and a Cookie pair with an empty name right after a value | `cueRules: ["BANK_ACCT"]` on seven SECRET rules; rule 13 takes an empty name at `.afterValue` | Rule.swift:378-424; CookieChain.swift:1288-1295, :1308-1310 |

Two supporting pieces hold the plain-text and markup paths together: a per-call
`PlaceholderLedger` that tells a placed `[NAME]` from a typed one across the markup views'
several `redact` passes (Redactor.swift:15-18, :20-52, :319; MarkupDecode.swift:1130-1134), and `droppingTypedKeyTails`,
which keeps a key-alone tail only when a rule actually placed the placeholder before it
(Redactor.swift:479-522). The change meets its goal: each listed input that showed in the clear
on main is masked, the added masks are only ever added (the spaced hits are soft, and the mixed
twin lays onto a view the earlier twins already wrote), and the counts stay one-per-token
(Redactor.swift:197-214, :226-227; CookieChainTests.swift:1029-1037). The residual limits are
named, not hidden: entity-written padding for the plain Bearer and Basic tails (CHANGELOG.md:24),
the joined view's first-word over-mask (CHANGELOG.md:24), the mixed twin's per-run caps
(MarkupDecode.swift:535-536, :550), and a floor that trails its suite by one test
(scripts/test-floors/redaction/MarkupDecodeTests:1).

## What changed

### 1. `Sources/CheapshotPortable/Redaction/BearerTail.swift` (+151/-3)

`ranges(in:)` became a one-line call to a new private walk `scan(_:tails:)`
(BearerTail.swift:73, :91-144), and `placeholderTailRanges(in:)` is the same walk with `tails`
set (BearerTail.swift:87). In the walk, a whole-token hit whose padding is followed by a tail is
now read through that tail instead of at the padding (BearerTail.swift:116-120), which is the
CHE-624 fix: an inner key's `[GITHUB_PAT]` stopped the old padded-tail scan at its `[`, so the
units after the padding showed. A second branch covers a key placeholder that fills the whole
token: the padding plus a tail holding one letter or digit is then a hit of its own, starting
right after the placeholder run (BearerTail.swift:122-137); the placeholder keeps its label and
its count, so nothing is taken back. `tailEnd(_:at:limit:)` factors that tail reading out and
widens it (BearerTail.swift:146-181): it walks `[.=]*`, one non-`.` token unit, then token units
and `=` (BearerTail.swift:160-167), then reads on across placeholders glued in the tail while
token units follow, ending only once a letter or digit outside a placeholder has appeared
(N1-7, BearerTail.swift:168-179). Its `limit` parameter lets `Redactor` cut a tail at a bracketed
word the input already held (BearerTail.swift:156-159). Three small readers support the
placeholder bookkeeping: `placeholderEnding(at:in:)` walks back at most 66 units from a `]`
(BearerTail.swift:183-194), `placeholderRun(endingAt:in:floor:)` collects the placeholders and
glue before a hit with a floor so each unit is read once (BearerTail.swift:196-215), and
`placeholderRanges(in:within:)` lists the placeholders inside a hit (BearerTail.swift:217-232).
`basicPaddedTailRanges(in:)` is the Basic twin of the Bearer tail (BearerTail.swift:49-66) with
its own regex (BearerTail.swift:68-70): base64 of at least 6 units, `={0,64}`, the `(?<==)`
lookbehind, then the tail; a match is kept only when `Validators.basicAuth` accepts the value
before the padding, so `Basic training==fun` stays prose (BearerTail.swift:59-66). A `dot` unit
constant joins the private set (BearerTail.swift:282).

### 2. `Sources/CheapshotPortable/Redaction/CookieChain.swift` (+16/-10)

Two lines of behaviour, both inside rule 13's loose-pair pass. An empty name is accepted at a
soft boundary right after a previous pair's value, not only at a hard one
(CookieChain.swift:1288-1289), and such a pair may carry inline whitespace between its `=` and
its value (CookieChain.swift:1293-1295, the `e == p` term). The CHE-178 second reading then runs
for an empty name after a value too, which is what makes `a=1 = " <v>"` work
(CookieChain.swift:1308-1310). The rule-13 spec comment says the same in three places: 13c names
the empty name after a value (CookieChain.swift:137-140), 13e states the inline-WS exception
(CookieChain.swift:143-149), and the second-reading paragraph names both boundary kinds
(CookieChain.swift:152-153). The verdict is untouched, so short plain values still stay
(CookieChain.swift:1300, pinned at CookieChainTests.swift:1036-1037).

### 3. `Sources/CheapshotPortable/Redaction/MarkupDecode.swift` (+163/-19)

Two view-level additions and one layout change. `decodedSource`, `renderedText`,
`decodeReferencesToFixedPoint` and `decodeReferences` take a `keepSoftHyphens` flag
(MarkupDecode.swift:45-50, :72-76, :400-406, :451-458); with it, `shy` resolves through a new
table `namedKeep` (MarkupDecode.swift:428-430) and both the raw U+00AD and the decoded one are
written as U+00AD instead of being dropped or spaced (MarkupDecode.swift:461-464, :467-469);
`unjoined` wins when both are set (MarkupDecode.swift:457). `mixedReadings(_:mark:maxBreaks:maxRun:context:)`
is new (MarkupDecode.swift:514-573): for each run of non-gap scalars holding 2 to 4 soft hyphens
and at most 256 of them, it writes one line per choice of one or two of the hyphens as a space
(MarkupDecode.swift:550, :561-568, at most 10 readings), each line carrying the text before the
run back to the earliest gap within 32 scalars, stopping early at a paragraph mark
(MarkupDecode.swift:551-559), plus the gap unit after it. On the redaction side,
`redactMarkup` now opens with a `guard ledger != nil` that stamps one ledger on a copy of the
redactor for the whole call (MarkupDecode.swift:1126-1135). In `redactMarkupViews`,
`patched(...)` takes `anchoredOnly` and skips the second, unanchored scan when set
(MarkupDecode.swift:1404-1408, :1516); its place-matching got a `Side`/`Pair` fingerprint so
each spot checks one place per distinct neighbour pair instead of every place at every spot,
with `reps` and `byMask` precomputed (MarkupDecode.swift:1459-1486, used at :1494-1505, the F-2
linearity fix); the markup case records `mixedSource` (MarkupDecode.swift:1531, :1541) and gains
the N1-4 gate, which starts the unjoined twins when the text the rendered views read decodes
differently than it did (MarkupDecode.swift:1552-1561); and a new block runs the mixed twin,
laying its masks onto the separated view with `anchoredOnly: true` and only when an unjoined
twin already ran (MarkupDecode.swift:1591-1606). `mixedSource` is set in the `.markup` case only
(MarkupDecode.swift:1539-1541), so the `.rtf` case keeps the two-view path
(MarkupDecode.swift:1562-1569).

### 4. `Sources/CheapshotPortable/Redaction/Redactor.swift` (+184/-1)

A `var ledger: PlaceholderLedger?` (Redactor.swift:15-18) and the `PlaceholderLedger` class
itself (Redactor.swift:20-52): a reference type so every pass of one `redactMarkup` call shares
it, holding `placed` (names any pass counted) and a lazily built `typed` map that is the maximum
count of each `[NAME]` over the raw input and each way a view reads it, which is what makes an
entity-written `&#91;TOKEN&#93;` count as typed (Redactor.swift:32-51). `Compiled` gains
`readsWordEdges`, a `contains("\\b")` test on the pattern text (Redactor.swift:61-64). Two
helpers carry CHE-625: `isTransparent(_:)`, a scalar at or above U+00AD that is category `Cf` or
`Grapheme_Extend` (Redactor.swift:114-124), and `formatSpaced(_:)`, which writes one space per
UTF-16 unit so the copy keeps the same offsets and returns nil when nothing changed
(Redactor.swift:126-143). In
`redact(_:)`: `hasFormatUnit` is computed once from the input (Redactor.swift:158), the spaced
copy is memoised and dropped whenever a rule's plain hits change the text (Redactor.swift:159-161,
:283), the late-hit block keeps its own list `lateNow`, filters it through
`droppingTypedKeyTails` for placeholder-absorbing rules (Redactor.swift:189-196), and takes back
the counts of placeholders a late hit swallowed outside the rule's own plain hits (N1-7,
Redactor.swift:197-214); the new spaced block (Redactor.swift:222-250) reads the rule's plain
matcher and, per N1-4, its late matcher too, and records what the plain pass did not find as
`soft: true` pending tokens (Redactor.swift:242-248). `redact` closes by unioning the pass's
counts into the ledger (Redactor.swift:319). `droppingTypedKeyTails` (Redactor.swift:479-522) is
the F-3 and bot-review filter: a tail with a typed bracketed word inside it is cut at that word
and dropped when nothing is left (Redactor.swift:506-514), and a key-alone tail is dropped unless
one placeholder in the run before its padding counts as placed, where placed means counted by
this pass, in the ledger, or more numerous in the current text than in the raw input
(Redactor.swift:494-499, :515-520).

### 5. `Sources/CheapshotPortable/Redaction/Rule.swift` (+22/-10)

Two late matchers and seven cue rules. The placeholder Bearer rule gains
`lateMatcher: { BearerTail.placeholderTailRanges(in: $0) }` while keeping
`absorbsPlaceholder: true` (Rule.swift:335-340), and `BASIC_AUTH` gains
`lateMatcher: { BearerTail.basicPaddedTailRanges(in: $0) }` next to its existing validator
(Rule.swift:366-371). `cueRules: ["BANK_ACCT"]` is added to the assignment `SECRET` rule
(Rule.swift:378-380), the `--password`/`--token` flag rule (Rule.swift:384-385), the sshpass,
registry-login and mysql `-p` rules (Rule.swift:391-399), and the `Authorization` and
`Set-Cookie` rules (Rule.swift:407-408, :423-424); the session-key rule already had it from
CHE-607 (Rule.swift:439). No pattern, validator or option changed, so the plain hits are exactly
main's.

### 6. Tests, floors and changelog (support files)

20 new test methods: 2 in `CookieChainTests.swift` (:1022, :1045), 8 in
`MarkupDecodeTests.swift` (:533, :570, :611, :636, :662, :681, :703, :726) and 10 in
`RedactorTests.swift` (:61, :85, :120, :146, :192, :214, :244, :266, :491, :547). The floors rose
from 56 to 58, 64 to 79 and 40 to 50 (scripts/test-floors/redaction/CookieChainTests:1,
MarkupDecodeTests:1, RedactorTests:1). `CHANGELOG.md` gained the three Security entries at
CHANGELOG.md:24-26.

No `Package.swift`, `Exports.swift` or `project.pbxproj` change; no other file moved.

## Risks

1. Entity-written padding is fixed for one Bearer shape only. The placeholder case works because
   the `GITHUB_PAT` mask leaves the word `Bearer` in the text, so a later view can re-read
   `Bearer [GITHUB_PAT]==<tail>` (MarkupDecode.swift:1552-1561, pinned at
   MarkupDecodeTests.swift:611-619), while the plain rule's own mask consumes the cue word
   (Rule.swift:362-363 replaces the whole match), so after the source pass the decoded views hold
   `[BEARER]==<tail>` with nothing to anchor on and the tail shows, as on main. `BASIC_AUTH`
   behaves the same way (Rule.swift:369-371). The changelog names both the plain Bearer and the
   Basic entity-padding shapes as a follow-up (CHANGELOG.md:24), so this is a known, documented
   limit rather than a defect; what a reader can miss is only that the placeholder Bearer shape
   is the one entity-padded case that is covered.
2. The mixed twin is markup-only and twin-gated. `mixedSource` is set inside the `.markup` case
   (MarkupDecode.swift:1539-1541) and the block needs `unjoinedSource != nil`
   (MarkupDecode.swift:1599), so an RTF word with an inner soft hyphen and another beside it
   still relies on the two older views (MarkupDecode.swift:1562-1569), and a markup page whose
   unjoined view equals its joined one never reaches the third reading. Both are cheap and
   documented (MarkupDecode.swift:1597-1598), and no test pins the RTF shape.
3. The mixed readings are capped per word: 2 to 4 soft hyphens, runs up to 256 scalars, 32
   scalars of context (MarkupDecode.swift:535-536, :550). A word with 5 or more hyphens or one
   longer than 256 scalars is not mixed-read at all, and a cue more than 32 scalars back is not
   carried. The 256 cap is far above any built-in key with its neighbours. The 4 cap is a count
   of hyphens, not a length: a bounded key holding 4 soft hyphens with a fifth beside it is not
   mixed-read, the joined view glues the neighbour on and the unjoined view splits the key, so
   by reading it shows, and no test sits at that boundary. The context bound that matters is
   BANK_ACCT's lookbehind, a cue word of at most 9 units (`[ROUTING]`) plus up to 20 other
   characters (Rule.swift:514), which fits inside 32; but the context is cut back to a gap
   (MarkupDecode.swift:553-558), so a cue glued after a non-space prefix that starts more than
   32 scalars back (`ref/<long path>/account: `) is dropped. The per-run (not per-view) budget is
   what keeps 5,000 hyphenated words from starving a later key, and the linear test pins both
   halves (MarkupDecodeTests.swift:550-560); a too-far cue is pinned as staying unmasked
   (MarkupDecodeTests.swift:593).
4. `anchoredOnly` trades fallback for precision. With it, a stretch whose place anchors nowhere
   in the separated view lays no mask at all (MarkupDecode.swift:1404-1408, :1516), which is the
   N1-1 fix for masks reaching into longer words elsewhere (pinned at
   MarkupDecodeTests.swift:580-583, :601-602). The cost is that a reading whose neighbours differ
   between the mixed view and the separated view contributes nothing. The direction is safe in
   one sense only: `patched` only adds masks onto the separated view, so the result never masks
   less than the earlier views gave. It does not follow that the earlier views cover the gap:
   the mixed twin exists for the shape neither the joined nor the unjoined twin masks, so a
   reading that fails to anchor leaves that key in the clear, as on main.
5. `readsWordEdges` is a textual test (Redactor.swift:61-64). `contains("\\b")` is true for a
   `\b` anywhere in the pattern, including inside a character class or an alternation, and false
   for a rule that expresses an edge another way, such as the assignment `SECRET` pattern built by
   `assignment(...)` (Rule.swift:147-158), which uses lookbehinds and negated classes instead and
   so never reads the spaced copy. Both are sound here: an over-detection only adds soft hits,
   and the assignment value class `[^\s"'`,;&]` (Rule.swift:157) does not stop at a format
   character at all, so the value runs through it and goes whole as one `SECRET` (pinned at
   RedactorTests.swift:103-105). A lookbehind such as `(?<![A-Za-z0-9])` reads the format
   character itself, so it needs no spaced copy either. A future rule that needs the spaced
   reading must hold `\b` literally for it to fire.
6. The ledger is monotone within a call. `placed` is only unioned with each pass's counts
   (Redactor.swift:319) and the same ledger, stamped once (MarkupDecode.swift:1130-1134),
   survives the backstop's second attempts at `redactMarkupViews` (MarkupDecode.swift:1191,
   :1211), so a name counted in an abandoned pass still counts as placed in the next. With
   `droppingTypedKeyTails` that means a tail is more likely to be kept than dropped, and the doc
   states the direction outright: it can mask more than needed, never less (Redactor.swift:482).
   Checked and not a defect.
7. The spaced view's offsets are the one invariant the CHE-625 block leans on. `formatSpaced`
   writes two spaces for a scalar outside the BMP (Redactor.swift:134-137) so the UTF-16 length
   is unchanged and a range in the view is the same range in `text` (Redactor.swift:126-128,
   used at :232-248 with `characterAligned` on the original). Checked and not a risk: the
   per-scalar loop with the `> 0xFFFF` term is what makes the two lengths agree, which is exactly
   the F-1 correction to the earlier per-unit draft.
8. One extra full pass per markup call with soft hyphens. The mixed twin builds up to 10 readings
   per eligible run, each carrying up to 32 scalars of preceding context, so on repeated short
   hyphenated runs the view is well over 10 times the kept view (still linear), and runs `redact` over it once
   (MarkupDecode.swift:1599-1603), on top of the source, decoded-source, separated and unjoined
   passes. `testMixedTwinOnARepeatedWordIsLinear` pins the ratio bound (5.5 for 4x repeats) after
   the F-2 fix (MarkupDecodeTests.swift:662-674), so the growth is linear; the constant is the
   price, and it is only paid when an unjoined twin already differed.

## Test coverage

Coverage is dense for the shipped behaviour and the pins are mostly pairs of "this is masked"
plus "this stays". The 20 new methods land on the four leak classes as follows: the Bearer and
Basic tails in plain text (`testBearerTailAfterPaddingWithAnInnerKeyIsMasked` RedactorTests.swift:491,
`testBearerTailWithASecondInnerKeyIsMasked` :244, `testTypedPlaceholderBeforeBearerPaddingStaysText`
:266, `testBasicTailAfterPaddingIsMasked` :547); the format-character reading
(`testKeyBesideAFormatCharacterIsMasked` :85, `testKeyBesideAnyFormatCharacterIsMasked` :120,
`testKeyBesideANonBMPFormatOrCombiningCharacterIsMasked` :146, `testPaddedTailAfterAFormatCharacterIsMasked`
:192); the cue rules (`testAccountCueInsideOtherSecretValuesIsMasked` :61,
`testAccountCueInsidePasswordFlagValuesIsMasked` :214); the Cookie pair
(`testEmptyNameAfterAValueIsRedacted` CookieChainTests.swift:1022,
`testEmptyNameAfterAValueWithAQuotedGapIsRedacted` :1045); and the markup views
(`testSoftHyphenInsideAndBesideAKeyIsMasked` MarkupDecodeTests.swift:533,
`testMixedTwinIsAnchoredAndReadsCueWords` :570, `testPlacedKeyTailWithEntityPaddingIsMasked` :611,
`testPlacedKeyTailSplitByMarkupIsMasked` :636, `testMixedTwinOnARepeatedWordIsLinear` :662,
`testUnjoinedTwinRunsWhenDecodingRevealsASoftHyphen` :681,
`testKeyBesideARawFormatCharacterInMarkupIsMasked` :703,
`testKeyBesideANonBMPFormatOrCombiningCharacterInMarkupIsMasked` :726).

Three properties get direct rather than incidental pins. The engine-level claim about ICU is
asserted on the regex itself: `wordEdge.firstMatch` is nil for a key glued to a letter past a
format character (RedactorTests.swift:160-165), so the spaced reading is not just "what makes the
test pass". The three hyphen spellings go through the same table: `&shy;`, a raw U+00AD and
`&#173;` (MarkupDecodeTests.swift:536). And over-mask behaviour is pinned as behaviour, not prose:
`Basic training==fun` and the hyphenated word pairs stay (RedactorTests.swift:581-582;
MarkupDecodeTests.swift:546-549, :591-596), `Cookie: a=1 = 2; theme=dark = light` stays
(CookieChainTests.swift:1036-1037), and typed bracketed words before padding stay
(RedactorTests.swift:266-273, MarkupDecodeTests.swift:620-627). Count invariants are checked in
every case, so "one token, one count" after a take-back is tested rather than asserted
(RedactorTests.swift:251-259; Redactor.swift:197-214).

What stays untested, all small: an RTF word with an inner soft hyphen and another beside it
(risk 2); a key at 5 hyphens or a word just past the 256-scalar run, and a cue at exactly 32
or 33 scalars (risk 3: the 4-hyphen and long-filler sides are pinned,
MarkupDecodeTests.swift:553-555, and a far cue at :593, but no exact boundary);
the `&#61;`-written Basic padding, named as a follow-up in the changelog (CHANGELOG.md:24) and
pinned only for the Bearer placeholder case (MarkupDecodeTests.swift:616); and a `Side`
fingerprint standing for two places that `fitsBefore`/`fitsAfter` would judge differently:
every twin test runs through `patched` and so through `reps`, but none targets that case
directly (the F-2 timing test is MarkupDecodeTests.swift:662-674). The gate itself is green with one nit: `MarkupDecodeTests`
holds 80 test methods against a floor of 79, so `scripts/check-redaction-tests.sh` prints the
"raise the floor" `::warning::` for that suite (scripts/lib-test-floors.sh:59-72,
scripts/test-floors/redaction/MarkupDecodeTests:1). The other two floors match their counts
exactly (58, 50).

## Follow-ups

1. Raise `scripts/test-floors/redaction/MarkupDecodeTests` from 79 to 80 so the suite stops
   printing the over-floor warning at every redaction gate run (scripts/lib-test-floors.sh:62-66).
2. Track the named padding follow-up as its own card: the plain `Bearer <token>&#61;&#61;<tail>`
   and `Basic <b64>&#61;&#61;&#61;<tail>` tails still show in markup (CHANGELOG.md:24;
   Rule.swift:362-371), and a pin of the current output would make the eventual fix visible.
3. Pin the RTF shape of risk 2 as current behaviour: `mixedSource` is markup-only today
   (MarkupDecode.swift:1539-1541), so an RTF word with an inner soft hyphen and another beside
   it relies on the two older views (MarkupDecode.swift:1562-1569); one test makes that choice
   explicit either way.
4. Pin the three caps directly, as boundary cases: 4 hyphens read, 5 not; a 256-scalar word read,
   257 not; a cue at 32 scalars carried, at 33 not (MarkupDecode.swift:535-536). Today only the
   "long filler does not starve the key" side is asserted (MarkupDecodeTests.swift:550-560).
5. Consider one note on `BearerTail.tailEnd` naming its two callers: the placeholder BEARER
   rule's late walk (BearerTail.swift:118, :134) and `droppingTypedKeyTails`
   (Redactor.swift:511). The other two Bearer and Basic late hits are separate regexes
   (BearerTail.swift:45-47, :68-70) that only mirror its tail grammar, so a change to one tail
   reader does not move the others (four rules have a `lateMatcher`: Rule.swift:340, :363,
   :371, :420). The pins to re-run with a `tailEnd` change are RedactorTests.swift:244-294 and
   :491-542.
6. Note in the next release block that the joined-view first-word over-mask is a standing limit
   of the Bearer tail across glued blocks, with its pin (MarkupDecodeTests.swift:652-654), so a
   later reader does not file it as a regression.
