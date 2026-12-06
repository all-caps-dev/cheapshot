# Docs check: plugin hook README against the hook script (CHE-563)

## Summary

`plugin/hooks/README.md` does not exist at origin/main (6f0ac742). `git log --all -- plugin/hooks/README.md` is empty, and `plugin/hooks/` holds only `cheapshot-read.sh`, `cheapshot-warm.sh`, `hooks.json` and `warm-up.png`. The hook-facing README text is in three tracked files: the root `README.md` (the "Claude Code" section, README.md:75-84), the docs page `site/src/content/docs/claude-code.md`, and the plugin skill doc `plugin/skills/cheapshot/SKILL.md`. Below, "README" means one of those three, cited by file:line; every item also cites `plugin/hooks/cheapshot-read.sh` by line. This is a read-only, advisory check: no source, test or doc file changed. No reviewed commit: the review pass (2026-12-06) checked the claims against the current tree origin/main 6f0ac742.

TLDR: the hook docs understate the hook; the script does more than any README says, and several README statements are now wrong.

The script is stricter and more detailed than the READMEs. The largest gaps are link-target typing, the extensionless-image sniff, the jq parse-failure deny, the newer-type blank-image deny, the allow-entry copy redirect, and the error-detail and success-line wording. The three READMEs also disagree with each other on the intercepted type list and on what a PDF over 20 pages does. Review note: several "contradicts" items below are exceptions the same docs page already states in another section (strict mode, custom rules); those are marked as overstated, and the real contradictions are items 1, 2, 8 and 9, plus the link-target cases in 5 and 6.

## Script behaviour the README omits

1. **Extensionless image sniffing.** The hook types a Read with no extension by its magic bytes and sends it down the image path, so a PNG, JPEG, GIF, HEIC or raw file named `blob` is redacted, not passed as pixels. README: site/src/content/docs/claude-code.md:30-31 and plugin/skills/cheapshot/SKILL.md:117-122 list intercepted types by extension only. Script: cheapshot-read.sh:101-116 (`sniff_img`), 204-207 (raw fallback), 281-282 (`noext_img`).

2. **Link targets decide the policy.** An image-named link to a PDF is read as a PDF (page probe, PDF budget, page-range deny on a timeout); a `.pdf`-named link to an image gets image rules, and an allow made through the `.pdf` name is refused; a `.pdf`-named link to a text file is denied when the text is empty. README: claude-code.md:30-31 and SKILL.md:117-122 say nothing about links. Script: cheapshot-read.sh:303-352 (`tgt_pdf`, `tgt_img`, `tgt_txt`), 358-366 (`type_ext`), 370-372 (allow notes), 583-586 (tgt_pdf timeout deny), 997-1003 (tgt_pdf over-cap deny), 1163-1171 (tgt_txt deny), 1246-1249 (allow refused through a .pdf name).

3. **A jq parse failure denies an image and a PDF.** The README describes only "jq is not on PATH" and says a PDF then steps aside with no message (claude-code.md:56-58). If jq is present but fails on the hook JSON, the hook denies an image and a PDF in every mode, with a fixed message, and types the Read with `raw_kind`. README: claude-code.md:56-58, SKILL.md:58. Script: cheapshot-read.sh:256-263.

4. **A missing file passes with a hint.** When the binary says "no such file" and neither the given path nor the resolved path exists, the hook records `error` and lets the Read report the missing file instead of denying. README: root README.md:82 ("A failed cheapshot run on an image denies the Read") and claude-code.md:103-111 do not mention the exception. Script: cheapshot-read.sh:675-684.

5. **A band-limit deny.** An image over the binary's 40-band limit (12992 px tall) gets its own deny naming the height and telling the user to crop or split it. No README mentions a height limit. README: claude-code.md:103-111, SKILL.md:104-139. Script: cheapshot-read.sh:533-550 (`band_limit_line`), 706-712.

