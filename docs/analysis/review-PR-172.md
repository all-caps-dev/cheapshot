# Advisory review: PR #172, Read hook fails closed on jq failures, links and extensionless images (CHE-331, 394, 396, 356, 399, 400)

Reviewed commit: `6bd88713f421a5f41a3e71cc131f776170ae37f5`, "plugin: Read hook fails closed on jq failures, links and extensionless images (CHE-331, 394, 396, 356, 399, 400) (#172)", 2026-12-05.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the squash commit `6bd88713`, its parent, and the files at that commit. The line numbers below hold at `6bd88713`; the hook and its tests have changed in later commits on origin/main, so a citation here is not a current-tree line. In particular PR #206 (`716579e0`) rewrote the link-typing block, and `ask()` now sits at `cheapshot-read.sh:423-429` on `6f0ac742`. Two follow-ups were re-checked there and still stand: `ask()` is still unbuffered (`:423-429`) and `sniff_img` still has no AVIF, JP2 or `heif` magic (`:101-117`); re-check the rest against the current tree before filing them. The focus is whether the change can mask or redact less than before, fail open, or leave a case the new tests do not pin.

## Summary

PR #172 closes several fail-open paths in the Read hook. It has three parts. First, the jq-failure paths: `deny()` now buffers jq and prints a fixed deny when jq fails (`plugin/hooks/cheapshot-read.sh:359-370`, CHE-331); the deny that carries the redacted text after a good read now sends the text to jq on stdin and prints a fixed deny with none of the text if jq still fails (`cheapshot-read.sh:1196-1204`, CHE-394); a jq failure on the path parse, the output-shape check, or the text extract now denies instead of reading as no file_path or empty text (`cheapshot-read.sh:249-256`, `971-990`, CHE-396). Second, link typing: a `.pdf`-named link to any target not named `.pdf` is held to the image rules, with allow hints that name the resolved image (`cheapshot-read.sh:300-334`, CHE-356). Third, extensionless names: a name with no extension whose first bytes are an image magic is sent down the image path (`cheapshot-read.sh:97-112`, `274-277`, CHE-399), and the jq-missing and path-parse-failure branches type the Read without jq, including extensionless images and links (`cheapshot-read.sh:114-221`, CHE-400).

On the focus questions: I found no path where the change masks or redacts less than main. Every edit either adds a deny or widens the set of files that take the redacted path. The one new pass, an extensionless file that is not an image, was already passing before the commit. The redacted text still comes from the binary; the hook only chooses deny or pass, and every widened branch either keeps the redacted text or denies.

The fail-open holes the commit closes are real. A jq failure on the path parse used to read as "no file_path" and exit 0, so the Read ran raw (`cheapshot-read.sh:249-256` before the change). A jq failure on the text extract left the text empty, and one on the shape check took `failed()`, which passes a PDF as pixels outside strict mode (`cheapshot-read.sh:971-990`). The redacted-text deny passed the whole text to jq as an argument, so a large PDF could overflow ARG_MAX, jq never started, and the hook printed nothing (`cheapshot-read.sh:1196-1204`). A `.pdf`-named link to an image got the PDF leniency by its name and could pass the original pixels (`cheapshot-read.sh:318-319`, `622-686`). All of those now deny.

## Correctness risks

1. **The extensionless sniff is narrower than the binary's image types, so some extensionless images can still pass as pixels.** `sniff_img` recognizes PNG, JPEG, GIF87a/89a, RIFF/WEBP, TIFF and the HEIC/HEIF brands `heic`, `heix`, `heim`, `heis`, `hevc`, `hevx`, `hevm`, `hevs`, `mif1`, `msf1` (`cheapshot-read.sh:103-109`). It omits `heif`, a valid HEIF major brand, and `avif`/`avis` and `jp2`/`jpx`, which the parsed path already treats as images when they are link targets (`cheapshot-read.sh:310`, `314`). Read's extensionless sniff was measured only for PNG, JPEG and GIF (`cheapshot-read.sh:90-92`; the CHE-399 CHANGELOG entry names only PNG, JPEG, GIF, WebP, TIFF and HEIC), so whether Read sends an extensionless AVIF or a `heif`-brand HEIF to the model as pixels is unmeasured. If it does, those files pass through the hook unredacted. This is not a regression, since main passed every extensionless name, but it is a hole in the stated goal of CHE-399. Widening the list is safe under the "only widen" rule.

