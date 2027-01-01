---
title: PDF
description: Read a whole PDF or selected pages, check where the text came from and find lines on the page.
---

Read every page in Terminal.

```bash
cheapturn report.pdf
```

You'll see the text in page order. By default, cheapturn replaces secrets it
finds with labels such as `[EMAIL]`. Check the text before sharing it.
Redaction can miss things.

## Page ranges

Read pages 3 through 5.

```bash
cheapturn --pages 3-5 report.pdf
```

The markers keep the original page numbers.

```text
--- page 3 ---
Quarterly report
...

--- page 4 ---
...
```

Use `--pages N` for one page or `--pages N-M` for a range. Page numbers start at 1.

## Scan lane

If the PDF's built-in text looks wrong, read the words visible on every page.

```bash
cheapturn --force-ocr report.pdf
```

You'll see the same markers with text Apple Vision reads from page images.
This is optical character recognition (OCR), as for screenshots.

Cheapturn also uses `scan` automatically when a page's text layer has fewer
than 20 characters excluding whitespace, or fails the check below.

## Text lane

Most digital PDFs have a text layer. When it passes the check, cheapturn
reads it with PDFKit. This preserves the PDF's words
and uses font information to mark fixed-width lines as code.

Cheapturn checks each page separately. It renders the page at 2× size and
reads it with Vision. For each OCR line of four or more words, it looks for
adjacent word pairs in the text layer. If more than half the pairs are missing
on even one line, cheapturn uses the OCR result it already has.

That check catches missing lines and layers full of symbols such as `! " % &`.
One OCR pass took about a quarter of a second per page on Apple silicon.

## Errors

A locked PDF, a PDF with no pages or a range outside the document fails the
whole file. Cheapturn never asks for a password or returns partial text.
The command exits `1` and the file's `--json` entry includes `error`.

## Redaction and the ledger

Cheapturn checks the selected pages together so a rule can match across a page
break. As with images, the [ledger](/ledger/) records the read. A `mode: "pdf"`
entry estimates the cost avoided for each page's image and extracted text.
See [how cheapturn estimates PDF savings](/use/#output).

To keep headings, tables and pictures too, see [Save a PDF with Docling](/docling/).

## JSON

See where each page's text came from.

```bash
cheapturn --json report.pdf
```

Look for `"lane": "scan"` in `pages[]` to flag OCR pages for review. Each [JSON result](/use/#json-output)
has a `source` object with the file `path`, total `pages` and `sha256` hash
that identifies the exact PDF. Each selected page has these fields.

| Field | Meaning |
|---|---|
| `n` | Original page number, starting at 1 |
| `lane` | `text` for the PDF's text layer or `scan` for OCR |
| `width`, `height` | Page size in pixels after rotation, rendered at 2× |
| `lines[]` | Line number `n`, `text`, position `bbox` and `confidence` for each line |

## The two coordinate spaces

Check `lane` before using a line's `bbox`. Both lanes measure from
the top left and give `[minX, minY, maxX, maxY]`.

| Lane | Box coordinates | Confidence |
|---|---|---|
| `text` | PDF points on the unrotated page | Always `1` |
| `scan` | Pixels on the rendered page | OCR score |

On a rotated page, `width` and `height` include the rotation even when the
text boxes don't.

## Several pages at once

With four or more pages selected, helpers can read page images in parallel
and return lines. Each helper must first match cheapturn's reading of one
page. Cheapturn rereads incomplete pages, chooses the text source and
redacts the document. [Speed and memory](/use/#speed-and-memory)
controls the number of helpers without changing the text.