6. **The page-count paths and their messages.** Non-strict: a PDF over 20 pages is read as-is, recorded `over_cap`, and hinted. Strict: it is denied with a reason asking the agent for a `pages` range. An image-named link to a PDF over 20 pages is denied in every mode. A failed page probe goes through `failed`. README: claude-code.md:217-221, SKILL.md:32 and 43-44. Script: cheapshot-read.sh:984-1013, 1004-1006, 1008-1010.

7. **Blank newer-type images are denied, not passed.** A blank `.avif`, `.jxl`, `.jp2`, camera raw or `.dcm` is denied because Read would show raw bytes; only the ten older names keep the photo pass. README: claude-code.md:63-64 says a photo passes in every mode; SKILL.md:58 has the exception. Script: cheapshot-read.sh:298-300 (`older_type`), 1139-1152.

8. **Timeout mechanics.** The hook's budget is a single deadline from `start` (30 s image, 100 s PDF), `CHEAPSHOT_TEST_HOOK_BUDGET` can shrink it for tests (1 to 29 for the image budget, 1 to 99 for the PDF budget), the watchdog SIGTERMs then SIGKILLs the process tree, exit 124 and 125 map to `out_of_time`, and the ask uses a short format-name table (`pdf`, `png`, `jpg`, `heic`, `heif`, `gif`, `tif`, `webp`, `bmp`, else "file"). README: claude-code.md:113-133 and SKILL.md:58 give 30/100 and the ask text, but not the test override, the kill sequence, exit 125, or the format-name limits. Script: cheapshot-read.sh:59-70, 439-502, 513-531, 554-559, 575-609.

9. **The failed-image user message quotes the binary's error.** A failed image read appends " Its error: <line>." from the first non-blank stderr line that is not a warning or stats line, redacted through `cheapshot --text --all-rules --no-ledger`, capped at 300 chars, and withheld if over 4096 chars or if redaction fails. README: claude-code.md:103-111 says the system message says how to fix it, not that it quotes the error. Script: cheapshot-read.sh:636-665.

10. **The success and flagged wording.** The user line opens "Done: read as text." and a retried, thin or unknown OCR swaps it for "Read as text, with gaps: ..." with the flag first. The model line points at `cheapshot mask` on a safe binary, or asks the user on an older one. README: claude-code.md:35-44 shows only the savings line; SKILL.md:68-69 mentions mask. Script: cheapshot-read.sh:1207-1213, 1225-1237, 1241, 1259-1264.

11. **The allow and mask entry handling.** A hashed entry (mask or image allow) is never read in place: the hook copies the source to a private `cheapshot-read.*` folder, hashes the copy, and sends an `allow` decision with `updatedInput` pointing at the copy. A plain (hashless) entry is honoured only for a PDF; an image plain entry is refused as stale. Expired entries are dropped, allow copies deleted, and a `/private` prefix is matched. README: claude-code.md:232-233 says "the next Read of that exact path passes through"; SKILL.md:141-150 and 160-164 describe the redirect and the entry fields. Script: cheapshot-read.sh:790-910, 842-846, 861-872, 877-882, 890-908, 1246-1255.

12. **The binary flags the hook adds.** The hook passes `--via read_hook`, `--all-rules` and `--session <raw session id>`, drops each on the binary's exact refusal, and leaves `--session` off when the id starts with `-`. README: claude-code.md:205-212 mentions `--all-rules`; SKILL.md:38 mentions the session tag; root README.md:71 mentions `--via`. The drop-one-at-a-time retry and the dash-id rule are not stated. Script: cheapshot-read.sh:396-397, 912-958.

13. **Path resolution and `--`.** The hook resolves a relative path against the hook JSON's `.cwd` (or `$PWD`), takes the extension from the last path component only, treats a dotfile as extensionless, and passes `--` only for a dash-leading path. README: claude-code.md:135-138 covers the dash path but not the cwd resolution or the dotfile rule. Script: cheapshot-read.sh:268-275, 759-766.

