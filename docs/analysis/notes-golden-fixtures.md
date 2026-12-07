# Golden fixtures: what is committed and what the tests pin

Advisory notes, read-only pass. No fixture, test or source file was changed. The fixture tree was
listed and the tests that name it were read in full. Nothing here was produced by running a test.
Scope: written against base `a63fa96d`; checked again in review on the current tree, origin/main
`e5a2ec19` (161 files, every size below unchanged). Line numbers are at `e5a2ec19`.

The card names `Tests/CheapshotCoreTests/Golden`, but the tree actually lives at
`Tests/CheapshotPortableTests/Golden`, beside `GoldenTests.swift` in the same target. The notes
below use the real path.

## Summary

The Golden tree holds 161 files: 70 redaction inputs under `cases/`, 70 matching expected outputs
under `expected/`, 19 files across six rules-file scenarios under `rules/`, one checked-in PDF,
and the folder README. `GoldenTests.swift` is the main consumer. It compares every case to its
expected text, enforces unique `NN-` numbers, proves every built-in rule fires somewhere, and
proves the join marker is load-bearing. Two neighbouring suites reuse the same cases:
`RedactorTests` re-runs them inside code fences, and `GoldenRulesTests` re-runs them under several
rules files and drives the `rules/` scenarios. Two flat-PDF tests pin the checked-in PDF.

`testGoldenCases` fails on drift in either direction: a redactor change that hides less, or
more, than the committed expected text fails until a maintainer rewrites that expected file. The
PR review workflow names the Golden tree as security-sensitive
(`.github/workflows/claude-review.yml:39-40`), so such a rewrite is meant to get a close look.
The marker convention keeps whole secret-shaped strings out of the committed tree: 28 of the 70
cases carry it, and no expected file or rules file does.

TLDR: the fixtures pin exact redactor output, the marker convention and a full rule-coverage
requirement, and every one of them is read by a named test.

## Fixtures

Every row is one file. Sizes are bytes as committed. Test names are abbreviated with this legend:

| Label | Test |
|---|---|
| G1 | `GoldenTests.testGoldenCases` |
| G2 | `GoldenTests.testGoldenCaseNumbersAreUnique` |
| G3 | `GoldenTests.testEveryBuiltInRuleHasAGoldenCase` |
| G4 | `GoldenTests.testJoinMarkerIsStripped` |
| R1 | `RedactorTests.testBuiltinsRedactTheSameAcrossFences` |
| GR1 | `GoldenRulesTests.testGoldenCasesUnchangedWithNoFileArrayFileOrEmptyObject` |
| GR2 | `GoldenRulesTests.testRulesCases` |
| F1 | `FlatPDFWriterTests.testTwoPageFixtureIsByteIdentical` |
| F2 | `FlatPDFCheckTests.testCheckedInFixturePasses` |

"name only" means the test reads the directory listing or filename, not the file body.

### Top level

| File | Bytes | Read by |
|---|---|---|
| README.md | 1668 | no test; documentation for the marker and numbering rules |

### cases/

Every case body is read by G1, G3 and R1, and by GR1 as part of its baseline sweep. G2 reads
every case filename only. Case 36 is also read by G4. Outside the test suite,
`scripts/check-golden-numbers.sh` reads the case filenames in CI
(`.github/workflows/ci.yml:291-293`) to catch a number clash against a newer main.