2. **A `.pdf`-named link whose target `readlink -f` cannot name gives an allow hint that names an empty path.** When `readlink -f` fails on a live link, `cheapshot-read.sh:305-306` sets `tgt_img`, but `t` stays empty, and `qp` then quotes the empty `$t` (`cheapshot-read.sh:320`), so the user is told to run `cheapshot allow ''`. The deny itself is correct and fail-closed; only the suggested command is unusable. `with_img_allow` also appends the no-extension note, since `te` is empty (`cheapshot-read.sh:324-333`). Over-deny, not a leak, but a hint the user cannot paste.

3. **`ask()` is still unbuffered, unlike `deny()`.** `deny()` captures jq's reply and prints a fixed deny if jq fails (`cheapshot-read.sh:359-370`), but `ask()` pipes jq straight to stdout and appends a fixed ask on failure (`cheapshot-read.sh:374-380`). In principle a jq that prints part of its reply and then fails can leave the partial JSON plus the fixed JSON on stdout, which is not one object; for jq building one small object this is unlikely, so the risk is mostly theoretical. This fails toward "ask", not pass, so no redaction is lost, but it is the same class of bug CHE-331 fixed in `deny()`. The fix would be to buffer `ask()` the way `deny()` is buffered.

4. **The shape-check comment overstates what takes `failed()`.** The comment at `cheapshot-read.sh:968-970` says only output that is not a JSON object takes `failed()`, but `sc=1` from the shape check (a valid JSON object whose `.results` is not an array) also takes `failed()` (`cheapshot-read.sh:973-983`). For an image that denies, which is safe. For a PDF outside strict mode `failed()` passes it as pixels, which is the preserved old default. The suite pins the image case for a non-array `.results` (`plugin/tests/test-hook.sh:738`) and the PDF pass for non-JSON output (`test-hook.sh:741-742`), but not a PDF with a valid object whose `.results` is not an array. The behaviour is acceptable; the comment is slightly inaccurate and a future reader could mistake the PDF pass for a jq-error path.

5. **A `.pdf`-named link to a `.pdf` target keeps the PDF leniency even when the bytes are an image.** The `pdf:pdf) ;;` branch at `cheapshot-read.sh:308` sets no target flag, so `pdf_name` is set (`cheapshot-read.sh:318-319`) and a failed read passes as pixels outside strict mode. The code comment already names this ("a.pdf can hold a PNG", `cheapshot-read.sh:280-283`), and it is pre-existing, so this is a documented limit rather than a defect introduced here.

## Test gaps

1. **No extensionless AVIF, JP2 or `heif`-brand test.** The extensionless tests cover PNG (`plugin/tests/test-hook.sh:510-518`), JPEG, GIF, WebP, TIFF and HEIC (`test-hook.sh:532`), and the brands `heix`, `hevc`, `hevx`, `mif1`, `msf1` (`test-hook.sh:559-561`). There is no case for an `ftypavif` body or a JPEG 2000 signature-box body, none for the `heif` brand, and none for `heim`, `heis`, `hevm` or `hevs`, which are in the sniff pattern but untested (`cheapshot-read.sh:103-109`). Risk 1 is unpinned.

2. **The `raw_kind` "strictest answer wins" rule is untested.** The comment says every `file_path` string is checked and the strictest answer wins (`cheapshot-read.sh:119-122`, `165-217`), but no test sends two `file_path` keys in one JSON, so a second key hiding or overriding the real one is not pinned.

3. **The no-`readlink` branch in `raw_kind` is untested.** `cheapshot-read.sh:204` denies when `readlink` is not on PATH. The thin-PATH fixture keeps `readlink` (`plugin/tests/test-hook.sh:605`), so that branch never runs in the suite.

4. **A `.pdf`-named link to a `.jp2`/`.avif` target is only partly covered.** The parsed-path test loop uses `scan.jp2` and an extensionless `blob` (`plugin/tests/test-hook.sh:462`), so `pdf:jp2` runs, but the `pdf:avif` branch at `cheapshot-read.sh:310` and the `pdf:heics|ico|icns|psd|tga|exr|dng` branch are untested.

