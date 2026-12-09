# Docling site page against the script (CHE-754)

Read-only docs check built at df614ee7; every file:line is anchored at 2fa5326, the branch base. Compared `site/src/content/docs/docling.md` (103 lines) with `scripts/docling-save` (122 lines) and `scripts/check-docling-save.sh` (56 lines), the two files the task names. Two support reads outside them: `Sources/CheapshotCore/PDF/PDFSource.swift:111` for the page marker format and `Sources/CheapshotCore/Pipeline/Pipeline.swift:623` for redaction before output. No file except this one was changed. Check ran 2026-12-09T06:19Z.

## Summary

The page's core contract holds against the script. The folder layout, the six files, the relative picture links, the Docling lookup order, the four documented flags, the `--force` stop, the temp-folder build, the cheapshot skip, and the `my-deck-notes` slug example all match, with the check script proving five of them (links, slug, byte-identical PDF, the no-force stop, the `--force` replace). The mismatches are four, all low: exit 1 also covers the existing-folder stop, which is neither an input nor a Docling failure; the manifest row says "tool versions" where the JSON carries one version (Docling's) and an OCR engine name; the default-slug rule sentence omits the `.pdf` strip its own example relies on; and "never holds a half-written copy" overstates a final step that copies file by file straight into the destination. Three further points are gaps where the page is silent rather than wrong (listed after the Matches). Items not derivable from either cited file, listed here so no one reads them as checked: "Docling 2" (docling.md:74), the `uv tool install` line (docling.md:78), the redaction categories (docling.md:65), and the three empirical counts (docling.md:27, 30, 66-67). The script records the Docling version through `importlib.metadata` (scripts/docling-save:93-97) and never asserts a major version.

Review pass (Claude, 2026-12-09): fixed the citations in Matches 2, 6 and 15; narrowed Match 14 to the temp-folder build and added the copy-window overstatement as Mismatch 4; moved the old Mismatches 3 (injected header line) and 4 (Python lookup order) and the `--help` part of the old Mismatch 1 to Gaps, since the page is silent there, not contradicted; dropped the `page_text` part of the old Mismatch 2 (docling.md:69-70 already covers it); reworded the slug mismatch; counts now 15 matches, 4 mismatches, 3 gaps.

## Matches

1. **Two tools, one shell script, Docling not part of cheapshot.** Cite: site/src/content/docs/docling.md:10-17; scripts/docling-save:15-16 (and the `#!/bin/sh` header at scripts/docling-save:1).

2. **The folder holds six things for `report.pdf`.** The script creates `<slug>.pdf`, `<slug>.docling.md`, `<slug>.docling.json`, `images/`, `<slug>.ocr-pages.txt` and `manifest.json`. Cite: site/src/content/docs/docling.md:47-56; scripts/docling-save:6-13 (the header list), :67 (`images/`), :69 (PDF), :78 (JSON), :79 (pictures), :83 (ocr file), :111 (markdown), :115 (manifest).

3. **The saved PDF is the original byte for byte.** A plain `cp` of `$SRC`, and the check compares with `cmp -s`. Cite: site/src/content/docs/docling.md:51; scripts/docling-save:69; scripts/check-docling-save.sh:41.

4. **The JSON is Docling's full record with page and position of every item.** Docling's JSON is copied unchanged. Cite: site/src/content/docs/docling.md:53; scripts/docling-save:9, :78.

5. **`images/` holds every picture Docling cut out.** Copied from Docling's `<name>_artifacts` folder. Cite: site/src/content/docs/docling.md:54; scripts/docling-save:79.

6. **The ocr file is cheapshot's page-by-page redacted text, `--- page N ---` markers.** The script runs plain `cheapshot` on the PDF (scripts/docling-save:83); the header says "page by page text from cheapshot (Apple Vision, redacted)". Support reads outside the two named files: the marker format is Sources/CheapshotCore/PDF/PDFSource.swift:111, and the PDF text is redacted before output at Sources/CheapshotCore/Pipeline/Pipeline.swift:623. Cite: site/src/content/docs/docling.md:55, :63-65 (not the redaction categories on :65, which stay unchecked); scripts/docling-save:11-12, :83.

7. **Picture links in the markdown are relative (`images/...`).** The Python step rewrites `..._artifacts/` links to `images/`, and the check asserts the rewritten form and that no temp path survives. Cite: site/src/content/docs/docling.md:58-59; scripts/docling-save:99-101; scripts/check-docling-save.sh:39-40.

8. **`manifest.json` carries source name, SHA-256, page and picture counts and the date.** Cite: site/src/content/docs/docling.md:56; scripts/docling-save:86-87, :106, :112-114. (The "tool versions" wording is Mismatch 2.)

9. **No cheapshot on PATH skips the page text and shows in the manifest.** The `command -v` guard writes no ocr file, and the manifest's `page_text` is null; the check forces this with cheapshot off PATH. Cite: site/src/content/docs/docling.md:69-70; scripts/docling-save:82-84, :114; scripts/check-docling-save.sh:47.

