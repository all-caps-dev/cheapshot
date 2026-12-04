# Review of PR #136: invisible format characters in file names (CHE-138)

Advisory review of squash commit `0072ec9`, merged. No source or test file was changed by this
review. Read with `git log -p -1 0072ec9` and checked against the current tree at `e6b98f94`, which
includes the later CHE-274 flag change. `cheapshot redact` is not wired yet: on `e6b98f94` it
exits 2 with "redact is not available yet" before any naming runs, so every risk below is latent
until the batch loop (CHE-75) lands.

**Scope.** The refusal set in `OutputNaming.isBadName` and `OutputNaming.containsRefusedCharacter`,
the CLI checks for `--out-dir` and file names in `Options.swift`, the collision key `fold`, and the
tests added. Focus: whether an accepted invisible format character can let a file name mislead, and
whether every control and bidi character is still refused.

**TLDR:** Every control character and every bidi override and isolate is still refused; the accepted
format characters can change how a name looks on screen but not which file it is, and the collision
key keeps them from planning two outputs onto one name. The follow-ups are a weaker last wall in
`Redact.publish`, an untested `--out-dir` asymmetry for U+2028 and U+2029, a claimed-name prediction
that APFS can contradict, and missing tests for U+061C and for the full accepted set through the CLI.

## Summary

At `0072ec9`, `Options.swift` stops using `CharacterSet.controlCharacters` for `--out-dir` and file
names and calls `OutputNaming.containsRefusedCharacter` instead (Options.swift:513-515, 591-593).
`OutputNaming.containsRefusedCharacter` refuses C0, DEL and C1 (0x00 to 0x1F, 0x7F to 0x9F), the
bidi overrides and isolates (U+202A to U+202E, U+2066 to U+2069), the deprecated format controls
(U+206A to U+206F) and the tag block (U+E0000 to U+E007F) (OutputNaming.swift:143-145, 148-156 at
`0072ec9`). `isBadName` uses the same per-scalar rule and adds the structural names and separators
(OutputNaming.swift:124-134 at `0072ec9`). `fold` now drops default-ignorable characters before NFC
and case folding (OutputNaming.swift:202-207 at `0072ec9`). The tests pin the refused ranges, the
accepted scalars, the fold and the CLI paths (OptionsTests.swift:472-530; OutputNamingTests.swift:575-674
at `0072ec9`). The CHANGELOG entry is accurate about the set and the failure direction
(CHANGELOG.md:33 at `0072ec9`).

The first focus question, whether an accepted invisible format character can let a file name mislead:
yes, but only in bounded, display-level ways. The direction marks U+200E, U+200F and U+061C are
accepted, and they can move the neutral characters and digits next to them on screen
(OutputNaming.swift:121-123 at `0072ec9`). A name that mixes Hebrew or Arabic with a trailing number
can therefore display the number on the other side of the run, while the bytes on disk are correct.
Zero-width characters (U+200B to U+200D, U+2060 to U+2064, U+FEFF, U+00AD and the other accepted
Default_Ignorable Cf scalars) can make two byte-different names look identical in a report, but `fold`
drops them, so the plan joins the two names and never plans two outputs onto one name
(OutputNaming.swift:202-207 at `0072ec9`). The output name keeps the character, so the files still
differ by it, and under suffix the second name shows a visible `-2`. That holds only for the
Default_Ignorable ones: Unicode excludes some Cf scalars from Default_Ignorable_Code_Point, such as the
interlinear annotation controls U+FFF9 to U+FFFB, the Egyptian hieroglyph format controls from
U+13430, and the prepended concatenation marks (U+0600 to U+0605, U+06DD, U+070F, U+110BD and
others). Those are accepted and `fold` keeps them, so `a.png` and `a\u{FFF9}.png` get two keys and
two outputs with no `-2`. They are two files on APFS and HFS+ alike, so nothing is overwritten, but
two names that can look alike in a report stay apart. No accepted character can reorder a whole run or hide text: that is
what the refused overrides, isolates, deprecated controls and tag characters do.