5. **The allow hint for a link whose `readlink` fails is not checked.** The test at `plugin/tests/test-hook.sh:527` asserts a deny, not the hint text, so risk 2 (the empty `cheapshot allow ''`) is unpinned.

6. **A `.pdf`-named link to a non-empty text file is covered only on the binary-failure path.** The suite checks the allow advice for that link under `FAKE_EXIT=1` (`plugin/tests/test-hook.sh:528-531`) and the empty-text case (`test-hook.sh:490-494`), but not a successful read of a non-empty text target, which should still deny with the redacted text (`cheapshot-read.sh:1196-1204`).

7. **The shape-check exits 2 and 3 are not tested distinctly.** The suite covers exit 5 (`plugin/tests/test-hook.sh:1817-1829`) and a kill, exit 137 (`test-hook.sh:1835-1844`), but not a jq system error (2) or compile error (3), which take the second-look path at `cheapshot-read.sh:976-979`.

8. **A `\u` escape in `.cwd` under the jq-failing branch is untested.** The escape test is on `file_path` (`plugin/tests/test-hook.sh:652-653`). `raw_kind` refuses an undecodable `cwd` as an image (`cheapshot-read.sh:186-187`), and that path has no test.

## Follow-ups

1. **Widen `sniff_img` to the image types the parsed path already accepts, or document the limit.** Add `ftypheif`, `ftypavif` and `ftypavis` to the `ftyp` magic list (`cheapshot-read.sh:103-109`). JP2/JPX need a different match: the file opens with the 12-byte JPEG 2000 signature box (`00 00 00 0C 6A 50 20 20 0D 0A 87 0A`), so its `ftyp` box starts at byte 12 and the `jp2 ` brand sits at bytes 20-23, past the 12 bytes `sniff_img` reads (`cheapshot-read.sh:102`); match the signature box at offset 0 instead. Add a test for each. Widening only adds denies, which the rule allows. If the team prefers to leave them out, the CHE-399 CHANGELOG entry already names the covered types, so the limit is at least written down.

2. **Make `qp` fall back to `$cpath` when `$t` is empty.** At `cheapshot-read.sh:320`, use `$cpath` when `tgt_img` is set but `$t` is empty, so the allow hint names a path the user can paste. Add a test that reads the hint on the failing-`readlink` case (`plugin/tests/test-hook.sh:527`).

3. **Buffer `ask()` the way `deny()` is buffered** (`cheapshot-read.sh:374-380`), so a part-way jq failure cannot leave two JSON objects on stdout.

4. **Pin the multi-`file_path` precedence and the no-`readlink` branch** with tests. Both are cheap and turn the comments at `cheapshot-read.sh:119-122` and `204` into tested behaviour.

5. **Cover the `.pdf`-named link to a `.avif`/`.jp2` target and a successful read through a `.pdf`-named link to a non-empty text file.** These exercise the `pdf:avif` branch (`cheapshot-read.sh:310`) and the redacted-text deny for a `tgt_txt` link (`cheapshot-read.sh:1196-1204`).

6. **Decide the extensionless link whose target is named `.pdf` but holds image bytes.** `sniff_img` sets `noext_img` from the bytes while the link block sets `tgt_pdf` from the target's name (`cheapshot-read.sh:274-275`, `300-317`), so both can be set and the hook spends a page probe on a file the binary will read as a PDF and fail. The deny is safe; the probe is wasted. A test would show whether the target name or the bytes should win.

7. **Correct the shape-check comment** at `cheapshot-read.sh:968-970` to say that a valid object with `.results` not an array also takes `failed()`, so the PDF pass on that path is not mistaken for a jq-error path.

## Verdict

sound with follow-ups.

The change closes the fail-open paths it names, and no edit can mask or redact less than main: the jq fallbacks add denies, the link typing moves `.pdf`-named links from the PDF pass to the image deny, and the extensionless sniff only adds intercepts to a set that previously passed whole. The follow-ups are a narrower-than-necessary extensionless sniff (risk 1, the one possible remaining pixel pass, and only if Read sends AVIF or a `heif`-brand HEIF as pixels), one unusable allow hint, an unbuffered `ask()`, and the tests that would pin those.
