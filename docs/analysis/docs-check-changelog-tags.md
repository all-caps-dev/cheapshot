# Docs check: CHANGELOG released sections against git tags and dates

Read-only check for CHE-649, built in a worktree at origin/main `a63fa96d`; current tree origin/main `e5a2ec19`. PRs #229 and #231 added four lines near the top of `CHANGELOG.md`, so every `CHANGELOG.md` line number from 10 on was moved down 4 in review to match `e5a2ec19`; every tag, date and claim below was rechecked there with `git tag`, `git for-each-ref refs/tags` and `git log -1 --format=%ad --date=short <tag>`. It compares each released section of `CHANGELOG.md` with the git tag of the same version and the tag's date. Nothing else changed. This file is advisory: it reports gaps and contradictions, and edits no source, test or doc file.

Method: the released headings at `CHANGELOG.md:147`, `CHANGELOG.md:179`, `CHANGELOG.md:247` and `CHANGELOG.md:275` were read at HEAD. Each tag's object type, tagger date and target commit were read with `git for-each-ref refs/tags` and `git log -1 <tag>^{commit}`. The CHANGELOG heading inside each tag's own tree was read with `git grep -n '^## ' <tag> -- CHANGELOG.md`. The release convention was read at `docs/release.md:27` to `docs/release.md:31`.

## Summary

- Four released sections exist: 0.6.6, 0.6.5, 0.6.0 and 0.5.0 (`CHANGELOG.md:147`, `CHANGELOG.md:179`, `CHANGELOG.md:247`, `CHANGELOG.md:275`). No other released version has a section.
- The four heading dates now in the file match the UTC calendar day of their tag's creation: 0.6.6 on 2026-11-30, 0.6.5 on 2026-11-29, 0.6.0 on 2026-11-26 and 0.5.0 on 2026-11-04. That is the convention stated at `CHANGELOG.md:3` ("Dates are UTC") and required by `docs/release.md:29`.
- One section was undated at release time. The v0.6.0 tag's own tree says `## 0.6.0 (unreleased)` (`v0.6.0:CHANGELOG.md:5`), not the dated heading now at `CHANGELOG.md:247`. The date was added later, as `CHANGELOG.md:235` records ("The 0.6.0 heading got its release date").
- One section did not exist at release time. The v0.5.0 tree has no `CHANGELOG.md` at all; the 0.5.0 section at `CHANGELOG.md:275` was created later, in the v0.6.0 release commit `1c0876ab`.
- Three of the four binary tags (v0.5.0, v0.6.0, v0.6.5) were created in the last hours of the US Eastern day, so their local calendar date is one day earlier than the heading's UTC date. This is not a mismatch under the stated UTC convention, but a reader who prints tag dates in local time will see a one-day gap. v0.6.6 is the exception: it was created at 18:21 Eastern, so local and UTC dates agree.
- Two prerelease tags (v0.5.0-alpha, v0.5.0-rc1) and four mcp tags (mcp-v0.1.1 to mcp-v0.1.4) have no section of their own. The changelog covers cheapshot-mcp (`CHANGELOG.md:3`) but names only 0.1.3 and 0.1.4 inline (`CHANGELOG.md:249`, `CHANGELOG.md:181`, `CHANGELOG.md:151`); it never names cheapshot-mcp 0.1.1 or 0.1.2.
- `docs/release.md` records shipped releases only through 0.6.5 (`docs/release.md:19`). There is no v0.6.6 shipped entry, although `CHANGELOG.md:147` and tag v0.6.6 exist, and `docs/release.md:31` already refers to v0.6.6 in passing.
- The runbook says nothing checks the heading date against the tag (`docs/release.md:29`). This comparison shows the manual step was done for 0.6.5 and 0.6.6 and missed for 0.6.0.

## Versions

Released sections, with the heading at HEAD, the heading inside the tag's own tree, and the tag's dates. Tag and commit times are shown in UTC. `git log -1 --format=%ad --date=short <tag>` peels the tag to its commit and prints the commit's author date in the offset recorded with it (US Eastern, `-0500`, for all four), whatever the reader's time zone, so it prints 2026-11-03 for v0.5.0, 2026-11-25 for v0.6.0, 2026-11-28 for v0.6.5 and 2026-11-30 for v0.6.6. For v0.6.0 and v0.6.5 that one-day gap is the Eastern skew in Mismatch 3; for v0.5.0 the tagged commit is itself dated 2026-11-03 in UTC too, which is Mismatch 4. The tag's own date comes from `git for-each-ref --format='%(taggerdate:short)' refs/tags/<tag>`, which also prints in the recorded Eastern offset.

