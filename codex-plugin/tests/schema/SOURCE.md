# Vendored Codex hook schemas

The two JSON Schemas here are copied byte for byte from Codex. The hook tests read the output
schema to know which keys Codex accepts; nothing here runs Codex.

| File | Source |
|---|---|
| `pre-tool-use.command.input.schema.json` | `codex-rs/hooks/schema/generated/pre-tool-use.command.input.schema.json` |
| `pre-tool-use.command.output.schema.json` | `codex-rs/hooks/schema/generated/pre-tool-use.command.output.schema.json` |

- Repository: https://github.com/openai/codex
- Tag: `rust-v0.175.0`
- Commit: `e238de1bcd1053af0d24da373a37391f5dd4df63`
- [Apache-2.0 license](LICENSE) and [upstream notice](NOTICE) from the same commit

The schemas describe the wire shape only. Codex rejects more than they forbid: its parser
(`codex-rs/hooks/src/engine/output_parser.rs` at the same commit) treats `permissionDecision`
`ask`, `allow` without `updatedInput`, `updatedInput` without `allow`, a deny with a blank
reason, `continue: false`, `stopReason` and `suppressOutput` as invalid. `test-hook.sh` checks
those rules on every reply the hook prints.

To see whether a newer Codex changed them, run `sh scripts/codex-schema-drift.sh <codex checkout>`.
