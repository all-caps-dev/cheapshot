# Review: PR #192 (squash 8a82069c) redact + mask: refuse hidden characters in file names and mask --out names (CHE-348, CHE-349)

Advisory review of merged PR #192, squash commit `8a82069c`. Nothing here changes code or tests.
Line numbers are from the current tree (`6f0ac742`). The variation-selector code and the four
checks it feeds are unchanged in substance since `8a82069c`; later commits moved the surrounding
lines. The builder recorded no test counts in the commit message. This review is a read of the
code and tests; no test was run for it.

## Summary

The commit changes four checks and adds nine tests plus a changelog entry.

1. `Sources/CheapshotPortable/Redact/OutputNaming.swift:172-180` adds the emoji and Mongolian
   selector exemptions to `containsRefusedScalar`, and `:194-204` and `:211-224` compute the two
   exempt index sets. `:259-268` adds the 256 variation selectors (U+FE00 to U+FE0F, U+E0100 to
   U+E01EF) and the four Mongolian free variation selectors (U+180B to U+180D, U+180F) to
   `isRefusedScalar`. `:144-152` (`isBadName`) and `:165-167` (`containsRefusedCharacter`) both
   pick the exemptions up, so file names, `--out-dir`, `mask --out` and the allow writer share one
   rule.
2. `Sources/CheapshotCLI/Options.swift:147` replaces the `CharacterSet.controlCharacters` test for
   `mask --out` with `containsRefusedCharacter`, and `:524` and `:634` add "variation selectors" to
   the two redact usage errors.
3. `Sources/CheapshotCLI/Runner.swift:476-478` does the same for the allow writer behind `allow` and
   `mask`, and names the whole refused set in its error.
4. Tests: `Tests/CheapshotPortableTests/OutputNamingTests.swift:716` and `:785` (256-scalar sweep,
   every `Variation_Selector=Yes` scalar, the card's repro, and the accepted emoji and Mongolian
   cases); `Tests/CheapshotCLITests/OptionsTests.swift:586` (all three redact spots);
   `Tests/CheapshotCLITests/OptionsMaskParseTests.swift:74-110` (mask `--out` accept and refuse);
   `Tests/CheapshotCLITests/MaskTests.swift:233`, `:260` and `:272` (allow writer and end-to-end
   mask). `scripts/test-floors/redact-portable/OutputNamingTests` goes from 15 to 17.
5. `CHANGELOG.md:33` and `:56` describe the two halves.

On the card's focus questions. For `redact` names the accepted set narrows: variation selectors
are Mn (nonspacing marks), not in the CHE-138 refused set, so they were accepted; they are now
refused outside the emoji and Mongolian positions, so a file that main redacted can now be refused.
That fails closed (the file gets no copy, or the hook denies the Read). For `mask --out` and the
allow writer the refused set changes from `CharacterSet.controlCharacters` (Cc plus Cf) to the
CHE-138 set plus selectors (`OutputNaming.swift:259-268`): it narrows on the selectors, which as Mn
passed the old check, and widens on the Cf scalars CHE-138 accepts (U+200D, U+200C, U+FEFF and
the direction marks, `OutputNaming.swift:139-143`, `:162-164`); a refusal there is not what
protects content, and the allow path is still compared byte for byte and the mask copy hash-checked.
I found no fail-open path. The unpinned cases are in "Test gaps".

## Correctness risks

### 1. A variation selector anywhere in a redact input path refuses the file, not only in its last component

`Options.swift:634` runs `containsRefusedCharacter` over each positional path as typed, so a
selector in a parent folder refuses the whole file, and `Options.swift:635` reports it as "a file
name". The later name check is on `URL.lastPathComponent` only (`OutputNaming.swift:87`, `:144`), so
the two checks disagree on scope.

Failure scenario: `cheapshot redact --beside "/Users/x/葛\u{E0100}/shot.png"` now exits with the
usage error. On main the selector (Mn) was accepted, and the file was redacted. This fails closed,
but the file gets no copy until it is renamed or moved, and `CHANGELOG.md:33` says "file name", not
"path", so the reach is understated. The same whole-string check refuses `--out-dir
"/tmp/葛\u{E0100}"` at `Options.swift:524`.