| File | Bytes | Read by |
|---|---|---|
| cases/01-aws-key.txt | 39 | G1, G3, R1, GR1; G2 name only |
| cases/02-github-pat.txt | 47 | G1, G3, R1, GR1; G2 name only |
| cases/03-openai-project-key.txt | 56 | G1, G3, R1, GR1; G2 name only |
| cases/04-anthropic-key.txt | 46 | G1, G3, R1, GR1; G2 name only |
| cases/05-slack-token.txt | 31 | G1, G3, R1, GR1; G2 name only |
| cases/06-jwt.txt | 93 | G1, G3, R1, GR1; G2 name only |
| cases/07-private-key.txt | 32 | G1, G3, R1, GR1; G2 name only |
| cases/08-bearer.txt | 45 | G1, G3, R1, GR1; G2 name only |
| cases/09-email.txt | 29 | G1, G3, R1, GR1; G2 name only |
| cases/10-email-plus-subdomain.txt | 24 | G1, G3, R1, GR1; G2 name only |
| cases/11-ssn.txt | 16 | G1, G3, R1, GR1; G2 name only |
| cases/12-card-luhn-valid.txt | 25 | G1, G3, R1, GR1; G2 name only |
| cases/13-card-luhn-invalid.txt | 25 | G1, G3, R1, GR1; G2 name only |
| cases/14-phone-parens.txt | 20 | G1, G3, R1, GR1; G2 name only |
| cases/15-routing-aba-valid.txt | 18 | G1, G3, R1, GR1; G2 name only |
| cases/16-routing-bad-checksum.txt | 18 | G1, G3, R1, GR1; G2 name only |
| cases/17-ipv4.txt | 23 | G1, G3, R1, GR1; G2 name only |
| cases/18-ipv4-invalid-octet.txt | 20 | G1, G3, R1, GR1; G2 name only |
| cases/19-absolute-path.txt | 48 | G1, G3, R1, GR1; G2 name only |
| cases/20-git-sha.txt | 48 | G1, G3, R1, GR1; G2 name only |
| cases/21-url.txt | 81 | G1, G3, R1, GR1; G2 name only |
| cases/22-epoch-survives.txt | 11 | G1, G3, R1, GR1; G2 name only |
| cases/23-bank-acct-cue.txt | 14 | G1, G3, R1, GR1; G2 name only |
| cases/24-bank-account-cue.txt | 22 | G1, G3, R1, GR1; G2 name only |
| cases/25-micr-routing-then-account.txt | 23 | G1, G3, R1, GR1; G2 name only |
| cases/26-cleanshot-filename.txt | 40 | G1, G3, R1, GR1; G2 name only |
| cases/27-build-number-survives.txt | 29 | G1, G3, R1, GR1; G2 name only |
| cases/28-elapsed-ns-survives.txt | 21 | G1, G3, R1, GR1; G2 name only |
| cases/29-token-catchall-and-hashes.txt | 171 | G1, G3, R1, GR1; G2 name only |
| cases/30-multi-line-mixed.txt | 101 | G1, G3, R1, GR1; G2 name only |
| cases/31-digit-only-email.txt | 27 | G1, G3, R1, GR1; G2 name only |
| cases/32-iban.txt | 28 | G1, G3, R1, GR1; G2 name only |
| cases/33-bearer-wrapped.txt | 90 | G1, G3, R1, GR1; G2 name only |
| cases/34-anthropic-admin-and-oauth.txt | 196 | G1, G3, R1, GR1; G2 name only |
| cases/35-openai-svcacct-gitlab.txt | 115 | G1, G3, R1, GR1; G2 name only |
| cases/36-stripe-keys.txt | 174 | G1, G3, G4, R1, GR1; G2 name only |
| cases/37-slack-webhook.txt | 143 | G1, G3, R1, GR1; G2 name only |
| cases/38-discord-webhook.txt | 163 | G1, G3, R1, GR1; G2 name only |
| cases/39-npm-pypi-hf.txt | 209 | G1, G3, R1, GR1; G2 name only |
| cases/40-tailscale.txt | 265 | G1, G3, R1, GR1; G2 name only |
| cases/41-onepassword.txt | 247 | G1, G3, R1, GR1; G2 name only |
| cases/42-google.txt | 114 | G1, G3, R1, GR1; G2 name only |
| cases/43-twilio-azure.txt | 100 | G1, G3, R1, GR1; G2 name only |
| cases/44-url-creds.txt | 167 | G1, G3, R1, GR1; G2 name only |
| cases/45-basic-auth.txt | 77 | G1, G3, R1, GR1; G2 name only |
| cases/46-key-value-secrets.txt | 280 | G1, G3, R1, GR1; G2 name only |
| cases/47-key-value-guards.txt | 233 | G1, G3, R1, GR1; G2 name only |
| cases/48-product-key.txt | 84 | G1, G3, R1, GR1; G2 name only |
| cases/49-iban-spaced-and-bad.txt | 78 | G1, G3, R1, GR1; G2 name only |
| cases/50-intl-phone.txt | 59 | G1, G3, R1, GR1; G2 name only |
| cases/51-pgp-openssh-private-key.txt | 74 | G1, G3, R1, GR1; G2 name only |
| cases/52-secret-key-scope.txt | 210 | G1, G3, R1, GR1; G2 name only |
| cases/53-secret-quoted-and-symbols.txt | 284 | G1, G3, R1, GR1; G2 name only |
| cases/54-iban-trailing-and-alnum-tail.txt | 142 | G1, G3, R1, GR1; G2 name only |
| cases/55-url-creds-and-intl-phone.txt | 240 | G1, G3, R1, GR1; G2 name only |
| cases/56-token-short-lengths.txt | 428 | G1, G3, R1, GR1; G2 name only |
| cases/57-url-creds-empty-user.txt | 159 | G1, G3, R1, GR1; G2 name only |
| cases/58-cli-flags-and-aligned.txt | 557 | G1, G3, R1, GR1; G2 name only |
| cases/59-cookies.txt | 436 | G1, G3, R1, GR1; G2 name only |
| cases/60-code-false-positives.txt | 238 | G1, G3, R1, GR1; G2 name only |
| cases/61-secret-after-empty-field.txt | 410 | G1, G3, R1, GR1; G2 name only |
| cases/62-url-creds-long-and-json.txt | 990 | G1, G3, R1, GR1; G2 name only |
| cases/63-cookie-empty-pairs.txt | 516 | G1, G3, R1, GR1; G2 name only |
| cases/64-sk-key-in-key-context.txt | 1188 | G1, G3, R1, GR1; G2 name only |
| cases/65-cookie-malformed-segments.txt | 722 | G1, G3, R1, GR1; G2 name only |
| cases/66-vault-tokens.txt | 424 | G1, G3, R1, GR1; G2 name only |
| cases/67-ip-addresses.txt | 1054 | G1, G3, R1, GR1; G2 name only |
| cases/68-placeholder-head-quoted-tail.txt | 590 | G1, G3, R1, GR1; G2 name only |
| cases/69-bearer-base64.txt | 824 | G1, G3, R1, GR1; G2 name only |
| cases/70-secret-named-in-prose.txt | 2498 | G1, G3, R1, GR1; G2 name only |

