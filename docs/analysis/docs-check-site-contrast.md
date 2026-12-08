# Docs check: docs/site-colors.txt pairs against WCAG AA contrast

Read-only advisory check for CHE-642, built at origin/main `a63fa96d`; current tree origin/main `e5a2ec19` (no cited file changed between the two, so every line number below holds at both). Every ratio below was recomputed independently in the review from the WCAG 2.x relative luminance formula and matches the script to two decimals. It computes the WCAG 2.x contrast ratio of every colour pair recorded in `docs/site-colors.txt` with `scripts/contrast-ratio.sh` and marks each pair AA pass or fail. No source, test or other doc file changed.

Method: `docs/site-colors.txt` records four pairs. Two are oklch pairs, the theme's own `--foreground` and `--background`, at `docs/site-colors.txt:4` and `docs/site-colors.txt:5`. Two are their sRGB hex equivalents, listed as `contrast-pairs` at `docs/site-colors.txt:7`. Each pair was passed to `scripts/contrast-ratio.sh` in the order foreground then background. The ratios below are the script's own output. The script's AA threshold is 4.5:1 for normal text (`scripts/contrast-ratio.sh:73`) and it exits 1 on a fail (`scripts/contrast-ratio.sh:74`).

## Summary

- `docs/site-colors.txt` records two colour pairs (light and dark body text on page background), each written twice: once in oklch (`docs/site-colors.txt:4`, `docs/site-colors.txt:5`, and the `baseline-oklch` line at `docs/site-colors.txt:12`) and once in hex (`docs/site-colors.txt:7`). That gives four entries to test.
- All four pass AA for normal text (4.5:1) and AAA (7:1). The lowest is the dark theme oklch pair at 18.96:1 (`docs/site-colors.txt:5`), roughly 4.2 times the AA floor.
- No pair fails AA, so there is nothing to fix for the recorded values.
- The hex pairs at `docs/site-colors.txt:7` and the oklch pairs at `docs/site-colors.txt:4` to `docs/site-colors.txt:5` describe the same two themes. Their ratios differ by 0.01, which is rounding between the oklch to sRGB conversion and the hex literal, not a colour difference.
- `scripts/check-site.sh:52` runs the same script on the CSS the build just emitted, and `scripts/check-site.sh:64` to `scripts/check-site.sh:66` runs it on the recorded hex pairs, so a theme change that lowers contrast fails CI rather than only this note.

## Pairs

| Pair | Recorded at | Script output | AA | AAA |
|---|---|---|---|---|
| `oklch(14.5% 0 0)` on `oklch(100% 0 0)` | `docs/site-colors.txt:4` | `oklch(14.5% 0 0) on oklch(100% 0 0): 19.79:1 AA:pass AAA:pass` | pass | pass |
| `oklch(98.5% 0 0)` on `oklch(14.5% 0 0)` | `docs/site-colors.txt:5` | `oklch(98.5% 0 0) on oklch(14.5% 0 0): 18.96:1 AA:pass AAA:pass` | pass | pass |
| `#0a0a0a` on `#ffffff` | `docs/site-colors.txt:7` | `#0a0a0a on #ffffff: 19.80:1 AA:pass AAA:pass` | pass | pass |
| `#fafafa` on `#0a0a0a` | `docs/site-colors.txt:7` | `#fafafa on #0a0a0a: 18.97:1 AA:pass AAA:pass` | pass | pass |

The light pair is body text at 19.79:1 and 19.80:1 (`docs/site-colors.txt:4`, `docs/site-colors.txt:7`). The dark pair is body text at 18.96:1 and 18.97:1 (`docs/site-colors.txt:5`, `docs/site-colors.txt:7`). Both are well above AAA, so the recorded theme has no contrast problem in either mode.

## Failures

None. All four pairs return `AA:pass` from `scripts/contrast-ratio.sh`, whose normal-text threshold is 4.5:1 at `scripts/contrast-ratio.sh:73`. The nearest pair to a failure is the dark theme at 18.96:1 (`docs/site-colors.txt:5`), still far above the 4.5:1 AA floor and the 7:1 AAA floor.

No pair in the file was skipped. The `contrast-pairs` line at `docs/site-colors.txt:7` holds exactly the two hex pairs tested above, and the `baseline-oklch` line at `docs/site-colors.txt:12` holds the two oklch pairs tested above, so the file's pair inventory is fully covered.

## Follow-ups

Advisory only. No colour, script or theme was changed for this card.

1. **Keep the oklch and hex records in step.** `docs/site-colors.txt:12` is the baseline the site check compares against the built CSS (`scripts/check-site.sh:56` to `scripts/check-site.sh:61`), and `docs/site-colors.txt:7` is the hex list it re-runs through the ratio script (`scripts/check-site.sh:64` to `scripts/check-site.sh:66`). Only the oklch baseline is drift-checked: a theme change that is not copied into line 12 fails the check. Nothing compares the hex pairs at line 7 with the oklch values, so a stale hex line passes as long as it still clears 4.5:1. Update both lines in the same change; a small check that converts the baseline to hex and compares would close the gap.
2. **The recorded colour values are documentation; the gate reads the build.** `docs/site-colors.txt` records colours, not ratios. `scripts/check-site.sh:48` to `scripts/check-site.sh:52` read the live `--foreground` and `--background` from the emitted stylesheet and run the ratio on those, so the values at `docs/site-colors.txt:4` to `docs/site-colors.txt:7` are only as current as the last measurement (`docs/site-colors.txt:6`). Re-measure when the theme version changes. The theme is imported at `site/astro.config.mjs:4` and pinned by the caret range `^1.0.0` at `site/package.json:17`, so a minor or patch release can change the colours; the baseline check above catches that.
3. **Large text and UI components are out of scope here.** `scripts/contrast-ratio.sh:73` reports only the 4.5:1 AA and 7:1 AAA normal-text results. Every recorded pair clears 7:1, so the 3:1 large-text and non-text thresholds are met by margin without a separate check.