| Section | Heading at HEAD | Heading at tag tree | Tag | Tag created (UTC) | Tagged commit (UTC) | Verdict |
|---|---|---|---|---|---|---|
| 0.6.6 | `## 0.6.6 (2026-11-30)` at `CHANGELOG.md:147` | `## 0.6.6 (2026-11-30)` at `v0.6.6:CHANGELOG.md:5` | v0.6.6, annotated | 2026-11-30T23:21:06Z | `16a59977`, 2026-11-30T23:20:59Z | date matches the tag and the tag tree |
| 0.6.5 | `## 0.6.5 (2026-11-29)` at `CHANGELOG.md:179` | `## 0.6.5 (2026-11-29)` at `v0.6.5:CHANGELOG.md:5` | v0.6.5, annotated | 2026-11-29T04:29:20Z | `f8f29280`, 2026-11-29T04:29:15Z | date matches the tag and the tag tree |
| 0.6.0 | `## 0.6.0 (2026-11-26)` at `CHANGELOG.md:247` | `## 0.6.0 (unreleased)` at `v0.6.0:CHANGELOG.md:5` | v0.6.0, annotated | 2026-11-26T04:08:35Z | `1c0876ab`, 2026-11-26T04:08:24Z | date matches the tag; the tag tree was undated |
| 0.5.0 | `## 0.5.0 (2026-11-04)` at `CHANGELOG.md:275` | file absent at v0.5.0 | v0.5.0, annotated | 2026-11-04T00:29:34Z | `bff1aa24`, 2026-11-03T21:47:53Z | date matches tag creation; the section postdates the tag |

