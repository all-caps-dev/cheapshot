# Advisory review: PR #44, `sk-` key of lowercase words redacted after a key word (CS-05 gap 5)

In this note, `sk-<redacted-test-string-A>`, `-B` and `-C` stand for three fake test strings made of lowercase words and hyphens.

Reviewed commit: `935dbd4a` (squashed as PR #44, merged). Current tree at origin/main cb45f325.
Line numbers below are from the current tree unless a commit is named (the key-context rule is
byte-identical across the two, see below). This is an advisory read only: no source or test file was
changed. Nothing here replaces `pre-push-review`.

The builder ran `git diff 935dbd4a`, `git show 935dbd4a:Sources/CheapshotPortable/Redaction/Rule.swift`,
and the current tree. The builder reports that it ran the gap-5 test
(`swift test --filter testSkKeyOfShortLowercaseWordsIsRedacted`, passed, 0 failures) and the golden
suite (`swift test --filter GoldenTests`, passed, 0 failures, 4 tests); not rerun in the review.
Evidence is regex reading, not measured redaction of custom inputs; the binary was not run (no
standing way to invoke it headlessly here). Known limits in the rule are restated as design, not as
defects. Fake keys in this doc are elided (`sk-Ab3d...`) or replaced with placeholders
(`sk-<redacted-test-string-A>`), as the repo's own tests split them.

**TLDR:** The PR closes the gap it set out to close: a lowercase-word `sk-` key next to a key word is
now redacted. It is safe: the CSS-class veto is preserved for bare classes, placeholders an earlier
rule wrote are spared, and the SECRET rules still take the assignment shape first. It is not a closed
gap: the bare key is still missed by design, the camelCase key-word branch matches any word ending in
`Key`/`Token`/`Secret`/`Password`, the HTML-class-attribute veto is bounded at 60 characters with a
single exact spelling, and no golden case pins either false-positive surface. Verdict: sound with
follow-ups.

## Summary

PR #44 fixes CS-05 gap 5. The `OPENAI_KEY` rule at `Sources/CheapshotPortable/Redaction/Rule.swift:203-207`
(commit `935dbd4a`: `Rule.swift:125-128`) redacts an `sk-` run of 20+ characters, but rejects the run
with `looksLikeHyphenatedWords` (`Validators.swift:282-285`: at least three lowercase hyphen-joined
segments, each of at most 12 letters), the shape of a spinner-kit CSS class
(`.sk-<redacted-test-string-A>`). So a real key in the same shape (`sk-my-super-...-key`)
survived in the file.

The commit adds a second `OPENAI_KEY` rule (current tree `Rule.swift:328-347`, commit `Rule.swift:224-244`),
placed after the SECRET rules and the first `OPENAI_KEY` rule, so the SECRET assignment rules still take
the whole value where they match (`password: "sk-..."`, `api_key = "..."`), and the new rule never cuts
a value they already took short. Its shape is:

- a lookbehind requiring the key to start with `sk-` at a word boundary and NOT be inside an HTML
  class attribute (`(?<!class(?:Name)?=["'][^"'\n]{0,60})`, :346);
- a second lookbehind requiring the key not be directly preceded (within 10 spaces) by a builtin
  placeholder the earlier rules write: `[SECRET]`, `[BASIC_AUTH]`, `[PRIVATE_KEY]`,
  `[AWS_KEY]`, `[ANTHROPIC_KEY]`, `[OPENAI_KEY]`, `[STRIPE_KEY]`, `[TAILSCALE_KEY]`,
  `[ONEPASSWORD_SECRET_KEY]`, `[GOOGLE_API_KEY]`, `[TWILIO_KEY]`, `[SLACK_TOKEN]`, `[NPM_TOKEN]`,
  `[PYPI_TOKEN]`, `[HF_TOKEN]`, `[ONEPASSWORD_TOKEN]`, `[VAULT_TOKEN]`, `[GOOGLE_OAUTH_SECRET]`,
  `[AZURE_CLIENT_SECRET]` (:346). Any other bracketed label is the user's text and counts as a key word;
- a required key word lookbehind (:346): a lowercase word `key`, `api_key`/`master_key`/`access_key`
  and the like (optional `api`/`secret`/`master`/`access`/`private`/`virtual` prefix, case-insensitive),
  `token`/`secret`/`password`/`passwd`/`credential`/`auth`-ish, or a camelCase word ending in
  `Key`/`Token`/`Secret`/`Password` (e.g. `openaiKey`, `openAIKey`), optionally with an `_DEV`-style
  suffix (`_`-led, 1-2 segments, or up to 3 digits), then an optional ` is`, an optional closing quote
  or `]`, 0-10 spaces, an optional `=>`, `:=`, `:` or `=`, 0-10 spaces, an optional `[` and an optional
  opening quote/backtick;
- the `sk-` key itself, with the same optional `proj-|svcacct-|admin-|live-` prefix and the same
  20+ character body as the first rule, but with no validator.

Behavior, from `Golden/cases/64-sk-key-in-key-context.txt` (23 lines, unchanged since the commit) and
`Golden/expected/64-sk-key-in-key-context.txt`:

- A bare lowercase-word key with a key word: redacted, `[OPENAI_KEY]` (lines 1, 6, 7, 8, 9, 10, 11, 13, 20, 21, 22),
  unless the SECRET assignment rule takes it first (`LITELLM_MASTER_KEY=sk-...` → `[SECRET]`, line 2;
  `api_key = "..."` → `[SECRET]`, line 3; `x-api-key: sk-...` → `[SECRET]`, line 4;
  `password: "..."` → `[SECRET]`, line 5;
  `password=hunter2x9 sk-<redacted-test-string-A>` → `password=[SECRET] sk-<redacted-test-string-A>`,
  line 12).
- A bare CSS class with no key word: left alone (lines 14, 15, 17, 18).
- A class inside a class attribute: left alone (line 16, `class="auth sk-..."`).
- A custom property with a hyphen separator: left alone (line 19, `--key-color: sk-...`).
- A bracketed label no builtin writes (`[API_KEY]`, `[TOKEN]`, `[MASTER_KEY]`) counts as a key word,
  line 20, 21, 22.
- A builtin placeholder an earlier rule wrote is spared (line 12).
- A second key on a line after the first: the second is not redacted (line 23:
  `Your key sk-Ab3d... sk-<redacted-test-string-A>` → `Your key [OPENAI_KEY] sk-<redacted-test-string-A>`,
  where `sk-Ab3d...` is a 24-character mixed-case fake key).

The rule is placed after the SECRET rules (`Rule.swift:282-326`) and after the first `OPENAI_KEY` rule
(`Rule.swift:203-207`), so a value the SECRET rules take whole is never cut short here. Its own 100k
perf shapes are in `RedactorTests.swift:245-248` and are pinned
by the `hasSuffix("\nYour key [OPENAI_KEY]")` check at `RedactorTests.swift:332-337`.

Behavior is widening, never narrowing, against main: main spared every lowercase-word `sk-` key
(the first rule's veto) and now spares fewer (only the class contexts the new rule's lookbehinds exclude).

## Correctness risks

1. **Bare lowercase-word keys are still missed without a key word (design, narrowed not closed).**
   `sk-my-super-...-key` alone, or after prose such as `here `, still survives: the first
   rule vetoes the run (`Validators.swift:282-285`) and the new rule has no branch that fires without a
   key word. This is the PR's documented tradeoff (the CSS-class shape must not be redacted), but it
   means a key that appears in a document whose key word is missing (or a key word used in a different
   register, e.g. `line 1 says:`) is not closed by this PR. Severity: known, documented, accepted by the PR.

2. **The camelCase key-word branch matches any word ending in Key/Token/Secret/Password.**
   `[A-Za-z](?:Key|Token|Secret|Password)s?` (`Rule.swift:346`) has no boundary requirement on the left
   beyond one letter, so `monkeyKey sk-<redacted-test-string-A>`, `myKey sk-<redacted-test-string-B>`,
   `deviceSecret sk-...` all count as keys and are redacted, including CSS classes and placeholders (risk 4).
   The comment says the lowercase branch is guarded against a longer word (`monkey` does not count),
   by design, but the camelCase branch is deliberately wider, and neither the CHANGELOG nor the golden
   cases state that. Severity: false-positive surface, low-but-unpinned.

3. **The HTML class-attribute veto is bounded and spelling-exact.**
   `(?<!class(?:Name)?=["'][^"'\n]{0,60})` (`Rule.swift:346`) vetoes a key only when `class="` or
   `class='` (or `className="` / `className='`) appears within 60 non-quote characters before the key.
   Anything else is not spared: a long class list (`class="auth sk-... long list..."` past 60 chars),
   `class = "auth sk-..."` (spaces around `=`), `classList="..."`, a newline inside the attribute
   (whether to spare these is debatable). In those cases a lowercase-word class inside a class
   attribute is redacted when a key word sits right before it: safe direction for secrets, noisy for
   CSS-heavy text. Severity: low, safe direction, undocumented.

4. **The new rule has no validator at all.** Every `sk-` run of 20+ characters after a key word is
   masked (`Rule.swift:346`, `options: []`). That is wider than the first rule, whose only validator is
   the hyphenated-words veto (`Rule.swift:207`). Consequences: a user-written placeholder
   `key sk-your-...-placeholder` is redacted (it is 26 chars, hyphenated lowercase words);
   a real or fake `sk-` string of only lowercase hex and digits (`sk-1234...`, 20+ chars) after a key
   word is masked by the first rule already (it is not hyphenated words, so the veto does not apply),
   so this is at most a duplication of an existing first-rule behavior, except where the
   first rule would veto but the new one does not: a hyphenated, all-lowercase placeholder is never
   masked by rule 1 but is now masked by rule 2, with no placeholder-name guard. Severity: low, accepted
   design, unpinned.

5. **One key per key word on a line.** `key sk-a-... sk-b-...` redacts the first and leaves the second
   (documented in `CHANGELOG.md:189`; the rule consumes one key per key-word lookbehind, `Rule.swift:346`).
   The golden case 64 line 23 covers a mixed key + class pair, not a second real key. Severity:
   documented limit, untested.

6. **The builtin-placeholder guard is name-by-name in a fixed regex.** A future rule added above the
   key-context rule whose name ends in KEY/TOKEN/SECRET/AUTH would not be in the guard and would
   misfire on its own output (`[NEW_NAME] sk-cube-grid-...` would mask the class). `RedactionGapTests.swift:163-168`
   iterates the rules above the key-context rule and asserts each `[NAME] ...` line is unchanged, so a
   new builtin with such a name fails the test (good), but the guard is a test tripwire, not an
   invariant. Severity: low, guarded by the test; worth keeping that test.

7. **Placeholder guard interplay with SECRET output.** A builtin writes `[NAME]` and the rule then reads
   the line. The guard covers the names of every builtin above the rule (`RedactionGapTests.swift:163-168`
   asserts the same). The guard's regex is `(?:SECRET|BASIC_AUTH|PRIVATE_KEY|(?:AWS|ANTHROPIC|OPENAI|STRIPE|TAILSCALE|ONEPASSWORD_SECRET|GOOGLE_API|TWILIO)_KEY|(?:SLACK|NPM|PYPI|HF|ONEPASSWORD|VAULT)_TOKEN|(?:GOOGLE_OAUTH|AZURE_CLIENT)_SECRET)`; any future builtin whose name ends in `_KEY`, `_TOKEN`, `_SECRET` or `_AUTH` (e.g. `OPENAI_KEY` is covered but `GITHUB_TOKEN` would not be) needs a join here: the same tripwire as risk 6. Severity: low.

8. **Key word bounded to ~50 characters of gap.** The lookbehind (`Rule.swift:346`) consumes the key
   word plus optional suffix (max 2×13 = 26), optional `is`, optional quote/bracket, up to 10 spaces, an
   optional separator, up to 10 more spaces, and an optional bracket/quote. A key word further than
   that from the key is not matched. E.g. `key: the value is sk-...` is not masked (no key word
   directly before the key). Severity: known, acceptable.

No path redacts or paints less than main. The CSS-class vetoes survive (bare class, class attribute,
custom property), and the SECRET rules take the assignment shape first, so a value they take whole is
not cut short here.

## Test gaps

1. **The camelCase false-positive surface (risk 2) has no test.** No golden or gap case pins
   `monkeyKey sk-<redacted-test-string-A>` or `myKey sk-<redacted-test-string-B>`. A future edit that
   adds a left-boundary to the camelCase branch would be silently absorbed by a test that only asserts
   `openaiKey` and `liteLLMKey` behavior (golden case 64 lines 10-11).

2. **The HTML class-attribute veto's exact-spelling and 60-char bound (risk 3) is untested.** Golden
   case 64 line 16 is `class="auth sk-<redacted-test-string-C>"` (one exact spelling, 5 chars of gap against the 60-char bound).
   No case for a long class list, `class = "..."` with spaces, or `classList="..."`.

3. **The no-validator surface (risk 4) is untested.** No golden case for a lowercase-word placeholder
   class (`sk-your-...-placeholder`) or an all-lowercase `sk-` run after a key word in prose; no
   golden case for `[KEY] sk-<redacted-test-string-A>` (a user-written bracketed label + a class),
   which the design accepts but no test pins (Golden/cases/64-sk-key-in-key-context.txt).

4. **The one-key-per-key-word limit (risk 5) is undocumented in tests.** Golden case 64 line 23 leaves
   a class, not a second real key, unredacted. No test asserts the second key stays (or the first is
   taken).

5. The class-lookbehind vetoes only above-the-rule builtins, which the gap-5 test proves per-name
   (`RedactionGapTests.swift:163-168`), but the test only uses `sk-<redacted-test-string-A>` as the
   line, which is inside the class-boundary of the veto that matters (a real class, not a placeholder).
   Nothing pins the same line with a 20+-char lowercase-word real key.

## Follow-ups

1. Decide and pin the camelCase false-positive surface: either keep the widened camelCase branch and
   add a case that pins it (e.g. `monkeyKey sk-...`), or narrow it to known-shaped camelCase names
   (`[^A-Za-z](?:openai|open|litellm)?Key`-like). Put the decision in the CHANGELOG gap-5 note.
2. Extend the class-attribute lookbehind to the common spellings (`class = "`, `classList="`) or
   document that only the exact form is spared; either way, raise it beyond 60 chars or pin the bound
   with a golden case.
3. Add a golden case for a lowercase-word placeholder class after a user-written label, and decide
   whether it is masked (current behavior) or spared.
4. Add a golden case for the second key on a line (the one-key-per-key-word limit), so the known
   limit is a pinned expectation.
5. Keep the per-name placeholder-guard test (`RedactionGapTests.swift:163-168`) as the standing check
   for any new builtin above the rule, and add a test that the gap-5 rule still fires after the first
   `OPENAI_KEY` rule on a mixed-line (`Your key sk-Ab3d... sk-...` is covered by golden
   64 line 23 for the class case, not for a second real key).
6. Document the no-validator surface in the CHANGELOG gap-5 note (or add a placeholder-name guard to the
   rule and tighten it).

## Verdict

sound with follow-ups

The rule is correct about what it covers: lowercase-word `sk-` keys after a key word are redacted,
the SECRET rules still win first where they match the assignment shape, bare CSS classes and class
lists stay out via an exact-spelling 60-char lookbehind, and the builtin placeholder guard spares
the builtins' own output. The gaps are the known tradeoffs: bare keys remain missed by design, the
camelCase branch is wider than the examples, the class-attribute veto is exact-spelling and bounded,
and no golden case pins the false-positive surface. None of these is a new redaction hole in the safe
direction; no existing test is hidden, no redaction is lost, and no new rule is weaker than the first
`OPENAI_KEY` rule.
