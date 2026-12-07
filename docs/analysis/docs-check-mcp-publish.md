# Docs check: mcp package.json scripts against the npm-publish workflow

Advisory read-only check for CHE-588. Sources read in full: `mcp/package.json`, `mcp/README.md`, `.github/workflows/npm-publish.yml`, plus `scripts/check-mcp.sh` (the script the publish workflow invokes) and the `mcp/src` and `mcp/test` listings. No file was changed except this one. Scope: the DeepSeek build, rechecked in the Claude review against the current tree origin/main e5a2ec19 (also read: `.github/workflows/ci.yml` and `mcp/test/args.test.ts`); every file:line below is against that tree.

## Summary

The npm publish path is internally consistent. The three npm scripts in `mcp/package.json` (`build`, `test`, `prepack`) are all exercised by the publish workflow: `scripts/check-mcp.sh`, which the workflow runs at `.github/workflows/npm-publish.yml:42`, calls `npm test` (which runs `build`), and `npm pack` (which runs `prepack`). The workflow publishes with OIDC trusted publishing and provenance, no stored token.

The gaps are small documentation and process notes, not contradictions:

- The README pins an exact install version (`0.1.4`) in two places, and the workflow validates only the git tag against `package.json`, never the README pins.
- `prepack` builds but does not test, so a publish invoked outside the workflow would skip the test suite.
- The publish job builds and tests on Node 24 only, while `package.json` declares Node 22 as the support floor. The floor is still tested: CI's `plugin-and-mcp` job runs the same `scripts/check-mcp.sh` on Node 22 on every pull request and push to main (`.github/workflows/ci.yml:3-8,300-312`), just not in the publish run itself.

## Claims checked

One row per npm script and per publish step, with the workflow or README line that uses or describes it.

| Item | Source | Used or described at | Result |
|---|---|---|---|
| npm script `build` (`tsc -p tsconfig.json`) | `mcp/package.json:14` | Run by the `test` script (`mcp/package.json:15`) and by `prepack` (`mcp/package.json:16`); reached in CI through `npm test` at `scripts/check-mcp.sh:8`, which `.github/workflows/npm-publish.yml:42` runs | Consistent. Build is exercised before publish. |
| npm script `test` (`npm run build && node --test dist/test/*.test.js`) | `mcp/package.json:15` | Run by `scripts/check-mcp.sh:8` (`npm test`), invoked by the workflow step at `.github/workflows/npm-publish.yml:42` | Consistent. Tests run before publish. |
| npm script `prepack` (`npm run build`) | `mcp/package.json:16` | npm lifecycle hook; runs on `npm pack` at `scripts/check-mcp.sh:10` and on `npm publish` at `.github/workflows/npm-publish.yml:47` | Consistent. Prepack only builds; it does not test. |
| Publish step: checkout | `.github/workflows/npm-publish.yml:23` | Same line | Consistent. |
| Publish step: setup Node | `.github/workflows/npm-publish.yml:25-29` | Same lines; `node-version: 24` at `:27` | Consistent with `engines.node >=22` (`mcp/package.json:12`), since 24 satisfies the floor. |
| Publish step: npm 11.5.1 or later | `.github/workflows/npm-publish.yml:31-34` | Same lines; the trusted-publishing rationale is in the header comment at `.github/workflows/npm-publish.yml:4-6` | Consistent. |
| Publish step: tag matches package version | `.github/workflows/npm-publish.yml:36-39` | Same lines; compares `GITHUB_REF_NAME` to `mcp-v` plus `package.json` version (`mcp/package.json:3`) | Consistent. Guards the `mcp-v*` trigger at `.github/workflows/npm-publish.yml:10`. |
| Publish step: build, test, check pack contents | `.github/workflows/npm-publish.yml:41-44` | Runs `../scripts/check-mcp.sh` at `:42`; the script builds, tests, checks the shebang and `npm pack` contents (`scripts/check-mcp.sh:4-17`) | Consistent. The pack must-list (`scripts/check-mcp.sh:13`) matches the source files present in `mcp/src`. |
| Publish step: publish with provenance | `.github/workflows/npm-publish.yml:46-47` | `npm publish --provenance --access public` at `:47`; README describes the resulting package for hosts at `mcp/README.md:16` and the version-pinning advice at `mcp/README.md:19` | Consistent. Publishes to the default `latest` tag, which matches the README note that a bare name resolves to newest. |

## Mismatches

| ID | What the docs or workflow say | What is uncovered or conflicts | Cite |
|---|---|---|---|
| M1 (low) | README install snippets pin `cheapshot-mcp@0.1.4`; `package.json` version is `0.1.4` | Currently in sync, but the workflow validates only the git tag against `package.json` (`:36-39`). Nothing validates the README pins, so the next version bump ships stale snippets unless the author edits both README lines. | `mcp/README.md:16`, `mcp/README.md:52`, `mcp/package.json:3`, `.github/workflows/npm-publish.yml:36-39` |
| M2 (low) | `prepack` runs `build` only; the workflow runs `check-mcp.sh` before publishing | A manual `npm publish` outside the workflow triggers `prepack` but not `test`, so it can publish untested code. The workflow path is covered by `check-mcp.sh`; a manual publish is not (it would also need an npm token, since the workflow uses trusted publishing, `.github/workflows/npm-publish.yml:3-6`). | `mcp/package.json:16`, `.github/workflows/npm-publish.yml:42`, `.github/workflows/npm-publish.yml:47` |
| M3 (low) | `engines.node` declares `>=22` as the support floor | The publish workflow builds and tests on Node 24 only (`:27`). Node 22 is covered before the tag by CI (`.github/workflows/ci.yml:306` sets `node-version: 22`, `:312` runs `scripts/check-mcp.sh`), so the gap is only that the publish run does not re-test on the floor. | `mcp/package.json:12`, `.github/workflows/npm-publish.yml:27`, `.github/workflows/ci.yml:306,312` |
| (struck in review) | README says `CHEAPSHOT_ALLOW_RAW` is enforced by the server "0.1.3 or later" | Not a mismatch. "0.1.3 or later" is a since-version note that stays true on every later bump, and the enforcement is pinned by `mcp/test/args.test.ts:92-99` (raw refused without the exact value `1`), which `scripts/check-mcp.sh:8` runs before every publish. | `mcp/README.md:45`, `mcp/test/args.test.ts:92-99` |

## Follow-ups

1. Add a step to `scripts/check-mcp.sh` (or the workflow) that greps `mcp/README.md` for `cheapshot-mcp@<version>` and fails when the pinned version differs from `mcp/package.json` version. This closes M1.
2. Either make `prepack` run `npm test` as well as `build`, or document in `mcp/README.md` that publishes must go through the workflow. This closes M2.
3. Optional: run the publish job on Node 22 (the floor) instead of 24, or add a 22 leg, so the published build is tested on the declared minimum in the same run. CI already tests 22 (`.github/workflows/ci.yml:306,312`). This closes M3.
4. Advisory only: no code change was made; every finding is a documentation or CI-coverage gap, not a redaction or masking risk.