10. **The script needs the rapidocr engine with onnxruntime for OCR, and `--no-ocr` skips it.** Cite: site/src/content/docs/docling.md:74-75, :82-84, :92; scripts/docling-save:43 (`--ocr --ocr-engine rapidocr`), :48, :18-19.

11. **Docling lookup order: `$DOCLING`, then `docling` on PATH, then `~/.local/share/docling-venv/bin/docling`.** Cite: site/src/content/docs/docling.md:81-82; scripts/docling-save:29-31.

12. **`--dest` default is `./docling-save`.** Cite: site/src/content/docs/docling.md:91; scripts/docling-save:43.

13. **`--force` replaces an existing folder; without it the script stops.** Exit 1 on the existing folder, and the check exercises both paths. Cite: site/src/content/docs/docling.md:93-94; scripts/docling-save:63, :120; scripts/check-docling-save.sh:50-54.

14. **All work happens in a temp folder and the finished folder is copied in at the end.** `mktemp -d`, every Docling, cheapshot and Python write goes under it, then `cp -R "$T/pkg" "$OUT"` as the last step. Cite: site/src/content/docs/docling.md:96-97; scripts/docling-save:21-23, :65-67, :119-121. (The "never holds a half-written copy" claim is Mismatch 4.)

15. **The slug example: `My Deck & Notes.pdf` becomes `my-deck-notes`.** `basename` minus `.pdf`, lowercase, every run of non `[a-z0-9]` to one `-`, edge hyphens trimmed; the check uses the same fixture and expects the same folder. Cite: site/src/content/docs/docling.md:89-90; scripts/docling-save:60; scripts/check-docling-save.sh:26, :33-35.

### Gaps (page silent, not counted as mismatches)

- **`-h`/`--help` is not in the Options list (docling.md:87-94).** It prints the usage lines and exits 2 through the same `usage()` as real usage errors; the check asserts that exit (scripts/docling-save:26, :50; scripts/check-docling-save.sh:29).
- **The markdown row (docling.md:52) does not mention the script's header line.** `<slug>.docling.md` starts with a `> Converted from ...` line: Docling version, date, OCR on or off, page and picture counts, and a pointer to the ocr file when it exists (scripts/docling-save:107-111).
- **The Python lookup order is not given (docling.md:81-84).** The links and manifest step runs `$DOCLING_PYTHON`, then the `python` beside the resolved docling, then `python3` (scripts/docling-save:17-18, :38-40).

## Mismatches

1. **Exit 1 is wider than "the input or Docling failed" (low).** The page assigns exit 1 to "the input or Docling failed". The existing-folder stop also exits 1, though neither the input nor Docling failed. Cite: site/src/content/docs/docling.md:102; scripts/docling-save:63.

2. **"tool versions" in the manifest row (low).** The manifest records one version, the Docling string; its `ocr` key is the engine name `rapidocr` or null, not a version, and no cheapshot version is written. Cite: site/src/content/docs/docling.md:56; scripts/docling-save:112-114 (`"ocr": "rapidocr" if with_ocr else None`, `"docling": dv`).

3. **The default-slug rule sentence omits the `.pdf` strip (low).** "the file name in lower case, with every run of other characters turned into a hyphen" applied to `My Deck & Notes.pdf` gives `my-deck-notes-pdf`; the script strips a `.pdf` suffix first and trims edge hyphens, which is why the page's own example comes out `my-deck-notes`. The strip is exact-case, so `Report.PDF` gives `report-pdf`. Cite: site/src/content/docs/docling.md:88-90; scripts/docling-save:60.

4. **"never holds a half-written copy" is overstated (low).** The last step is `cp -R` from the temp folder straight into `<dest>/<slug>`, which writes the files one at a time, so a sync client can see a partial folder for the length of the copy; with `--force` the old folder is removed first. The temp folder keeps Docling's slow conversion out of the synced folder, but the final copy is not atomic. Cite: site/src/content/docs/docling.md:96-98; scripts/docling-save:120-121.

## Follow-ups

1. Exit codes: say exit 1 also covers the stop on an existing folder without `--force`.
2. Manifest row: replace "tool versions" with "the Docling version, the OCR engine (or null)".
3. Slug bullet: say the default is the file name without its `.pdf` suffix (exact case), lowercased, each run of other characters to one hyphen, edge hyphens dropped.
4. Temp-folder sentence: soften "never holds a half-written copy" to say the conversion happens outside the synced folder and only the final copy writes into it. A sibling temp folder in `<dest>` plus a rename would not make the claim fully true: a sync client still sees the sibling being written, and under `--force` a non-empty old folder must be removed or moved aside before the rename.

Optional, for the gaps: list `-h`/`--help` (exit 2) under Options; mention the `> Converted from ...` header line in the markdown row; add the `$DOCLING_PYTHON` order to the install section.
