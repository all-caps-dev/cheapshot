---
title: Save a PDF with Docling
description: Save one PDF with headings, tables, pictures and page text. Learn which file to check before you share it.
---

To keep a PDF's structure as well as its words, run this from the cheapturn
repository with [Docling installed](#install-docling).

```bash
scripts/docling-save report.pdf --dest ~/papers
```

You'll see the page and picture counts, the start of the PDF's SHA-256 hash,
then the path to the new folder, `~/papers/report/`.

:::caution
**Only `report.ocr-pages.txt` goes through cheapturn's redaction.** Check that
[redaction is on](/redaction/#turn-redaction-off) before you run the script.
It can miss things. Read the file before sharing it. For a private PDF, give
your agent only that checked file. The folder includes the original PDF,
Docling's text and the pictures with nothing hidden.
:::

If the text file is missing, check `manifest.json`. A value of `"page_text": null`
means the script couldn't find or run cheapturn successfully. It looks for
cheapturn's second name, `cheapshot`, on your `PATH`. The folder can still be
created without the page text.

## What the folder holds

Here's what you'll find for `report.pdf`. The files named `report.*` take
their name from the folder, even when you change it with `--name`.

| File or folder | What you get |
|---|---|
| `report.ocr-pages.txt` | [Cheapturn's page text](/pdf/) in reading order, with `--- page N ---` markers, when available |
| `report.docling.md` | Markdown with headings, paragraphs, tables and picture links |
| `report.docling.json` | Docling's full record, including each item's page and position for citations |
| `images/` | Pictures Docling extracted, linked in place in the Markdown |
| `report.pdf` | The original PDF, byte for byte |
| `manifest.json` | Source filename, SHA-256, page and picture counts, Docling version, date and page text filename |

The Markdown links use relative paths (`images/...`). Move the folder as a
unit to keep them working.

## Why Docling

Use headings to jump to a section. [Docling](https://github.com/docling-project/docling)
found 77 headings in one 114-page slide deck. It uses size and position, so
a large quote or dollar figure can look like a heading too.

Tables keep related values together. In a 90-page deck, Docling turned a grid
of punch card codes into a 24-row Markdown table.

## Why both tools

Docling can keep a screenshot as a picture and leave its words out of the
Markdown. Cheapturn uses Apple Vision to read each page, including text in
pictures. By default it hides matches such as emails, phone numbers and keys.
On a 90-page deck, Docling returned about 3,900 words and cheapturn about 5,300.

## Install Docling

Install Docling 2 and `onnxruntime` in the same Python environment. Docling
uses `onnxruntime` for optical character recognition (OCR) with `rapidocr`.

```bash
uv tool install docling --with onnxruntime
```

The `scripts/docling-save` shell script looks for `$DOCLING`, then `docling`
on your `PATH`, then `~/.local/share/docling-venv/bin/docling`. Cheapturn itself
is a single Swift program and needs no Python.

## Options

Choose where to save the folder and how to handle an existing copy.

| Option | Effect |
|---|---|
| `--dest <folder>` | Choose the parent folder. The default is `./docling-save`. |
| `--name <slug>` | Set the folder name. By default the script lowercases the filename and replaces runs of characters outside `a-z` and `0-9` with hyphens. `My Deck & Notes.pdf` becomes `my-deck-notes`. |
| `--no-ocr` | Skip Docling's OCR if `onnxruntime` is missing. Cheapturn still tries to read the pages. |
| `--force` | Delete and replace an existing output folder. Otherwise the script stops. |

The script prepares the files in a temporary folder before copying them to
the destination. If you use Dropbox, wait for the copy and sync to finish.

## Exit codes

Check the exit code to see whether the script saved the folder.

| Code | Meaning |
|---|---|
| `0` | Folder written. Page text is optional. |
| `1` | Input or Docling failed, or the folder exists without `--force`. |
| `2` | Incorrect usage or `--help`. |
