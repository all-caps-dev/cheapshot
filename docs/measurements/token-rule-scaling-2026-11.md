# TOKEN rule scaling on repeated "token: " input

Measured 2026-11-28T21:45:38Z.

- macOS version: 27.2.1
- OS build string: Version 27.2.1 (Build 26B131)
- CPU count: 12
- Commit: 69ee904 (measured there; the branch ships on b2ff2fe, and `git diff 69ee904 b2ff2fe -- Sources/CheapshotPortable/Redaction` is empty, so the redaction code measured is the code merged)
- Rerun: CHEAPSHOT_MEASURE_COMMIT=$(git rev-parse --short HEAD) CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/token-rule-scaling-2026-11.md swift test --filter TokenRuleScalingMeasurementTests
- "SECRET assignment rule" is the one built-in SECRET rule with rescansValues (the keyword-assignment rule); Rule.builtin has "9" rules named SECRET.
- Redactor: built from Rule.builtin. The isolated runs use Redactor(rules:), which the API already supports, so no API change was needed.

## Timings, best of 3 runs (seconds)

| Length (chars) | Full Redactor, token shape | Full Redactor, lorem control | TOKEN rule alone | SECRET assignment rule alone |
|---:|---:|---:|---:|---:|
| 12500 | 0.048 | 0.010 | 0.001 | 0.043 |
| 25000 | 0.096 | 0.018 | 0.001 | 0.086 |
| 50000 | 0.188 | 0.035 | 0.003 | 0.162 |
| 100000 | 0.398 | 0.071 | 0.006 | 0.330 |
| 200000 | 0.770 | 0.140 | 0.011 | 0.658 |

## Doubling ratios time(2n)/time(n)

A ratio near 2 is linear; near 4 is quadratic.

| Doubling (chars) | Full Redactor token | Full Redactor control | TOKEN alone | SECRET alone |
|---:|---:|---:|---:|---:|
| 12500 to 25000 | 1.99 | 1.84 | 2.00 | 2.01 |
| 25000 to 50000 | 1.97 | 1.97 | 1.99 | 1.88 |
| 50000 to 100000 | 2.11 | 2.04 | 2.01 | 2.04 |
| 100000 to 200000 | 1.93 | 1.98 | 2.00 | 2.00 |

## Reading

Full Redactor on the repeated "token: " shape scaled with a median doubling ratio of 1.99 (linear). The lorem control scaled at 1.98 (linear). Isolated with Redactor(rules:), the SECRET keyword-assignment rule scaled at 2.01 (linear) and the TOKEN rule alone scaled at 2.00 (linear). The rule responsible for the cost on this shape is the SECRET keyword-assignment rule, which takes 85 percent of the full-redactor time at 200000 characters. The growth is linear on this Mac, on a close proxy of the CI input (one line, without the CI input's trailing password= line), which rules out a superlinear rule on that shape as the cause of a slow run. CI was not measured here, so a slower CI time is not explained beyond that.