### expected/

Every expected body is read by G1 and R1. G3 reads the expected directory listing only, to
prove the case and expected name sets match. Case 36 is also read by G4.

| File | Bytes | Read by |
|---|---|---|
| expected/01-aws-key.txt | 28 | G1, R1; G3 name list only |
| expected/02-github-pat.txt | 19 | G1, R1; G3 name list only |
| expected/03-openai-project-key.txt | 28 | G1, R1; G3 name list only |
| expected/04-anthropic-key.txt | 16 | G1, R1; G3 name list only |
| expected/05-slack-token.txt | 14 | G1, R1; G3 name list only |
| expected/06-jwt.txt | 6 | G1, R1; G3 name list only |
| expected/07-private-key.txt | 14 | G1, R1; G3 name list only |
| expected/08-bearer.txt | 24 | G1, R1; G3 name list only |
| expected/09-email.txt | 20 | G1, R1; G3 name list only |
| expected/10-email-plus-subdomain.txt | 8 | G1, R1; G3 name list only |
| expected/11-ssn.txt | 10 | G1, R1; G3 name list only |
| expected/12-card-luhn-valid.txt | 12 | G1, R1; G3 name list only |
| expected/13-card-luhn-invalid.txt | 25 | G1, R1; G3 name list only |
| expected/14-phone-parens.txt | 13 | G1, R1; G3 name list only |
| expected/15-routing-aba-valid.txt | 18 | G1, R1; G3 name list only |
| expected/16-routing-bad-checksum.txt | 18 | G1, R1; G3 name list only |
| expected/17-ipv4.txt | 17 | G1, R1; G3 name list only |
| expected/18-ipv4-invalid-octet.txt | 20 | G1, R1; G3 name list only |
| expected/19-absolute-path.txt | 48 | G1, R1; G3 name list only |
| expected/20-git-sha.txt | 48 | G1, R1; G3 name list only |
| expected/21-url.txt | 81 | G1, R1; G3 name list only |
| expected/22-epoch-survives.txt | 11 | G1, R1; G3 name list only |
| expected/23-bank-acct-cue.txt | 17 | G1, R1; G3 name list only |
| expected/24-bank-account-cue.txt | 21 | G1, R1; G3 name list only |
| expected/25-micr-routing-then-account.txt | 22 | G1, R1; G3 name list only |
| expected/26-cleanshot-filename.txt | 40 | G1, R1; G3 name list only |
| expected/27-build-number-survives.txt | 29 | G1, R1; G3 name list only |
| expected/28-elapsed-ns-survives.txt | 21 | G1, R1; G3 name list only |
| expected/29-token-catchall-and-hashes.txt | 122 | G1, R1; G3 name list only |
| expected/30-multi-line-mixed.txt | 81 | G1, R1; G3 name list only |
| expected/31-digit-only-email.txt | 17 | G1, R1; G3 name list only |
| expected/32-iban.txt | 12 | G1, R1; G3 name list only |
| expected/33-bearer-wrapped.txt | 69 | G1, R1; G3 name list only |
| expected/34-anthropic-admin-and-oauth.txt | 44 | G1, R1; G3 name list only |
| expected/35-openai-svcacct-gitlab.txt | 48 | G1, R1; G3 name list only |
| expected/36-stripe-keys.txt | 90 | G1, G4, R1; G3 name list only |
| expected/37-slack-webhook.txt | 73 | G1, R1; G3 name list only |
| expected/38-discord-webhook.txt | 59 | G1, R1; G3 name list only |
| expected/39-npm-pypi-hf.txt | 78 | G1, R1; G3 name list only |
| expected/40-tailscale.txt | 151 | G1, R1; G3 name list only |
| expected/41-onepassword.txt | 127 | G1, R1; G3 name list only |
| expected/42-google.txt | 65 | G1, R1; G3 name list only |
| expected/43-twilio-azure.txt | 48 | G1, R1; G3 name list only |
| expected/44-url-creds.txt | 148 | G1, R1; G3 name list only |
| expected/45-basic-auth.txt | 59 | G1, R1; G3 name list only |
| expected/46-key-value-secrets.txt | 147 | G1, R1; G3 name list only |
| expected/47-key-value-guards.txt | 233 | G1, R1; G3 name list only |
| expected/48-product-key.txt | 68 | G1, R1; G3 name list only |
| expected/49-iban-spaced-and-bad.txt | 45 | G1, R1; G3 name list only |
| expected/50-intl-phone.txt | 41 | G1, R1; G3 name list only |
| expected/51-pgp-openssh-private-key.txt | 28 | G1, R1; G3 name list only |
| expected/52-secret-key-scope.txt | 206 | G1, R1; G3 name list only |
| expected/53-secret-quoted-and-symbols.txt | 229 | G1, R1; G3 name list only |
| expected/54-iban-trailing-and-alnum-tail.txt | 48 | G1, R1; G3 name list only |
| expected/55-url-creds-and-intl-phone.txt | 222 | G1, R1; G3 name list only |
| expected/56-token-short-lengths.txt | 364 | G1, R1; G3 name list only |
| expected/57-url-creds-empty-user.txt | 132 | G1, R1; G3 name list only |
| expected/58-cli-flags-and-aligned.txt | 408 | G1, R1; G3 name list only |
| expected/59-cookies.txt | 170 | G1, R1; G3 name list only |
| expected/60-code-false-positives.txt | 231 | G1, R1; G3 name list only |
| expected/61-secret-after-empty-field.txt | 328 | G1, R1; G3 name list only |
| expected/62-url-creds-long-and-json.txt | 309 | G1, R1; G3 name list only |
| expected/63-cookie-empty-pairs.txt | 330 | G1, R1; G3 name list only |
| expected/64-sk-key-in-key-context.txt | 800 | G1, R1; G3 name list only |
| expected/65-cookie-malformed-segments.txt | 486 | G1, R1; G3 name list only |
| expected/66-vault-tokens.txt | 146 | G1, R1; G3 name list only |
| expected/67-ip-addresses.txt | 735 | G1, R1; G3 name list only |
| expected/68-placeholder-head-quoted-tail.txt | 186 | G1, R1; G3 name list only |
| expected/69-bearer-base64.txt | 434 | G1, R1; G3 name list only |
| expected/70-secret-named-in-prose.txt | 1873 | G1, R1; G3 name list only |