The second focus question, whether every control and bidi character is still refused: every control
character is refused (OutputNaming.swift:150 at `0072ec9`), and every bidi override and isolate is
refused (OutputNaming.swift:151 at `0072ec9`). The three bidi marks (U+061C, U+200E, U+200F) are
accepted by design, so "every bidi character" is not literally true; the overrides and isolates are
all refused, and the marks cannot reorder a whole run. The commit subject says "refuse only controls
and bidi", which is looser than the code and the CHANGELOG, both of which say "bidi overrides and
isolates" (OutputNaming.swift:112-123 at `0072ec9`; CHANGELOG.md:33 at `0072ec9`).

The tag-block refusal at `0072ec9` also refuses the England, Scotland and Wales flag emoji, which are
U+1F3F4 plus tag characters; the commit documents this as a known limitation and says it fails
closed (OutputNaming.swift:116-118 at `0072ec9`). The current tree removes that limitation: it accepts
well-formed RGI flag tag sequences and keeps the tag block in `fold` (OutputNaming.swift:116-118,
165-183, 243-250; OutputNamingTests.swift:652-668), so a name holding one of those flags is now accepted by the redact parser (redact itself still exits 2).

## Correctness risks

1. **`Redact.publish` still refuses only Cc, so the last wall is weaker than the new rule (low today,
   medium when redact is wired).** `Redact.checkName` (Publish.swift) accepts every format character, including a
   bidi override, an isolate and a tag character, because its check is
   `generalCategory == .control` (Publish.swift:256-263, especially 261). The planner refuses those
   names first, and nothing in Sources calls `Redact.publish` yet, so no current path reaches it
   with one, but publish is public and its comment
   calls itself rule 23 at the last step. Failure scenario: a caller passes a final URL whose name is
   `invoice\u{202E}gnp.png` straight to `Redact.publish`; checkName accepts it, the file lands with
   the override in its name, and the report line reads differently from the bytes. The fix is cheap:
   `CheapshotCore` depends on `CheapshotPortable` (Package.swift:23-25) and re-exports it
   (Exports.swift:3), so checkName can call `OutputNaming.containsRefusedCharacter`
   (OutputNaming.swift:143-145 at `0072ec9`).

2. **Accepted direction marks can move digits and neutrals on screen (low).** U+200E, U+200F and
   U+061C are accepted (OutputNaming.swift:121-123, 148-156 at `0072ec9`). Failure scenario: a name
   that mixes Hebrew text with a trailing number and an RLM can display the number on the wrong side
   of the run in the per-file report or JSON, while the path bytes are correct. This is the intended
   trade-off of Ryan's pick A and the source says so; the only cost is that a reader can misread the
   display order, never the file identity.

3. **The fold's superset drop can claim or fail names APFS keeps apart (low).** `fold` drops every
   Default_Ignorable scalar (OutputNaming.swift:202-207 at `0072ec9`), and the comment calls that a
   superset of the HFS+ ignore list that "only costs an extra -2" (OutputNaming.swift:199-201 at
   `0072ec9`). That holds under suffix, but not under skip and error. Failure scenario: inputs
   `a.png` and `a\u{FEFF}.png` into one `--out-dir` under skip; the plan returns a write and a
   `.claimed` (OutputNamingTests.swift:666-672 at `0072ec9`), because the keys fold together, but
   APFS keeps the two output names apart, so publish's exact-name clash check finds the second name
   free and writes it (Publish.swift:147-148). Measured on an APFS volume: with `a-redacted.png`
   present, `a\u{FEFF}-redacted.png`, `a\u{200C}-redacted.png` and `a\u{200B}-redacted.png` all
   report as not existing. The `Planned.claimed` doc says publish will find the name taken and skip
   the row (OutputNaming.swift:42-48 at `0072ec9`; the row is appended at OutputNaming.swift:402-403
   at `0072ec9`, 445-446 in the current tree), which is not true on APFS. The same superset drop can also fail a row as `collides_with_input` when its base output is a
   distinct name on APFS (OutputNamingTests.swift:656-659 at `0072ec9`). Nothing is overwritten and
   publish is the authority, so this is a report and dry-run accuracy risk, not a redaction failure.

