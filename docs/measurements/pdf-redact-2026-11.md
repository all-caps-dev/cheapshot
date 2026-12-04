# PDF redact size and time

CHE-81 (CS-64). Measured 2026-12-04T21:33:12Z.

- macOS: 27.2.1
- CPU: Apple M4 Pro, 12 active processors
- Git commit (HEAD when measured): ee16a4a3
- Load average when the report was written: { 51.77 129.29 160.28 }. Other test runs shared the host, so treat the seconds as an upper bound; the byte counts do not depend on load.
- Rerun: CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/pdf-redact-2026-11.md swift test --filter PDFRedactMeasurementTests
- Measured: `Redact.pdf` with the builtin rules, JPEG quality 0.85, one cold run discarded, then best of 3 warm runs.
- Build: debug (`swift test`), so absolute times are above release times; compare rows, not absolutes.
- OCR: stubbed to read nothing. The times cover the whole `Redact.pdf` page loop except Vision: render, text-layer boxes, the PNG round trip into the image engine, mask paint, JPEG encode, the verification decodes, the flat writer, the read-back and the allowlist check. **Vision OCR time is not measured**: Vision failed on the measuring host (e5rt error 13), so the plan's estimate of about 3 to 6 seconds a page warm with Vision (roughly six OCR passes) is still unchecked. Rerun on a host where Vision works to fill it in.
- Output size does not depend on OCR: the page picture is the same JPEG whether or not Vision boxes anything, apart from the black boxes it adds.

## Fixtures

Three pages each, US Letter, built in the test (no committed binaries):

- **text-born**: thirty lines of Helvetica 12 in the text layer, one holding a fake key.
- **scanned**: one page-sized 200 DPI bitmap per page (off-white paper, fixed-seed grain, thirty lines of ink), no text layer.
- **mixed**: fifteen text-layer lines on the top half, a scanned picture on the bottom half.

## Table

| Fixture | DPI | Source KB | Output KB | KB per page | Seconds per page warm (no OCR) | Layer boxes |
|---|---|---|---|---|---|---|
| text-born | 144 | 16 | 1320 | 440 | 0.22 | 3 |
| text-born | 200 | 16 | 2055 | 685 | 0.37 | 3 |
| scanned | 144 | 930 | 2331 | 777 | 0.26 | 0 |
| scanned | 200 | 930 | 4164 | 1388 | 0.45 | 0 |
| mixed | 144 | 481 | 1795 | 599 | 0.25 | 3 |
| mixed | 200 | 481 | 3080 | 1027 | 0.45 | 3 |

## Q6 default

The plan (Q6) set 144 DPI and quality 0.85 and guessed about 150 to 400 KB a page at 144 DPI. Measured: 440 to 777 KB a page at 144 DPI, 685 to 1388 KB at 200 DPI. The guess is low: the largest page here is over 400 KB at 144 DPI. The scanned fixture's grain is denser than most real scans, so its row is near a worst case for JPEG. Whether 144 DPI stays the default is a call for the Q6 owner with this table in hand; this report changes no default. The Vision share of the time stays open until a rerun on a host where Vision works.