### rules/

All 19 files are read by GR2, which loads `rules.json`, `input.txt` and `expected.txt` from each
scenario directory and passes `preset.txt` as a `--preset` override when it exists.

| File | Bytes | Read by |
|---|---|---|
| rules/01-one-preset/rules.json | 41 | GR2 |
| rules/01-one-preset/input.txt | 134 | GR2 |
| rules/01-one-preset/expected.txt | 132 | GR2 |
| rules/02-two-names-off/rules.json | 46 | GR2 |
| rules/02-two-names-off/input.txt | 134 | GR2 |
| rules/02-two-names-off/expected.txt | 114 | GR2 |
| rules/03-group-off/rules.json | 48 | GR2 |
| rules/03-group-off/input.txt | 134 | GR2 |
| rules/03-group-off/expected.txt | 112 | GR2 |
| rules/04-custom-rule-off/rules.json | 179 | GR2 |
| rules/04-custom-rule-off/input.txt | 134 | GR2 |
| rules/04-custom-rule-off/expected.txt | 98 | GR2 |
| rules/05-user-preset/rules.json | 113 | GR2 |
| rules/05-user-preset/input.txt | 134 | GR2 |
| rules/05-user-preset/expected.txt | 114 | GR2 |
| rules/06-preset-override/rules.json | 113 | GR2 |
| rules/06-preset-override/input.txt | 134 | GR2 |
| rules/06-preset-override/expected.txt | 114 | GR2 |
| rules/06-preset-override/preset.txt | 13 | GR2 |