14. **Test-only and pass-through details.** `CHEAPSHOT_TEST_HOOK_BUDGET` is not in any README (it shrinks the budgets, 1 to 29 or 1 to 99). Pass-through lines carry specific reasons (`passthrough_env`, `allow`, `error`, `no_text`, `over_cap`), and `CHEAPSHOT_PASSTHROUGH=1` exits before the allowlist, so allow entries are not consumed. README: SKILL.md:53-61 env table and claude-code.md:49-51. Script: cheapshot-read.sh:57-70, 613-616, 683, 742, 748-751, 891, 905, 1008, 1155.

15. **Fixed fallback replies.** If jq fails while building a deny, an ask or the redacted-text reply, the hook prints a fixed deny or ask so the Read cannot slip through; the redacted text goes to jq on stdin, not as an argument. README: none of the three mentions the fallbacks. Script: cheapshot-read.sh:408-419, 423-429, 900-901, 1266-1279.

16. **The warm-up hook timeout in hooks.json.** The Read hook has a 120 s timeout (hooks.json:9-10); the warm-up hooks have 10 s (hooks.json:20-21, 31-32), and the README's 60 s (claude-code.md:147-148) is correctly the binary's own warm-up budget (`OCR.warmBudget`, named at cheapshot-read.sh:86-87), not a hook timeout; the 10 s hook timeouts are not stated anywhere, which is harmless because the warm-up hook returns at once (claude-code.md:157). README: claude-code.md:140-148. Script: cheapshot-read.sh:73-88, 966-982 (the wait and stale rules).

## README statements the script contradicts

1. **The intercepted type list is too short.** claude-code.md:30-31 says the hook runs when "the path ends in png, jpg, jpeg, webp, gif, or pdf". The script gates dozens of image types, including heic, heif, avif, jxl, jp2, tiff, bmp, ico, psd and the camera raws, plus extensionless images. README: claude-code.md:30-31. Script: cheapshot-read.sh:179-182, 290-297, 281-282.

2. **A no-text photo does not always pass.** claude-code.md:63-64 says OCR finding no text in a photo or small image means "the pixels are the content" and the Read goes ahead. The script denies a blank image under a newer name (`.avif`, `.jxl`, `.jp2`, a raw, `.dcm`) because Read shows it as raw bytes. README: claude-code.md:63-64. Script: cheapshot-read.sh:298-300, 1139-1152.

3. **The allow entry does not pass the exact path for an image (minor).** claude-code.md:232-233 says the path is appended with a five minute expiry and "the next Read of that exact path passes through and the entry is consumed". For an image, the entry carries a hash and a copy, and the hook rewrites the Read to a fresh hashed copy with `updatedInput` and an `allow` decision; a plain image entry is refused. SKILL.md:109-116 and 130-131 describe the copy and the refusal, so the gap is the docs page's wording only. README: claude-code.md:232-233. Script: cheapshot-read.sh:861-872, 877-882, 890-908.

4. **A failed PDF does not always pass (overstated).** claude-code.md:60-62 says a binary failure on a PDF is reported and the pixels pass. A broken `$CHEAPSHOT_RULES` file denies in every mode, and a failed PDF with no temp file and `CHEAPSHOT_RULES` set is denied too, but the same page states both exceptions under Custom rules (claude-code.md:199-201, 213-215). Only the bullet at 60-62 lacks a cross-reference. README: claude-code.md:60-62. Script: cheapshot-read.sh:672-674, 733-740.

5. **A PDF over 20 pages is not always read as-is with a hint.** claude-code.md:217-221 says it is read as-is with a stderr hint. In strict mode it is denied with a reason asking for a `pages` range, which the Strict mode section already states (claude-code.md:179-181); the undocumented case is an image-named link to such a PDF, which is denied in every mode. README: claude-code.md:217-221. Script: cheapshot-read.sh:997-1003, 1004-1010.

