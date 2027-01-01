# Working in this repository

The product is called cheapturn. Its old name was cheapshot, and some names keep the old word on purpose: read `docs/adr/0001-rename-cheapshot-to-cheapturn.md` before you change one. `python3 scripts/check-names.py` lists the names that stay and fails on a new one.

## Order on every page

Claude Code and the Claude desktop app come first in the README, the docs, the install guide and the landing page. Every other app comes after them.

## Agent skills

### Issue tracker

Issues and requests are GitHub issues on this repository. Pull requests are not treated as requests. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the root. See `docs/agents/domain.md`.
