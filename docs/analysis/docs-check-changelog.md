# Docs check: CHANGELOG Unreleased entries against merged commit subjects

Read-only check for CHE-562. It compares the Unreleased section of `CHANGELOG.md` (lines 5 to 138) with the squash subjects in `git log --oneline origin/main` at `6f0ac742` (no reviewed commit; review pass 2026-12-06 checked every claim against the current tree origin/main 6f0ac742). Nothing else changed. This file is advisory: it reports gaps and contradictions, and edits no source, test or doc file.

Method: every `CHE-####` in the Unreleased text and every `CHE-####` in the commit subjects was extracted, then each unmatched commit was classified by whether it changes what a user sees (`Sources/`, `plugin/hooks/`, `mcp/src/`, `site/`) or only tests, CI or docs. All 346 commits on origin/main were searched, so a ticket whose commit predates the `v0.6.6` release commit (`16a59977`) counts as matched. The Unreleased range is the 124 commits after that tag. Restricting the match to those 124 changes nothing: the only Unreleased tickets that match a subject solely before the tag are CHE-132, CHE-152 and CHE-187, all context references (see Entries matching no commit), so no released ticket is left as an Unreleased entry.

## Summary

- 12 tickets across 8 product commits have no Unreleased entry: CHE-47, CHE-66, CHE-67, CHE-68, CHE-145, CHE-202, CHE-220, CHE-231 and CHE-472 to CHE-475. One more product commit with no CHE number, `08a69f1a`, also has none.
- The largest gap is the `cheapshot redact` engine. Only its PDF half is documented, at `CHANGELOG.md:55` under CHE-13; the image engine (CHE-67, CHE-68), the encoder (CHE-66), the sealed JPEG exit (CHE-145) and the batch CLI (CHE-75) are not.
- Four redaction widenings from PR #203 (CHE-472, CHE-473, CHE-474, CHE-475) have no entry at all, although they close leaks that reached the model.
- No Unreleased entry's own ticket is missing a commit. Four tickets appear only as context references and no commit subject names them: CHE-212, CHE-338, CHE-388 and CHE-482. Their work is in the tree, but a CHE-based match cannot see them.
- Two entries contradict their commit subject: the CHE-75 bullet at `CHANGELOG.md:81` still says `cheapshot redact` is not built, and the CHE-220 reference at `CHANGELOG.md:20` still calls the mask fix a follow-up.
- Four pairs of duplicate Unreleased bullets are present, from the union merge driver (`CHANGELOG.md merge=union` in `.gitattributes`): CHE-94, CHE-174, CHE-199 and CHE-254. Each pair has an older and a newer wording, and both copies are live.
- Covered but unnamed: CHE-79 is described by the CHE-13 PDF bullet at `CHANGELOG.md:55`; CHE-44 is described by the CS-13 text-reader bullet at `CHANGELOG.md:53`. These count as covered because the change is documented, even though the ticket number is absent.
- Excluded as not user-visible: CHE-80 (tests) and CHE-81 (docs measurement) from `218ee3fb`, CHE-69 and CHE-70 (tests), CHE-205, CHE-215, CHE-219 and CHE-326 (tests or comments), CHE-330, CHE-333, CHE-389, CHE-390, CHE-496 and CHE-502 (CI), and CHE-435 to CHE-462 (docs reviews). CHE-48 is CI gating in the same commit as CHE-47.
- Two user-visible commits have no CHE number in subject or body: `b6960e01` (PR #138, the `-h/--help` usage line) and `08a69f1a` (PR #118, listed under Commits with no entry). The `b6960e01` change is in `CHANGELOG.md:76`, which also carries no CHE number, so the CHE-based match cannot see either side.

## Commits with no entry

- **CHE-67, CHE-68** (`218ee3fb`, PR #185). The image half of the redact engine has no entry: `Redact.image`, `Verify.encoded`, `RedactOCR` and the per-file status and exit codes. The same commit's PDF half is at `CHANGELOG.md:55` under CHE-13. User-visible: `cheapshot redact` writes verified image copies. Suggested home: a Changed bullet under Unreleased.
- **CHE-66** (`973bc57e`, PR #160). `ImageEncoder` and `ImageMetadata` (six formats, scrub, self-check and the JPEG seal) land with no entry. Later bullets at `CHANGELOG.md:43` (CHE-465) and `CHANGELOG.md:87` (CHE-183, CHE-200) assume the encoder exists. Suggested home: Changed.
- **CHE-145** (`37e25aa9`, PR #88). `JPEGExit.sealed` now returns only its own encode of the approved canvas, closing the scan-data channel. No entry; `CHANGELOG.md:87` names `JPEGExit.sealed` only as unchanged in the ICC context. Suggested home: Security.
- **CHE-202** (`c4dd2555`, PR #184). `Pipeline.swift` withholds `--json` lines when the raw lines do not split back. No entry; the adjacent CHE-142 bullet at `CHANGELOG.md:80` does not name it. Suggested home: Fixed.
- **CHE-220** (`e6812975`, PR #152). `Masker.swift` clips seen boxes to the image, so the tall 1440 px pages return masked. No entry of its own: `CHANGELOG.md:20` still calls CHE-220 a follow-up, and `CHANGELOG.md:91` and `CHANGELOG.md:92` name it only as context ("follow-up to CHE-220", "the CHE-220 re-read check"). Suggested home: Fixed, with the line 20 sentence corrected.
- **CHE-231** (`3a0c19ee`, PR #157). `cheapshot_ledger` can split savings by session, documented in `mcp/README.md` and the site MCP page. No CHANGELOG entry. Suggested home: Ledger or MCP.
- **CHE-472, CHE-473, CHE-474, CHE-475** (`55092af1`, PR #203). Four redaction widenings: an attached `$`-named curl cookie, a Bearer tail after a placeholder, JSON cookie openings and escaped-quote cookie values. No entry. Suggested home: Security.
- **No ticket** (`08a69f1a`, PR #118). A user-visible redaction fix ("a value with a visible tail after a placeholder is still a secret", F1 of #110): the reference-shape veto now matches only values that are all placeholders. It follows up the CHE-207 misread-GitHub rule, but the CHE-207 entry at `CHANGELOG.md:11` describes only that rule, and no Unreleased bullet names the veto change. Suggested home: a Fixed bullet, with a ticket, or a sentence added to the CHE-207 entry.
- **CHE-47** (`923f4ae4`, PR #182). `Ledger.location` gains the Windows `%LOCALAPPDATA%` rule, the long-path prefix and no force unwrap. No entry; CHE-48 in the same commit is CI gating only. Suggested home: Ledger.

## Entries matching no commit

These are context references inside otherwise matched entries. No Unreleased entry's own ticket is unmatched. Each item below names the commit that carries the reference or the work, from `git log --oneline origin/main`.

- **CHE-212** (`6f0ac742`, PR #216). `CHANGELOG.md:40`, written by `6f0ac742`, cites "the split views of the RTF pass (CHE-212)". No commit subject or body in origin/main names CHE-212 (PR #212, `023a5c4d`, is a PR number, not this ticket). It reads as a reference to earlier work, so no entry is owed; reword it if the ticket number is wrong.
- **CHE-338** (`023a5c4d`, PR #212). `CHANGELOG.md:38` cites "the CHE-338 review of #140". No commit subject names CHE-338; the reference is in `023a5c4d`'s body. It is a review ticket, so no entry is owed; reword it if it should not read as one.
- **CHE-482** (`ef900160`, PR #196). `CHANGELOG.md:46` says the pipe stop "moved to CHE-482". No commit subject names CHE-482; the reference is in `ef900160`'s body. It is an open follow-up, so no entry is owed yet.
- **CHE-388** (`36ba55fe`, PR #195). `CHANGELOG.md:111` says "after CHE-388". No commit subject names CHE-388; the reference is in `36ba55fe`'s body. It is a prior ticket, so no entry is owed.

Four other context tickets named in the Unreleased text match a commit subject and are not listed above: CHE-152 (`5ac96dcb`), CHE-132 (`d9ac040d`) and CHE-187 (`143f96c7`) before `v0.6.6`, and CHE-225 (`c3445821`) inside the Unreleased range.

## Follow-ups

- **CHE-75** (`218ee3fb`, PR #185). `CHANGELOG.md:81` says `cheapshot redact` "is not built yet and points at `cheapshot mask` (exit 2)", but `218ee3fb` wires the batch loop (CHE-75) into the CLI and `CHANGELOG.md:55` says it takes PDFs. Replace the "not built yet" sentence with the batch CLI entry, or drop it.
- **CHE-220** (`e6812975`, PR #152). `CHANGELOG.md:20` says "Masking those pages is follow-up CHE-220", but the commit lands the fix. Add the Fixed entry and rewrite the sentence to say the limit is closed.
- **CHE-254** (`358ae227`, PR #140). Lines 31 and 37 carry the same entry; line 37 is the newer version (last edited by `023a5c4d`, CHE-434), which drops the RTF destination-group limit (`{\*\fldinst AKIA}IOSF...`) that line 31 still lists and CHE-434 at `CHANGELOG.md:38` closed. Keep line 37.
- **CHE-199** (`e6b98f94`, PR #170). Lines 32 and 34 carry the same entry; line 32 is newer (last edited by `ef900160`, CHE-402) and points at the CHE-402 entry for forms that later landed, while line 34 is the original and still lists a quote opened inside the word as a gap. Keep line 32.
- **CHE-94** (`616cd65d`, PR #128). Lines 98 and 99 carry the same entry; line 99 is newer, which moves the savings note to CHE-271. Keep one copy.
- **CHE-174** (`e81b420f`, PR #97). Lines 96 and 104 carry the same entry; line 96 is newer, which mentions CHE-332. Keep one copy.
- **`08a69f1a`** (PR #118). Checked against `CHANGELOG.md:11`: that CHE-207 entry does not cover this commit's veto change, so it is listed under Commits with no entry. Give it a ticket and a Fixed bullet.
- **CHE-201** (`3544e937`, PR #123). The subject says "#109 follow-up" and carries no CHE number, but its body names CHE-201 and `CHANGELOG.md:126` to `CHANGELOG.md:128` cover it. No action; noted so it is not counted as missing.
- **CHE-75** (`2407b93b`, PR #96). The audit P1 commit has no CHE number in its subject. Its user-visible items are filed under CHE-75 and "audit P1 #n" references at `CHANGELOG.md:81` to `CHANGELOG.md:86`. The commit body names CHE-224 and CHE-75; add CHE-224 to those bullets if it is the audit ticket.
