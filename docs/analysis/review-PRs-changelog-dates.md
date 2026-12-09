# Review: PRs #70 and #240 changelog release dating (advisory)

Advisory review of two merged changelog-date commits in `CHANGELOG.md`: PR #70 (commit `f8f29280`, "release: date 0.6.5") and PR #240 (commit `14aabec8`, "Date 0.7.0 in the changelog (2026-12-08)"). Read-only; this file edits no source, test or doc other than itself. The tag-versus-heading method is already laid out in `docs/analysis/docs-check-changelog-tags.md` and is cited rather than repeated here. Line numbers are anchored at this branch's base, origin/main `2fa5326`. Both headings are correct against their tags. No further change is required by this review.

## Summary

- PR #70 gives the 0.6.5 section its release date, and PR #240 gives the 0.7.0 section its release date. Each dated heading matches the UTC calendar day of its git tag. That is the convention stated at `CHANGELOG.md:3` ("Dates are UTC") and required by `docs/release.md:41`.
- For both PRs the heading flips from `(unreleased)` to a dated form, the same step `docs/analysis/docs-check-changelog-tags.md` records for the earlier releases.
- PR #240 carries one extra non-date edit in the same commit: the PR-range tail in the 0.7.0 body moves from `#228` to `#232`. It is a content refresh, not a dating change, and does not affect the heading.
- For both, the US Eastern calendar day of the commit is one day earlier than the UTC day printed in the heading (Nov 28 vs Nov 29; Dec 7 vs Dec 8). This is the presentation trap named as Mismatch 3 in `docs/analysis/docs-check-changelog-tags.md`, not a date error.

## What changed

Each item shows the `CHANGELOG.md` heading line before the commit, after the commit, and the git tag date the heading must match. Tag and commit times are in UTC.

PR #70 (`f8f29280`), section 0.6.5:

- Before: `## 0.6.5 (unreleased)` (at `f8f29280^:CHANGELOG.md:5`)
- After: `## 0.6.5 (2026-11-29)` (now at `CHANGELOG.md:190`)
- Should match: tag `v0.6.5`, created `2026-11-29T04:29:20Z`; its tagged commit `f8f29280` is dated `2026-11-29T04:29:15Z`. Both fall on UTC day 2026-11-29, so the heading matches.

PR #240 (`14aabec8`), section 0.7.0:

- Before: `## 0.7.0 (unreleased)` (at `14aabec8^:CHANGELOG.md:5`)
- After: `## 0.7.0 (2026-12-08)` (now at `CHANGELOG.md:16`)
- Should match: tag `v0.7.0`, created `2026-12-08T00:21:30Z`; its tagged commit `14aabec8` is dated `2026-12-08T00:21:02Z`. Both fall on UTC day 2026-12-08, so the heading matches. The same commit also edits the 0.7.0 body PR-range tail from `#228` to `#232`.

`git for-each-ref --format='%(refname:short) %(creatordate:iso-strict)' refs/tags` and `git log -1 --format=%cI <commit>` give the times above; both print in the recorded US Eastern offset (`-05:00`), converted to UTC here. Each tag points at the dating commit itself (`git rev-list -n1 v0.6.5` is `f8f29280`, `git rev-list -n1 v0.7.0` is `14aabec8`), so the tagged tree already carries the dated heading, unlike v0.6.0 (Mismatch 1 in `docs/analysis/docs-check-changelog-tags.md`). That doc documents the same peel-and-compare method.

## Risks

- Low. Both headings match their tags on the UTC day, which is the stated convention. No contradiction with the tag objects.
- The one-day skew between the Eastern commit day and the UTC heading day can read as a mismatch to anyone who prints tag dates in local time. Mismatch 3 in `docs/analysis/docs-check-changelog-tags.md` explains it; the headings stay correct.
- The extra body edit bundled into PR #240 means that commit is not purely a dating step, unlike PR #70. Nothing breaks, but a reader diffing "the date PRs" sees two lines in #240 and one in #70.

## Test coverage

- No new tests. Both commits touch only `CHANGELOG.md`, which is data, not code.
- The existing checks still apply. The date-heading-versus-tag comparison is `docs/analysis/docs-check-changelog-tags.md`; the broader changelog content check is `docs/analysis/docs-check-changelog.md`. The tags doc already lists 0.6.5 in its Versions table ("date matches the tag and the tag tree"); this review reuses its method and adds 0.7.0 from PR #240, which postdates it.
- Verify for this doc: the file is non-empty, holds the five `## ` sections, names both `#70` and `#240`, and has a `## Risks` heading.

## Follow-ups

- None blocking. Both dates are correct and need no edit.
- Optional: the mechanical date check suggested in `docs/analysis/docs-check-changelog-tags.md` (Follow-ups, first bullet) is still not built; `docs/release.md:41` still says "nothing checks the CHANGELOG date against the tag". Both dates here are right only because the tag went out the same UTC day by hand.