### 2. `mask --out` checks the raw flag but the allow writer checks the standardized absolute path

`Options.swift:147` checks the value as typed. `Runner.swift:476` checks `absolutePath(dest.path)`,
and `Runner.swift:457-460` prepends `FileManager.default.currentDirectoryPath` to a relative path
before `standardizingPath`. A relative `--out` in a folder whose name holds a refused selector
passes the parser, the copy is written, then `writeAllowEntry` returns nil and mask removes the copy
and exits 1 (`Runner.swift:571-573`).

Failure scenario: with cwd `/Users/x/葛\u{E0100}`, `cheapshot mask --out out.png shot.png` runs OCR,
writes the copy, then deletes it and fails with "could not allow the masked copy". This fails closed but does the work
and throws it away, and the changelog covers the allow writer's whole-path check
(`CHANGELOG.md:33`) without covering this parse-then-write mismatch.

### 3. Registered ideographic variation sequences are refused, so real CJK names stop being redacted

`isRefusedScalar` refuses all of U+E0100 to U+E01EF (`OutputNaming.swift:265`), and the exemption at
`:194-204` only covers U+FE0E and U+FE0F after an `Emoji=Yes` base. A Japanese name spelled with a
registered ideographic variation sequence (a CJK ideograph plus a supplementary selector) is refused
as a bad name.

Failure scenario: `葛\u{E0100}.png` was accepted and redacted on main (the selector is Mn, outside
the CHE-138 refused set). Now `outputName` returns nil (`OutputNaming.swift:87`) and the plan fails `.badName`
(`OutputNaming.swift:369`). `CHANGELOG.md:33` records this as an accepted cost, and it fails closed,
but it is the one place where main redacted a file that this commit does not.

### 4. The emoji exemption accepts a selector after any `Emoji=Yes` base, not only bases in emoji-variation-sequences.txt

`emojiPresentationSelectorScalars` (`OutputNaming.swift:194-204`) tests `base.properties.isEmoji`,
so `\u{1F600}\u{FE0F}` (a grinning face with a redundant selector) is accepted. The doc comment at
`:182-186` states the rule as "a scalar with the Unicode Emoji property" and says every base in
emoji-variation-sequences.txt has Emoji=Yes, which is accurate; it does not say the converse, that
Emoji=Yes bases outside that file are accepted too. Digits, `#` and `*` are the exception: they need
a following U+20E3 (`:201-202`).

Failure scenario: a name can carry one redundant invisible selector after each emoji that already
renders as emoji. The capacity is bounded at about 1.6 bits per visible emoji, as documented at
`:190-193`, so this is not a leak. Low severity, a documentation-precision point only.

### 5. The parity comment overstates the set: U+2028 and U+2029 pass `mask --out` and the allow writer