Tags with no section of their own (a lightweight tag stores no creation time, so for v0.5.0-alpha and v0.5.0-rc1 the "Created" column is the tagged commit's date):

| Tag | Type | Created (UTC) | Target commit (UTC) | Where the changelog names it |
|---|---|---|---|---|
| v0.5.0-alpha | lightweight | 2026-09-13T05:20:23Z | `be05d748` | nowhere |
| v0.5.0-rc1 | lightweight | 2026-10-29T20:41:36Z | `50d8f26f` | nowhere |
| mcp-v0.1.1 | annotated | 2026-11-04T02:43:26Z | `79b86128` | nowhere |
| mcp-v0.1.2 | annotated | 2026-11-21T00:26:38Z | `6d4d7e7b` | nowhere |
| mcp-v0.1.3 | annotated | 2026-11-21T03:13:50Z | `32405ef1` | `CHANGELOG.md:249` (inside 0.6.0) |
| mcp-v0.1.4 | annotated | 2026-11-29T05:28:24Z | `7a08144c` | `CHANGELOG.md:181` and `CHANGELOG.md:151` |

The 0.6.5 section says there is no 0.6.1 release (`CHANGELOG.md:183`), and no `v0.6.1` tag exists. That claim holds.

## Mismatches

1. **v0.6.0 was tagged with an undated heading.** The tag's tree reads `## 0.6.0 (unreleased)` at `v0.6.0:CHANGELOG.md:5`, while the heading at HEAD is `## 0.6.0 (2026-11-26)` at `CHANGELOG.md:247`. The runbook step that should have dated it before tagging is `docs/release.md:29`, and the later fix is recorded at `CHANGELOG.md:235`. The tag's UTC date (2026-11-26T04:08:35Z) does match the heading date, so the value is right; only the tree at the tag was wrong.
2. **v0.5.0 has no CHANGELOG.md in its tree.** `git show v0.5.0:CHANGELOG.md` fails with "path 'CHANGELOG.md' exists on disk, but not in 'v0.5.0'". The 0.5.0 section at `CHANGELOG.md:275` to `CHANGELOG.md:277` was written later, in commit `1c0876ab` ("Release v0.6.0"), which is also the commit that added the file. The runbook records the v0.5.0 tag at `docs/release.md:9` and the 2026-11-04 ship date at `docs/release.md:5`, so the section is retroactive rather than false, but nothing in the file says so.
3. **Local-date and UTC-date skew.** v0.5.0, v0.6.0 and v0.6.5 were tagged between 19:29 and 23:29 US Eastern, which is after midnight UTC. A reader who lists tagger dates (`git for-each-ref --format='%(taggerdate:short)' refs/tags`), which print in the recorded Eastern offset, sees 2026-11-03, 2026-11-25 and 2026-11-28, one day before the headings at `CHANGELOG.md:275`, `CHANGELOG.md:247` and `CHANGELOG.md:179`. `git log` shows the same three days for the tagged commits; for v0.6.0 and v0.6.5 that is the same skew, but for v0.5.0 the commit is dated 2026-11-03 in UTC as well (Mismatch 4). The stated convention at `CHANGELOG.md:3` and `docs/release.md:29` makes the headings correct, so this is a presentation trap, not a date error.
4. **The 0.5.0 heading matches the tag object, not the tagged commit.** The heading says 2026-11-04 (`CHANGELOG.md:275`), which is the tag creation date (2026-11-04T00:29:34Z). The tagged commit `bff1aa24` is dated 2026-11-03T21:47:53Z. `docs/release.md:9` says the release was "tagged at `bff1aa2`", so the commit is right and the date follows the tag, but a reader who dates a release by its commit date sees a one-day gap.
5. **mcp-v0.1.1 and mcp-v0.1.2 are not mentioned anywhere.** The file claims to cover cheapshot-mcp (`CHANGELOG.md:3`), but the first two mcp tags have no section and no inline mention. The later mcp tags are covered inline: 0.1.3 at `CHANGELOG.md:249`, 0.1.4 at `CHANGELOG.md:181` and `CHANGELOG.md:151`. The inline claims agree with the tags: mcp-v0.1.3 was created 2026-11-21, before v0.6.0; mcp-v0.1.4 was created 2026-11-29T05:28:24Z, about 59 minutes after v0.6.5, which matches "released after the binary" at `CHANGELOG.md:181`.
6. **The prerelease tags have no changelog coverage.** v0.5.0-alpha (2026-09-13) and v0.5.0-rc1 (2026-10-29) have no section, and no CHANGELOG.md existed at either tag. `docs/release.md:31` says a prerelease tag gets a GitHub release but never touches the tap, so this is expected, but the file never says the prereleases are out of scope.
7. **The release runbook has no v0.6.6 shipped entry.** Its shipped records stop at v0.6.5 (`docs/release.md:19` to `docs/release.md:25`). v0.6.6 is tagged, and `CHANGELOG.md:147` documents it, but `docs/release.md` has no line for its tag commit, workflow run or tap result. `docs/release.md:31` already names v0.6.6 in the tap rule, so the omission reads as a gap rather than an intentional cutoff.

## Follow-ups

- **Add a mechanical date check.** `docs/release.md:29` says "Nothing checks this date against the tag". A script that reads the newest `## X.Y.Z (YYYY-MM-DD)` from `CHANGELOG.md` and compares it with the tag's UTC date, run on tag push, would have caught the undated v0.6.0 tree. Suggested home: `scripts/`, wired into the release workflow described at `docs/release.md:31`.
- **Record v0.6.6 in the runbook.** Add a "v0.6.6 shipped 2026-11-30" block after `docs/release.md:25`, with tag `16a59977`, the tag creation time, and the release workflow result, matching the v0.6.5 block at `docs/release.md:23`.
- **Mark the 0.5.0 section as retroactive.** Add one sentence under `CHANGELOG.md:277` saying the file was created in the v0.6.0 release commit, so a reader does not expect to find it at the v0.5.0 tag. The runbook evidence is at `docs/release.md:9`.
- **Cover or explicitly exclude mcp-v0.1.1 and mcp-v0.1.2.** Either add short entries for them or add a sentence near `CHANGELOG.md:3` saying mcp versions are documented only from 0.1.3 onward. The later inline mentions are at `CHANGELOG.md:151`, `CHANGELOG.md:181` and `CHANGELOG.md:249`.
- **Show UTC tag times in the runbook.** The shipped headings at `docs/release.md:5`, `docs/release.md:14` and `docs/release.md:19` already carry the UTC day (2026-11-04, 2026-11-26, 2026-11-29, the tag's UTC date, not its Eastern one), but say nothing about the time zone. Adding the UTC timestamp, or the word UTC (the convention at `CHANGELOG.md:3`), heads off the one-day skew described in Mismatch 3.
- **Decide whether prerelease tags need coverage.** If they stay out of scope, say so once, near `docs/release.md:31`, so the missing sections for v0.5.0-alpha and v0.5.0-rc1 read as policy rather than a gap.
