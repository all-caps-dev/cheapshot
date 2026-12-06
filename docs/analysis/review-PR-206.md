# Advisory review: PR #206, Read hook gates every ImageIO image type (CHE-464)

Reviewed commit: `716579e0` (squash of PR #206), current tree `6f0ac742`. Read-only review; no source or test file was changed.

## Summary

The commit widens the Read hook's extension gate from ten image names plus pdf to every name ImageIO decodes on macOS, adds the same set to `cheapshot allow`'s `strippedExtensions`, and fails closed on the new names: a decode failure points at `cheapshot --text` (`plugin/hooks/cheapshot-read.sh:713-723`), and a no-text result under a newly gated name is denied instead of passing the raw bytes (`plugin/hooks/cheapshot-read.sh:1139-1153`). It also types a symlink by its target so an older name linking to a newly gated type loses the photo pass-through (`plugin/hooks/cheapshot-read.sh:353-366`). Tests added: a gate loop over the new names (`plugin/tests/test-hook.sh:58-67`), the photo pass-through pins (`plugin/tests/test-hook.sh:783-801`), the no-text deny (`plugin/tests/test-hook.sh:802-823`), the refused plain entry (`plugin/tests/test-hook.sh:825-835`), the decode-failure branch (`plugin/tests/test-hook.sh:1061-1074`), the link typing (`plugin/tests/test-hook.sh:1075-1098`), an AVIF allow round-trip and a list parity test (`Tests/CheapshotCLITests/StripMetadataTests.swift:213-277`).

On the review's three questions:

- Can it mask or redact less than main? No. The gate at `plugin/hooks/cheapshot-read.sh:290-297` is a strict superset of main's ten names plus pdf; the only pass-through removed is the older-name photo pass for a link whose target is a newly gated type (`plugin/hooks/cheapshot-read.sh:353-366`), which is stricter. `allow`'s list (`Sources/CheapshotCLI/Runner.swift:344-352`) is a superset too, and `allow` still fails closed when the copy cannot be made (`Sources/CheapshotCLI/Runner.swift:373-375`).
- Can it fail open? No new fail-open path found. New names deny on a decode failure and on a no-text result in every mode; the ten older names and the PDF pass-through are unchanged.
- Does it leave cases the tests do not pin? Yes, two message-level defects in the new deny branches and several list-maintenance gaps, below.

Evidence run: the original author reported that `swift test --filter 'StripMetadataTests.testStrippedExtensionsCoverImageIOAndMatchTheReadHook'` passed on macOS 27.2; this check did not rerun it, so treat the list parity as reported, not re-measured here.

## Correctness risks

1. A `.pdf`-named link to a newly gated image that reads blank is denied with the wrong type and a looping allow hint. For `doc.pdf -> shot.avif` with an OCR-blank result, `ext` is `pdf`, `older_type` is empty, and `tgt_img` is set, so the deny at `plugin/hooks/cheapshot-read.sh:1139-1151` fires with `type_ext=pdf` and a `qpath` built from `$cpath` (the `.pdf` name) at `plugin/hooks/cheapshot-read.sh:1145`. The user is told "Read shows a .pdf file as raw bytes", but the binary reads this link as an image (the CHE-356 comment at `plugin/hooks/cheapshot-read.sh:309-314`), and what Claude Code's Read shows for a .pdf-named link to an image was not measured in this commit, so the type wording is unsupported and the deny may be over-strict. Worse, `cheapshot allow doc.pdf` writes a plain entry because pdf is not in `strippedExtensions` (`Sources/CheapshotCLI/Runner.swift:362`), and the hook refuses a plain entry for a `tgt_img` link (`plugin/hooks/cheapshot-read.sh:881`); then `with_img_allow` (`plugin/hooks/cheapshot-read.sh:370`) appends "the allow command above names the image itself", which is false because the command names the `.pdf`. The next Read adds the `nt_stale` note claiming the entry came from an older binary (`plugin/hooks/cheapshot-read.sh:1149`), also false. The deny itself is safe (fails closed); the advice can send the user in a circle.

2. An extensionless image that reads blank is now denied where main passed it through, and the message is malformed. `noext_img` is set for a name with no extension whose bytes sniff as an image (`plugin/hooks/cheapshot-read.sh:276-282`), `ext` is empty so `older_type` stays empty (`plugin/hooks/cheapshot-read.sh:300`), and a blank OCR result reaches the new deny at `plugin/hooks/cheapshot-read.sh:1139`. `type_ext` is empty, so the user message reads "shows a . file as raw bytes" (`plugin/hooks/cheapshot-read.sh:1151`), while Read sniffs such a name and sends pixels, not raw bytes (the CHE-399 comment at `plugin/hooks/cheapshot-read.sh:276-280`). The `cheapshot allow` advice then writes a plain entry (no extension is not in `strippedExtensions`, `Sources/CheapshotCLI/Runner.swift:362`), which the hook refuses (`plugin/hooks/cheapshot-read.sh:881`), and `nt_stale` again blames an older binary (`plugin/hooks/cheapshot-read.sh:1149`) rather than the missing extension. `with_img_allow` does add the correct copy-to-.png hint (`plugin/hooks/cheapshot-read.sh:379`), so the user can recover, but the deny is needlessly strict and the wording is wrong.

3. The link-target arms are a third hand-maintained copy of the type list and the parity test does not check them. `plugin/hooks/cheapshot-read.sh:332-351` lists the same types again for `tgt_img`/`tgt_pdf` typing, and `plugin/hooks/cheapshot-read.sh:300` and `:364` carry a separate older-name list. `testStrippedExtensionsCoverImageIOAndMatchTheReadHook` compares only the gate list and `raw_kind`'s pattern against `strippedExtensions` (`Tests/CheapshotCLITests/StripMetadataTests.swift:258-276`). A future type added to the gate but omitted from the `*:x` arms falls to `*) tgt_txt=1` (`plugin/hooks/cheapshot-read.sh:350`), mislabelling an image-named link to that type as text; omitted from a `pdf:x` arm it falls to `pdf:*) tgt_img=1 tgt_txt=1` (`plugin/hooks/cheapshot-read.sh:341`), which still sets `tgt_img`, so the damage is confined to wording.

4. Known limits carried over from main, not regressions. `.jfif` is left out because its UTType is dynamic (`plugin/hooks/cheapshot-read.sh:290-297`, `CHANGELOG.md:132`, `plugin/skills/cheapshot/SKILL.md:20-23`), and names ImageIO types as images but cannot decode (`.xbm`, `.ai`, `.qoi`) still pass through (`plugin/hooks/cheapshot-read.sh:284-286`). If Claude Code's Read shows any of those as raw bytes rather than pixels, EXIF and GPS strings reach the model unredacted, exactly as on main. SVG is correctly excluded (`plugin/hooks/cheapshot-read.sh:288-289`); it carries no EXIF or GPS block.

5. The decode-failure branch is reachable and its match string is right. `Sources/CheapshotCLI/Runner.swift:667-672` prints exactly `cheapshot: cannot read <path>` for an image the decoder cannot open, so the `-qxF` test at `plugin/hooks/cheapshot-read.sh:715` matches the real binary, not only the fake one the test uses. The `-z "$older_type"` guard at `plugin/hooks/cheapshot-read.sh:713` also sends an older-name link to a newly gated type down the `--text` advice, which is the correct route there. No risk.

## Test gaps

1. No test for a blank OCR result on a `.pdf`-named link to a newly gated image (`tgt_img`). `plugin/tests/test-hook.sh:453-471` cover a binary failure, a missing binary, a spent budget and a plain allow entry, but never `FAKE_RAW` with an empty result, so the wrong `.pdf` wording and the looping allow hint from risk 1 are unpinned.

2. No test for a blank OCR result on an extensionless image (`noext_img`). `plugin/tests/test-hook.sh:524-538` cover only failures and the budget; the new deny's empty `$type_ext` wording and its over-strictness (risk 2) are unpinned.

3. Only one link direction is pinned. `plugin/tests/test-hook.sh:1075-1082` test an older name linking to a newly gated type; a newly gated name linking to an older type (`shot.avif -> shot.jpg`) that reads blank is not tested, and that case denies because `older_type` is never set for the newer name (`plugin/hooks/cheapshot-read.sh:300`). The behaviour is safe but unstated.

4. `allow`'s new types are checked by set membership, not by an actual copy. `Tests/CheapshotCLITests/StripMetadataTests.swift:227-236` assert only that each extension is in `strippedExtensions`; the AVIF round-trip at `Tests/CheapshotCLITests/StripMetadataTests.swift:213-226` is the only new type that proves `Masker.strippedPNG` succeeds and the copy holds no metadata (`Sources/CheapshotCore/Mask/Masker.swift:61-65`). If ImageIO lists a type it cannot actually decode, `allow` fails closed ("nothing was allowed", `Sources/CheapshotCLI/Runner.swift:375`), which is safe, but the no-text deny's allow advice would fail for that type and nothing would catch it.

5. The parity test parses the hook by exact strings. `Tests/CheapshotCLITests/StripMetadataTests.swift:258-259` split on `case "$ext" in\n` and `  *) exit 0 ;;`, and `:268-269` on `case "$rk_e" in\n` and `      ''|pdf) ;;`. Reindenting those lines, or adding another `case "$ext" in` earlier in the hook, breaks the test or silently parses the wrong block. It works today (the run above passed) but is brittle.

6. The missing-jq runtime path for a new name is not exercised. `plugin/tests/test-hook.sh:58-67` run the gate loop with the real jq present; the no-jq deny for an `.avif` or a raw is covered only indirectly by the Swift equality on `raw_kind`'s pattern (`Tests/CheapshotCLITests/StripMetadataTests.swift:268-276`), not by a hook run with jq removed.

7. The `.jfif` and undecodable-name limits (risk 4) have no test because they are Claude Code behaviour, not hook behaviour. A follow-up measurement, not a code test, is the right pin.

## Follow-ups

- In the no-text deny and the decode-failure deny, build the allow and `--text` paths with `qp()` (`plugin/hooks/cheapshot-read.sh:369`) instead of `$cpath` (`plugin/hooks/cheapshot-read.sh:1145`, `plugin/hooks/cheapshot-read.sh:721`), so a `tgt_img` link names the image, matching every other deny in the file.
- Exclude `noext_img` and `tgt_img` from the new no-text deny at `plugin/hooks/cheapshot-read.sh:1139`, or give them their own wording: Read shows both as pixels, so the "raw bytes with its metadata" reason does not apply, and main passed a blank photo through.
- Fix the `nt_stale` note (`plugin/hooks/cheapshot-read.sh:1149`): a refused plain entry also comes from an extensionless name or a `.pdf`-named link to an image (`plugin/hooks/cheapshot-read.sh:881`), not only from an older binary. Name the actual cause, or reuse the hints `with_img_allow` already has (`plugin/hooks/cheapshot-read.sh:370-379`).
- Extend `testStrippedExtensionsCoverImageIOAndMatchTheReadHook` to the link-target arms (`plugin/hooks/cheapshot-read.sh:332-351`) and the older-name list (`plugin/hooks/cheapshot-read.sh:300`, `:364`), so a type added to the gate cannot be missed in the typing block.
- Add one `allow` round-trip per writer family among the new types (JPEG 2000, PSD, one camera raw), not only AVIF, and keep the set-membership loop for the rest.
- Make the hook parser in `Tests/CheapshotCLITests/StripMetadataTests.swift:258-276` less positional, for example by matching the whole case block on a marker comment, so a reindent does not break it.
- Measure what Claude Code's Read does with `.jfif`, `.xbm`, `.ai` and `.qoi` (pixels or raw bytes) and record the answer beside the exclusion comment at `plugin/hooks/cheapshot-read.sh:284-289`; if any is raw bytes, gate it.

## Verdict

sound with follow-ups

The gate is a strict superset of main's, `allow` strips the same set and still fails closed, and no new fail-open path was found. The two new deny branches mis-word, and in two narrow cases (an extensionless image, and possibly a `.pdf`-named link to an image) over-deny, the no-text deny, so those messages and the link-arm parity test are the follow-ups; none of them lets a pixel through that main kept out.