`Options.swift:143-147` says the `mask --out` check is "the same set redact refuses in a name".
`isBadName` also refuses `/`, `\`, `:` and the line and paragraph separators
(`OutputNaming.swift:147-150`), while `containsRefusedCharacter` (`:165-167`) does not. U+2028 and
U+2029 are Zl and Zp, so the old `CharacterSet.controlCharacters` check (Cc plus Cf) also let them
through; this is pre-existing, not a regression.

Failure scenario: `mask --out "/t/a\u{2028}b.png"` is accepted and prints `masked: /t/a<U+2028>b.png`.
The allow file stays one line because the hook splits on "\n" (`plugin/hooks/cheapshot-read.sh:847`),
so nothing unlocks wrongly, but the printed path can break visually. Low severity.

## Test gaps

1. No test puts a variation selector in a parent folder of a redact input. `OptionsTests.swift:590`
   passes `--beside` a bare name with the selector in the last component, so the whole-path check at
   `Options.swift:634` is not pinned (risk 1).
2. No test covers the parse-then-write mismatch in risk 2: a clean `--out` whose standardized path
   gains a selector (relative `--out` in a selector-named cwd, or a symlinked parent). The
   end-to-end mask test uses an absolute `--out` with a flag name (`MaskTests.swift:272-284`).
3. No end-to-end mask test for a variation selector after an emoji. `MaskTests.swift:272` uses the
   England flag (tag characters). The heart path is pinned at parse time only
   (`OptionsMaskParseTests.swift:94`), though the allow writer is pinned with the heart at
   `MaskTests.swift:263`.
4. No CLI test for the Mongolian acceptance in `mask --out` or the allow writer.
   `OutputNamingTests.swift:786-808` pins U+180B and U+180F accepted after a Mongolian letter, but the call
   sites at `Options.swift:147` and `Runner.swift:476` are not exercised with them.
5. No test pins that `mask --out` and the allow writer accept U+2028 and U+2029, so the parity
   comment at `Options.swift:143-147` is not enforced either way (risk 5).
6. No test pins the over-acceptance in risk 4 (`\u{1F600}\u{FE0F}` accepted). The accepted list at
   `OutputNamingTests.swift:786-799` covers only bases that appear in emoji-variation-sequences.txt.
7. The exhaustive `Variation_Selector=Yes` loop at `OutputNamingTests.swift:765-769` proves every
   selector is refused after a Latin letter, but the accepted side is a fixed list
   (`:786-799`), so a selector added to Unicode later that belongs in the Mongolian exemption would
   fail closed rather than be accepted. Acceptable, but unpinned.

## Follow-ups

1. Validate at parse time the same string the allow writer will check: run `absolutePath(--out)`
   through `containsRefusedCharacter` in `parseMask`, so a clean `--out` never fails after the copy
   is written (risk 2). Checking only the last component would not fix it (the writer still checks
   the whole path), and narrowing the writer to the last component would drop its guard against a
   control character in a parent folder forging an allow line.
2. Decide whether a selector in a parent folder should refuse a redact input, and say so in the
   usage text and the changelog; today `Options.swift:634` checks the whole path while the message
   says "a file name" (risk 1).
3. If Foundation can expose registered IVS sequences, exempt a selector after a CJK ideograph that
   forms one; otherwise keep the rename requirement and state it where users see it (risk 3).
4. Refuse U+2028 and U+2029 in `mask --out` and the allow writer, or narrow the "same set" comment
   at `Options.swift:143-147` to the invisible characters that can forge or reorder (risk 5).
5. Optionally add one sentence to the emoji comment at `OutputNaming.swift:182-186` saying that
   `Emoji=Yes` is a superset of the bases in emoji-variation-sequences.txt and the redundant selector
   after default-emoji bases is accepted on purpose (risk 4).
6. Add tests for gaps 1, 2, 3 and 5; gaps 4 and 6 are low value because the call sites share the
   same function, and gap 7 is a fail-closed edge. The allow writer's parent-folder refusal is
   already pinned at `MaskTests.swift:247`.

## Verdict

**sound with follow-ups.**

On the card's focus questions:

- Mask or redact less: no secret that main hid is shown now. The narrowing (selectors refused in
  file names, `--out-dir`, `mask --out` and allow paths) fails closed: the file gets no copy, mask
  exits 1 with the copy removed, or the Read hook denies. The one user-visible loss is CJK
  ideographic variation sequence names (risk 3), which the changelog records as an accepted cost.
- Fail open: none found. The only widening is at the allow side, where the guard protects against a
  forged allow line; tab, newline, CR and C1 are still refused (`OutputNaming.swift:260`), the hook
  compares paths byte for byte and hash-checks a mask copy
  (`plugin/hooks/cheapshot-read.sh:852`, `:867`), so an accepted invisible character cannot match a
  different file.
- Unpinned cases: test gaps 1 to 7. Gaps 1, 2 and 3 are the ones that could hide a real failure;
  the rest are documentation or low-value edges.

No correctness defect in the commit. The follow-ups are about matching the parse-time and
write-time checks, and making the accepted costs and the parity claim explicit.
