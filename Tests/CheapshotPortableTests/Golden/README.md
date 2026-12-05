# Golden redaction cases

Each `cases/NN-name.txt` is fed to the redactor and the result is compared with
`expected/NN-name.txt` by `GoldenTests.swift`.

## The join marker `⟦⟧`

Some cases hold fake but realistic secrets (Stripe, Slack, GitLab, 1Password and
similar). Committed whole, they trip secret scanners such as gitleaks and GitHub
push protection. So inside each such token the input file carries the marker
`⟦⟧` (U+27E6 U+27E7), for example `sk_li⟦⟧ve_...` or `hooks.sl⟦⟧ack.com`.

- The test loader deletes every `⟦⟧` from an input before redacting, so the
  redactor always sees the full realistic string.
- `expected/` files never contain the marker; they hold the redacted output.
- `testJoinMarkerIsStripped` checks that a marked case fails with the marker
  left in and passes once it is removed.

When adding a case with a secret-shaped token, put `⟦⟧` inside the token, then
check with `gitleaks dir Tests/CheapshotPortableTests/Golden`.

## Numbering

Take the next free number. `testGoldenCaseNumbersAreUnique` fails when two cases share a
number, which happens when two open PRs each add the same `NN` (git merges them with no
conflict). The PR that merges main second renumbers its case, in both `cases/` and `expected/`.
GitHub does not rerun a PR's CI when main moves, so a green PR can still clash. Right before
merging a PR that adds a case, check out the PR's current head and run
`git fetch origin main && scripts/check-golden-numbers.sh`:
it rebuilds the file list the merge would produce and fails on a shared number (CHE-390).
`testGoldenCases` checks a minimum case count, so adding a case needs no count edit.
