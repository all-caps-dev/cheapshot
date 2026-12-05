# Review of PR #118: a value with a visible tail after a placeholder is still a secret (CHE-411, F1 of #110)

Advisory review of squash commit `08a69f1a`, merged. Nothing here ships code; no source or test
file was changed. Read the commit with `git log -p -1 08a69f1a`, the current tree at `566127e3`,
the golden case it adds, and the rules it changes. Every concrete input below was rerun in the
morning review through `cheapshot --json --text <file>` built from `e6b98f94`, with an empty rules
file so no default rules.json applied; results marked "measured" come from that run.
`Rule.swift` lines are the current tree's at `566127e3`: `2f201d00` (CHE-250) put a ten-line
comment above BEARER, so BEARER is at `:241` and every rule after it sits ten lines later than
at `08a69f1a` and `e6b98f94`. BEARER's new class adds `~`, `+`, `/` and a trailing `=` but still
excludes `[`, so nothing measured below depends on that change (read, not rerun).

**Scope.** The `Validators.referenceShapes` change (Validators.swift:237-250), the SECRET and
provider rules it interacts with (Rule.swift:151-296), golden case 68, the redaction gate floor,
and the TestWatchdog comment update.

**TLDR:** The change redacts no less than main for any value that holds a secret, because every
value the new placeholder pattern matches also matched the old one, except an all-placeholder
value with a line terminator other than CR or LF (see Summary), so it is safe to keep. It closes the quoted-assignment
case in golden case 68. A visible tail is still shown after an unquoted value that holds a space
(SECRET's unquoted value ends at the space for every value, placeholder or not) and in the
`Authorization: Bearer` path (the placeholder head plus tail is skipped). Benign trailing
punctuation outside the new separator class, a leading `(`, and a custom rule name with a hyphen
still re-redact a placeholder to `[SECRET]` and inflate the count.

## Summary

The commit replaces the first reference shape, `\[[A-Z0-9_]+\].*` (old), with
`(?:\[[A-Z0-9_]+\][\s,;:|.!?)\]}>]*)+` (Validators.swift:242). The old pattern matched any value
that started with a placeholder, so `secretValue` refused to redact a value whose head had
already been replaced by a more specific rule and whose tail was still visible. The new pattern
matches only a value that is all placeholders, with separators and closing punctuation allowed
between and after them. `secretValue` still consults the list at Validators.swift:321, and every
SECRET rule uses `secretValue` as its validator (Rule.swift:249-293), so the change reaches the
keyword-assignment, flag, Cookie and Authorization forms.

The intended case is golden case 68 (Tests/CheapshotPortableTests/Golden/cases/68-placeholder-head-quoted-tail.txt:1-9,
expected at Tests/CheapshotPortableTests/Golden/expected/68-placeholder-head-quoted-tail.txt:1-9).
A quoted value such as `password: "chp 8z8...F0 hunter2-Winter-2026"` has its head taken by the
misread GitHub rule (Rule.swift:172) and its tail now redacted to `[SECRET]` (cases/68:3,
expected/68:3). The same holds for the exact GitHub rule (Rule.swift:154, cases/68:5), AWS_KEY
(Rule.swift:153, cases/68:8) and BEARER (Rule.swift:241, cases/68:9). Lines 6 and 7 pin the
pre-push review fix: `(token=[GITHUB_PAT])` and `token: [GITHUB_PAT].` keep the provider tag
because the class allows `)` and `.` (expected/68:6-7).

The change is monotone. Any string matching the new pattern starts with `\[[A-Z0-9_]+\]` and
continues with characters in `[\s,;:|.!?)\]}>]`, so it also matches the old `\[[A-Z0-9_]+\].*`.
The new pattern therefore matches a subset of what the old one matched, `secretValue` refuses a
subset of the values it refused before, and redaction can only widen. That satisfies the rule
that this change may never redact or paint less than main, with one exception: `fullMatch`
(Validators.swift:212-217) sets no dot-all option, so the old pattern's `.` stops at a line
terminator, while the new class's `\s` matches one. SECRET's quoted branch `[^"\r\n]`
(Rule.swift:107) admits form feed, U+0085 and U+2028, so a quoted value such as
`"[GITHUB_PAT]<U+2028>[AWS_KEY]"` was accepted on main and became `[SECRET]`, and is now refused
and left as is. The value is all placeholders, so nothing secret is shown, but the subset claim
does not hold for that input (read, not measured).

The commit also adds OCRConfusableTests and IPAddressTests to the redaction gate filter and
raises the expected total from 177 to 204 (scripts/check-redaction-tests.sh:9-10 at `08a69f1a`;
the current tree uses per-suite floors, scripts/test-floors/redaction/GoldenTests:1 requires 4
tests). The squash message's "118 -> 142" and "floor 150" do not match that diff, which reads
177 to 204. It also updates the TestWatchdog comments to the 25 s bounds from #109
(Tests/CheapshotCLITests/TestWatchdog.swift:4, 15). The bounds themselves live in
Sources/CheapshotCore/OCR/OCR.swift:34, 47, which this commit did not touch; both comments match
the current tree.

## Correctness risks

1. **An unquoted value with a space still shows its tail (low to medium, not specific to
   placeholders).** SECRET's unquoted branch stops at whitespace (Rule.swift:107), so it captures
   only the placeholder and never sees the tail. Failure scenario: a YAML plain scalar
   `password: ghp_<36> hunter2-Winter-2026`. GITHUB_PAT (Rule.swift:154) replaces the head with
   `[GITHUB_PAT]`; SECRET captures only `[GITHUB_PAT]`; `secretValue` matches the placeholder
   (Validators.swift:242, 321) and refuses the value; the 19-character tail is under TOKEN's
   20-character floor (Rule.swift:351) and stays visible. Measured: it prints
   `password: [GITHUB_PAT] hunter2-Winter-2026`, and the flag form `--password ghp_<36> hunter2-...`
   does the same (Rule.swift:85, 254). The cause is the space boundary, not the placeholder: with
   no placeholder at all, `password: abc123xyz9 hunter2-Winter-2026` prints
   `password: [SECRET] hunter2-Winter-2026` (measured), so the tail was never part of the value
   SECRET judges. The commit's golden case uses quoted values only (cases/68:1-5, 8-9), where the
   quoted branch (Rule.swift:107) captures to the closing quote and the fix applies (measured:
   `password: "ghp_<36> hunter2-Winter-2026"` prints `password: "[SECRET]"`). This is a
   pre-existing limit of the unquoted value, outside what the PR changed.

2. **The `Authorization: Bearer` path never re-examines a placeholder head plus tail (low).**
   GITHUB_PAT runs before BEARER (Rule.swift:154, 241), so `Authorization: Bearer
   ghp_<20+>-tail` becomes `Authorization: Bearer [GITHUB_PAT]-tail`. BEARER's character class
   excludes `[`, so BEARER cannot match through the placeholder (Rule.swift:241). The
   Authorization SECRET then skips the scheme because it is `Bearer` and captures the scheme
   word itself (Rule.swift:275-277); `secretValue("Bearer")` is false (letters only, under 10,
   Validators.swift:338), so nothing is redacted and `-tail` stays. Measured: it prints
   `Authorization: Bearer [GITHUB_PAT]-tail` with only GITHUB_PAT counted; with a space tail
   (`Bearer ghp_<36> hunter2-Winter-2026`) the tail stays too. The same Bearer value inside a
   quoted keyword assignment is caught (golden case 68 line 9; measured `token="[SECRET]"`). This
   is pre-existing and narrow, but it is the same placeholder-plus-tail shape the commit fixes
   elsewhere.

3. **Benign trailing punctuation outside the class still re-redacts the provider tag (low).**
   The class covers `\s , ; : | . ! ? ) ] } >` (Validators.swift:242) but not `- _ / & = + # %
   @ $ * ~ ^ ( <`, quotes or backtick. Failure scenario: `token: [GITHUB_PAT]-dev`,
   `token=[GITHUB_PAT]#comment` or `password: "[GITHUB_PAT]&"` fails the full match and becomes
   `[SECRET]`, losing the provider label and counting the secret twice (measured: each prints
   `[SECRET]` with GITHUB_PAT 1 and SECRET 1, while `token: ghp_<36>.` keeps `[GITHUB_PAT].`). The
   pre-push review fixed the `)` and `.` cases (expected/68:6-7) but not the rest. This
   over-redacts, so it never leaks, but it changes a label the earlier rule chose and inflates
   the report. The same double count is also the intended result of the fix: every case the PR
   closes (cases/68:1-5, 8-9) reports the head rule and SECRET for one secret (measured on the
   quoted `password:` line), which the commit does not mention.

4. **A leading `(` still re-redacts (low, pre-existing).** The pattern requires the value to
   start with `[` (Validators.swift:242), so `token=(ghp_<36>)` becomes `token=[SECRET]`
   (measured). An angle wrapper does not: `token=<ghp_<36>>` keeps `token=<[GITHUB_PAT]>`
   (measured), because the separate `<[^<>]+>` reference shape (Validators.swift:248) vetoes it.
   The old pattern had the same start anchor, so this is not a regression; it is the same
   lost-label and double-count problem as risk 3, on the other side of the placeholder.

## Test gaps

1. No unit test pins the new reference-shape behavior. ValidatorsTests.swift:48-63 asserts that
   `[OPENAI_KEY]` is refused (ValidatorsTests.swift:54), but not that `[GITHUB_PAT] hunter2` is
   accepted or that `[GITHUB_PAT].` is refused. The only coverage of the new behavior is golden
   case 68 end to end (cases/68:1-9, expected/68:1-9), so a future edit to the pattern is caught
   only by the golden test.

2. Golden case 68 covers quoted assignment values (cases/68:1-5, 8-9) and two closing-punctuation
   cases (cases/68:6-7). It does not cover the unquoted-with-space case (Correctness risk 1),
   the Authorization/Bearer case (risk 2), a benign trailing character outside the class such as
   `-` (risk 3), or a leading `(` (risk 4). A trailing `_` cannot be produced by the builtin
   provider rules: GITHUB_PAT's body class absorbs it (Rule.swift:154) and AWS_KEY's closing `\b`
   fails before it (Rule.swift:153), so it is not a useful case.

3. The separator class is pinned only for `)` and `.`. Expected case 68 lines 6-7 assert those
   two characters (expected/68:6-7); no test pins `]`, `}`, `>`, `,`, `;`, `:`, `|`, `!`, `?` or
   whitespace as reference-shape separators (Validators.swift:242). A later edit that drops one
   of them would not turn a test red.

4. RedactionGapTests.swift:9-19 is the place for a known-open gap, using
   `XCTExpectFailure(strict: true)` so the suite is green now and turns red when the gap is
   fixed. The unquoted-with-space case (Correctness risk 1) has no marker there, so the known
   gap is not recorded anywhere.

5. `testSecretAssignmentDefersToSpecificRules` (RedactorTests.swift:85-89) pins the
   all-placeholder case (`GITHUB_TOKEN=[GITHUB_PAT]`) but not the placeholder-plus-tail case. A
   regression in the reference-shape pattern would fail golden case 68 only, not a unit test.

## Follow-ups

1. **Add a unit test for the reference shape.** In ValidatorsTests, assert
   `secretValue("[GITHUB_PAT] hunter2")` is true and `secretValue("[GITHUB_PAT].")` is false,
   and cover each separator in the class. This closes Test gaps 1 and 3.

2. **Add golden-case lines for the uncovered shapes:** an unquoted value with a space, the
   Authorization/Bearer value, a `-` trailing character, and a leading `(`. This
   closes Test gap 2.

3. **Widen the reference-shape check so benign punctuation does not re-redact a placeholder.**
   Either add the benign characters to the trailing class and allow `(` before a placeholder, or
   replace the shape with a check that strips every placeholder and then refuses only when what
   remains is punctuation. Characters such as `-`, `_` and `#` need care: `[GITHUB_PAT]-dev` may
   be a real suffix rather than decoration, so widening the class trades a lost label for a
   possible shown character. This addresses Correctness risks 3 and 4. Keep the change monotone: the new set
   must still be a subset of the old `\[[A-Z0-9_]+\].*` match, so redaction never shrinks. The
   current class already breaks this for a line terminator other than CR or LF (see Summary), so
   either drop those from `\s` here or accept the all-placeholder exception explicitly.

4. **Decide the unquoted-with-space policy.** Either accept that the space ends the value and
   record it in RedactionGapTests with `XCTExpectFailure(strict: true)` (RedactionGapTests.swift:9-19),
   or extend SECRET's unquoted capture past a placeholder so a YAML plain scalar
   (`password: ghp_xxx hunter2`) is redacted whole. The second choice would treat a value with a
   placeholder head differently from the same value without one, which today also ends at the
   space; a fix that reads plain scalars to end of line belongs to SECRET as a whole. This
   addresses Correctness risk 1 and Test gap 4.

5. **Close the Authorization/Bearer gap.** When the scheme is `Bearer` or `Basic` and the next
   token is a placeholder, read the token after the placeholder as the value, or let BEARER
   match a `[NAME]` token in place of its first body character. This addresses Correctness
   risk 2.

6. **Recognize custom rule placeholders.** A rules file uppercases each custom name and allows
   `-` in it (RuleFile.swift:181-183), and `[A-Z0-9_]+` (Validators.swift:242) excludes the
   hyphen, so a value that is only a custom placeholder such as `[MY-RULE]` is re-redacted to
   `[SECRET]`. Measured with a rule named `my-rule`: `token=zq12345678` prints `token=[SECRET]`
   with MY-RULE 1 and SECRET 1. Adding `-` to the name class or building it from the loaded rule
   names would remove the double count. This is pre-existing and only over-redacts.

## Verdict

sound with follow-ups

The change closes the reported F1 case for quoted assignments and is monotone for any value that
holds a secret: it never redacts less than main, because the new pattern matches a subset of the
old one, apart from an all-placeholder value with a line terminator other than CR or LF. Golden case 68 pins the
quoted assignment, the exact and misread GitHub heads, AWS_KEY, BEARER, and the two closing
punctuation shapes. The remaining gaps are an unquoted value with a space (risk 1), the
Authorization/Bearer path (risk 2), benign trailing punctuation outside the class (risk 3), and
a leading `(` (risk 4). Risks 1 and 2 are leaks main also had (risk 1 comes from the
unquoted value's space boundary, with or without a placeholder), so the commit does not regress;
risks 3 and 4 hide more than needed but no less than main. The test coverage is end to end only, with no unit
pin on `secretValue`, and the known unquoted gap has no `XCTExpectFailure` marker. None of these
is a reason to revert; they are follow-ups.