4. **`--out-dir` accepts U+2028 and U+2029 while a file name refuses them (low, pre-existing).**
   `containsRefusedCharacter` does not refuse the line and paragraph separators
   (OutputNaming.swift:143-145 at `0072ec9`), while `isBadName` does (OutputNaming.swift:130 at
   `0072ec9`). Failure scenario, once redact is wired (today `redact` is refused at `Options.swift:190` before this parser runs):
   `redact --out-dir "/tmp/out\u{2028}" a.png` passes the CLI guard
   (Options.swift:513-515 at `0072ec9`) and the `wrote:` line contains a raw U+2028; some viewers
   treat it as a line break, so the line can look split. It cannot inject an ASCII newline, so this
   is a display risk, not a forgery. Main had the same asymmetry, since `CharacterSet.controlCharacters`
   also omits Zl and Zp.

5. **The error text names the wrong reason for the deprecated controls (nit).** A name holding
   U+206A to U+206F fails with "must not contain control characters, bidi overrides or tag
   characters" (Options.swift:514, 592 at `0072ec9`), and the tests assert that wording
   (OptionsTests.swift:504-506 at `0072ec9`). Failure scenario: a user with U+206A in a name is told
   the name holds a control character, a bidi override or a tag character, none of which it
   holds, and has to guess which rule fired.

## Test gaps

1. **U+061C is accepted by the code but absent from every test.** The source says the direction marks
   U+200E, U+200F and U+061C are accepted (OutputNaming.swift:122 at `0072ec9`), but the accepted
   list has only U+200E and U+200F (OutputNamingTests.swift:602-603 at `0072ec9`), the fold list has
   the same two (OutputNamingTests.swift:645-646 at `0072ec9`), and the CLI accepted cases are only
   U+200C, U+200D and U+FEFF (OptionsTests.swift:513-530 at `0072ec9`). A change that starts refusing
   U+061C would pass every test.

2. **The `--out-dir` and file-name walls differ on U+2028 and U+2029, and no test pins the
   difference.** `isBadName` refuses them (OutputNaming.swift:130 at `0072ec9`) but
   `containsRefusedCharacter` does not (OutputNaming.swift:143-145 at `0072ec9`), so the CLI accepts
   them in `--out-dir` (Options.swift:513-515 at `0072ec9`). The CLI control test uses only C0 and C1
   scalars (OptionsTests.swift:472-479 at `0072ec9`), and the portable tests exercise the separators
   through `isBadName`, not through `containsRefusedCharacter` (OutputNamingTests.swift:84, 327 at
   `0072ec9`).

3. **No exhaustive Cc sweep.** The refusal ranges are exhaustive by construction
   (OutputNaming.swift:150 at `0072ec9`), but the tests sample eight scalars for the CLI
   (OptionsTests.swift:472-479 at `0072ec9`) and a short list for the planner
   (OutputNamingTests.swift:84 at `0072ec9`). A test that walks 0x00 to 0x1F and 0x7F to 0x9F would
   pin "every control character" rather than a sample.

4. **Accepted Cf reaches `containsRefusedCharacter` only through three scalars.** The CLI tests cover
   U+200C, U+200D and U+FEFF (OptionsTests.swift:513-530 at `0072ec9`). U+200B, U+200E, U+200F,
   U+00AD and U+2060 are exercised through `isBadName` and `outputName`
   (OutputNamingTests.swift:601-611 at `0072ec9`), not through `containsRefusedCharacter`, which is
   the function the CLI calls (Options.swift:513, 591 at `0072ec9`). At `0072ec9` both functions call
   `isRefusedScalar`, but that boundary is exactly where CHE-274 later split the rule
   (OutputNaming.swift:149-155, 186-194 in the current tree), so a divergence for one of those
   scalars would not be caught.