6. **A PDF timeout does not always ask.** claude-code.md:113-133 says a PDF that runs out of time is put to the user as a yes/no question. A PDF behind an image-named link (`tgt_pdf`) and a `.pdf`-named link to an image (`tgt_img`) keep the image rules, so a timeout is a deny with a page-range or retry remedy, not an ask. README: claude-code.md:113-133. Script: cheapshot-read.sh:575-591, 691-705.

7. **The hook does not always hand over redacted text (overstated).** README.md:82 is a one-paragraph summary, and the docs page states the no-text and over-20-page passes (claude-code.md:63-64, 217-221). root README.md:82 says the hook "hands the agent redacted text plus one line saying what it saved". A no-text photo or PDF passes the pixels with a hint instead, and a PDF over 20 pages outside strict mode passes with a page-range hint, not the savings line. README: root README.md:82. Script: cheapshot-read.sh:1008-1010, 1154-1158.

8. **A failed image does not always deny.** root README.md:82 says "A failed cheapshot run on an image denies the Read". A missing file (`no such file`, and no file at either path) passes with a hint and records `error`. README: root README.md:82. Script: cheapshot-read.sh:675-684.

9. **"Asks for a range" is not what the non-strict hook does.** SKILL.md:32 and 43-44 say the Claude Code hook "asks for one" on PDFs over 20 pages. Non-strict does not send an `ask` decision: it reads as-is, records `over_cap` and hints. Strict denies with a reason asking the agent for a range. README: SKILL.md:32, 43-44. Script: cheapshot-read.sh:1004-1010.

## Follow-ups

1. **Add the missing README or fix the reference.** `plugin/hooks/README.md` does not exist. Either add one that covers the read hook, or point the docs check at `site/src/content/docs/claude-code.md`, root `README.md:75-84` and `plugin/skills/cheapshot/SKILL.md`. This doc cites those three.
2. **Fix claude-code.md:30-31.** Replace the six-extension list with the full list from `cheapshot-read.sh:290-297` or point at `SKILL.md:117-122`.
3. **Fix claude-code.md:63-64.** State the ten-older-names exception and the newer-type deny (`cheapshot-read.sh:298-300`, 1139-1152).
4. **Fix claude-code.md:232-233.** Describe the hashed copy, `updatedInput` and the plain-entry refusal (`cheapshot-read.sh:861-908`).
5. **Optional: cross-reference claude-code.md:60-62.** The broken-rules and no-temp denies (`cheapshot-read.sh:672-674`, 733-740) are already stated at claude-code.md:199-201 and 213-215; a pointer from the bullet would do.
6. **Fix claude-code.md:217-221.** Add the `tgt_pdf` deny (`cheapshot-read.sh:997-1003`) and point at the strict deny already in the Strict mode section.
7. **Fix claude-code.md:113-133.** Add the `tgt_pdf` and `tgt_img` timeout deny and the format-name table (`cheapshot-read.sh:554-559`, 575-591).
8. **Fix root README.md:82.** Say a no-text photo or PDF passes as pixels, a PDF over 20 pages outside strict passes with a hint, and a missing file passes.
9. **Fix SKILL.md:32 and 43-44.** Say "hints" for non-strict and "denies" for strict, or name both.
10. **Document the omissions.** Add short notes for the extensionless sniff, link targets, the jq parse-failure deny, the band limit, the error-detail quote, the success and flagged wording, the allow and mask entry formats, the `--via` and `--session` flags, and the fixed fallback replies.
11. **Document or drop `CHEAPSHOT_TEST_HOOK_BUDGET`.** It is test-only (`cheapshot-read.sh:57-70`); either add it to the env table or say it is not a user setting.
12. **Script cleanup, advisory only.** `oldmask` (`cheapshot-read.sh:828`, `cheapshot-read.sh:857`) is set and never read. Either use it or remove it; no behaviour change.