### pdf/

| File | Bytes | Read by |
|---|---|---|
| pdf/flat-two-page.pdf | 2405 | F1, F2 |

## What each assertion pins

### GoldenTests

`testGoldenCases` pins the exact redacted text for all 70 cases. It reads the case directory,
requires at least 70 `.txt` files, removes the join marker, trims one trailing newline from both
sides, and asserts string equality for every case. Any change to redactor output for any case
fails here with the case name in the message. The minimum is deliberate: two PRs that each add a
case and each raise an exact count would conflict, so the count is a floor instead.

`testGoldenCaseNumbersAreUnique` pins the fixture naming convention: every case must start with
two or more ASCII digits, followed by `-`, followed by a name, and no two cases may share a
number. It is the only Swift test that catches two PRs adding the same `NN`, which git merges
without a conflict; in CI, `scripts/check-golden-numbers.sh` also checks against a newer main
(`.github/workflows/ci.yml:291-293`, see cases/ above).

`testEveryBuiltInRuleHasAGoldenCase` pins rule coverage. It requires the case and expected
filename lists to match exactly, runs the redactor over every assembled case, unions the rule
counts from the redactor's own report, and asserts that no name in `RuleCatalog.names` is missing.
Because it reads the report rather than the expected text, a tag typed into an input or an orphan
expected file cannot stand in for a real match.