5. **The publish wall has no case for a bidi override or a tag character.** `Redact.checkName`
   refuses only Cc (Publish.swift:256-263), and PublishTests has no case that passes it a name with
   an override or a tag. The gap is latent while the planner is the only caller, but it is the test
   that would catch the inconsistency in risk 1.

6. **The fold test does not sweep Default_Ignorable.** The list covers eleven scalars
   (OutputNamingTests.swift:645-646 at `0072ec9`) but omits Default_Ignorable scalars such as
   U+061C, U+034F, U+180B to U+180F, U+FE00 to U+FE0E, U+1D173 to U+1D17A and U+1BCA0 to U+1BCA3. A sweep over the property would pin the whole drop,
   including the scalars that are accepted but never tested.

7. **The flag limitation is asserted as a whole-block refusal, so the flag case itself is not
   exercised at `0072ec9`.** The tag test walks every scalar of the block and expects all refused
   (OutputNamingTests.swift:624-639 at `0072ec9`), which is correct for that commit and leaves the
   England, Scotland and Wales flags untested until CHE-274 adds them in the current tree
   (OutputNamingTests.swift:652-668). This is a gap in coverage, not a bug in #136.

## Follow-ups

1. Make `Redact.checkName` use the same refused set as the planner, or duplicate the ranges, and add
   a PublishTests case for a bidi override and a tag character (Publish.swift:256-263;
   OutputNaming.swift:143-145 at `0072ec9`; Package.swift:23-25; Exports.swift:3). Do this before the
   redact command is wired, since publish is the last wall.
2. Decide whether `--out-dir` should refuse U+2028 and U+2029 like a file name does. If yes, extend
   `containsRefusedCharacter`; if no, document the asymmetry in the comment (OutputNaming.swift:130,
   143-145 at `0072ec9`; Options.swift:513-515 at `0072ec9`).
3. Revisit the fold's superset drop for skip and error: either narrow it to the HFS+ list, or have the
   CLI treat publish as the authority and not report `.claimed` as a final outcome
   (OutputNaming.swift:42-48, 199-207, 402-403 at `0072ec9`; OutputNamingTests.swift:656-672 at
   `0072ec9`; Publish.swift:147-148).
4. Fix the error wording so the deprecated format controls are named, or fold them into a single
   "invisible or control characters" phrase, and update the test that pins it (Options.swift:514, 592
   at `0072ec9`; OptionsTests.swift:504-506 at `0072ec9`).
5. Add U+061C to the accepted and fold tests, add an exhaustive Cc sweep, and exercise every accepted
   scalar through the CLI parser (OutputNaming.swift:122, 150 at `0072ec9`;
   OutputNamingTests.swift:602-603, 645-646 at `0072ec9`; OptionsTests.swift:472-479, 513-530 at
   `0072ec9`).
6. Consider refusing `\`, `:` and the separators at the positional guard as well, so a file name that
   `isBadName` will refuse is a usage error at parse time rather than a later `bad_name`. The guard
   checks the whole positional string, not the last path component, so the `\` and `:` checks must
   run on `lastPathComponent` only; on the whole string they would refuse valid paths such as
   `/tmp/run-12:30/shot.png` whose name `isBadName` accepts. U+2028 and U+2029 can stay whole-path.
   This is pre-existing and out of scope for #136 (Options.swift:591-593 at `0072ec9`;
   OutputNaming.swift:128-130 at `0072ec9`).
7. No action on the flag limitation: the current tree already fixes it (OutputNaming.swift:116-118,
   165-183, 243-250; OutputNamingTests.swift:652-668).

## Verdict

**sound with follow-ups.** The change widens what is accepted in a bounded way and never redacts
less: every control character and every bidi override and isolate is still refused, and the accepted
format characters can only change the display of a name or, for the Default_Ignorable ones, be
folded away for collision detection, so no accepted character can plan two outputs onto one file or
forge a line. The follow-ups are a
weaker last wall in publish, an untested `--out-dir` asymmetry, a claimed-name prediction that APFS
can contradict, and coverage for U+061C and the full accepted set; none of them is a reason to revert
`0072ec9`, and the publish wall is the one to close before redact is wired.
