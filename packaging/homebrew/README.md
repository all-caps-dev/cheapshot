# Homebrew formula

`cheapshot.rb` is the source of truth for the tap's `Formula/cheapshot.rb`. On every `v*` tag, `release.yml`'s tap job runs `scripts/render-formula.sh`, which prints this file with only `url` and `sha256` swapped for the release's, and commits the result to `all-caps-dev/homebrew-tap`. So a change here (a new `depends_on`, a new test) reaches brew users with the next release. The `url` and `sha256` in this file are placeholders; `scripts/check-formula.sh` (CI) checks the file and the rendered copy. Its `brew style` step needs write access to Homebrew's vendor folder, so it is skipped, with a warning, on the self-hosted CI runner: after a formula change, run `scripts/check-formula.sh` on your own Mac.

Up to v0.6.5 the tap was bumped by mislav/bump-homebrew-formula-action, which changed only `url` and `sha256`, so the tap never got `depends_on "jq"`. v0.6.6 is the first release written by the render step.