`testJoinMarkerIsStripped` pins the marker convention on one case, 36. It asserts the committed
case contains the marker, that redacting the marked text does not equal the expected output, and
that redacting the assembled text does. This proves the marker is load-bearing rather than
decorative, so a future loader that forgets to strip it fails loudly.

### RedactorTests

`testBuiltinsRedactTheSameAcrossFences` pins that wrapping every line of every case in a code
fence does not change the output or the rule counts. It removes the fence lines from the result
and compares to the expected text, and compares the report to the report from the unfenced input.

### GoldenRulesTests

`testGoldenCasesUnchangedWithNoFileArrayFileOrEmptyObject` pins that rules-file v2 changes nothing
for callers who do not use it. It runs all cases under no file, an empty array, an array with a
custom rule that matches nothing, an empty object, and an explicit everything object, and asserts
each output equals the baseline redactor's output. It also asserts none of those selections is
weakened, and requires at least 64 cases, a stale floor from when rules v2 merged.

`testRulesCases` pins the six rules scenarios by exact directory name. For each it loads
`rules.json` in strict mode, applies the optional preset override, and asserts the redacted
`input.txt` equals `expected.txt`. It then re-runs with the `allRules` policy and asserts the
output equals a plain redactor carrying only the file's custom rules.

### Flat PDF tests

`FlatPDFWriterTests.testTwoPageFixtureIsByteIdentical` pins the exact bytes of the checked-in PDF.
The test writes the fixed two-page document and compares it byte for byte with
`pdf/flat-two-page.pdf`. With `CHEAPSHOT_WRITE_FIXTURES=1` it rewrites the fixture and fails on
purpose so the new bytes get reviewed.

`FlatPDFCheckTests.testCheckedInFixturePasses` pins that the same file passes the PDF structure
checker with no findings.

### What is not pinned

- The README's claim that expected files never contain the marker is true today (no expected or
  rules file carries it), but no test asserts it. Only case 36 is checked.
- The marker is proved load-bearing for case 36 only. G1 already checks every case's expected
  output against the assembled text, but no test checks that the other 27 marked cases fail with
  the marker left in, so a marker placed where it splits nothing would go unnoticed.
- The rules `input.txt` files are all the same size, but nothing asserts they share content.

## Follow-ups

1. Fix the stale comment at `Tests/CheapshotPortableTests/GoldenRulesTests.swift:24`: it says
   `GoldenTests` pins the exact count, but `testGoldenCases` uses a minimum of 70
   (`Tests/CheapshotPortableTests/GoldenTests.swift:26`). Low: comment only.
2. Raise the 64-case floor at `Tests/CheapshotPortableTests/GoldenRulesTests.swift:26` to 70, or
   drop it and rely on G1's floor, so the two floors cannot drift apart. Low: G1 already guards
   deletion.
3. Add a check that no file under `expected/` or `rules/` contains the join marker, making the
   README claim (`Golden/README.md`, "`expected/` files never contain the marker") enforced
   rather than trusted. Low: true today.
4. Generalise `testJoinMarkerIsStripped` (`Tests/CheapshotPortableTests/GoldenTests.swift:81`)
   to every case that contains the marker (28 today), not only case 36. Low.
5. No change needed to the G1 floor: it equals the case count today (70), so a deleted case
   fails now, and the comment at `Tests/CheapshotPortableTests/GoldenTests.swift:23-25` already
   says to raise it when a new case should be guarded against deletion.
6. The card's path reference should say `Tests/CheapshotPortableTests/Golden`; the fixture tree
   is not under `CheapshotCoreTests`.
