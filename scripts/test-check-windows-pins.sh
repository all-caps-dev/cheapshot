#!/bin/sh
# Tests for scripts/check-windows-pins.sh (CHE-46): pinned refs pass; unpinned, short, untagged,
# oddly written or missing steps fail.
set -e
cd "$(dirname "$0")/.."
d="$(mktemp -d "${TMPDIR:-/tmp}/winpins.XXXXXX")"
trap 'rm -rf "${d:?}"' EXIT
sha=0123456789abcdef0123456789abcdef01234567
fail=0
# expect <pass|fail> <name> <yaml body>
expect() {
  printf '%s\n' "$3" > "$d/ci.yml"
  if sh scripts/check-windows-pins.sh "$d/ci.yml" >/dev/null 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "$1" ] || { echo "FAIL: $2: want $1, got $got"; fail=1; }
}
expect pass pinned "jobs:
  windows-core:
    steps:
      - uses: actions/checkout@$sha # v4.2.2
      - run: |
          uses: actions/cache@v4
          - uses: actions/cache@v4"
expect pass pinned-with-comments-on-keys "jobs:
  windows-core: # CHE-46
    steps:
      - uses: actions/checkout@$sha # v4.2.2
  linux-core: # other job
    steps:
      - uses: actions/cache@v4"
expect fail unpinned-tag "jobs:
  windows-core:
    steps:
      - uses: actions/checkout@$sha # v4.2.2
      - uses: actions/cache@v4"
expect fail two-spaces-after-dash "jobs:
  windows-core:
    steps:
      - uses: actions/checkout@$sha # v4.2.2
      -  uses: actions/cache@v4"
expect fail flow-map "jobs:
  windows-core:
    steps:
      - uses: actions/checkout@$sha # v4.2.2
      - { uses: actions/cache@v4 }"
expect fail quoted-key "jobs:
  windows-core:
    steps:
      - uses: actions/checkout@$sha # v4.2.2
      - \"uses\": actions/cache@v4"
expect fail short-sha "jobs:
  windows-core:
    steps:
      - uses: actions/checkout@0123456 # v4.2.2"
expect fail no-tag-comment "jobs:
  windows-core:
    steps:
      - uses: actions/checkout@$sha"
expect fail no-uses "jobs:
  windows-core:
    steps:
      - run: echo hi"
expect fail job-missing "jobs:
  linux-core:
    steps:
      - uses: actions/checkout@$sha # v4.2.2"
[ "$fail" = 0 ] && echo "ok: check-windows-pins" || exit 1
