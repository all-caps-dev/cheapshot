# selfcheck

One command that checks a Mac's cheapshot install against the checkout it runs from, then runs
the headless checks. It prints one PASS/FAIL/SKIP table and exits 1 when anything failed.

```sh
node scripts/selfcheck/selfcheck.mjs            # inventory + local tests
node scripts/selfcheck/selfcheck.mjs --live     # also the live Codex and agy checks
```

Run it from an up-to-date clone of `main`: every installed piece is compared with that clone, and
the first row warns (WARN, exit code unchanged) when the clone has local changes in the compared
folders or is not at `origin/main` as last fetched.
Needs Node 22.18 or newer, git and the cheapshot binary. It changes nothing; each FAIL row comes
with the command that fixes it, printed under the table.

## What it checks

| Check | Installed copy | Compared with |
|---|---|---|
| Claude Code plugins | every `cheapshot` and `cheapshot-paste` entry in each Claude home's `plugins/installed_plugins.json` | `plugin/`, `paste-plugin/` (version and every file but `tests/`) |
| `--plugin-dir` copies | folders that running `claude` processes load with `--plugin-dir`, plus `CHEAPSHOT_SELFCHECK_PLUGIN_DIRS` | the same folders |
| Antigravity plugin | `~/.gemini/config/plugins/cheapshot` | `agy-plugin/` |
| Codex image guard | `/etc/codex/cheapshot/guard.py`, `cheapshot-view-image.sh` (sha256) | `codex-guard/guard.py`, `codex-plugin/hooks/cheapshot-view-image.sh` |
| Proxy clones | the checkout the generated `agy` launcher runs, plus `CHEAPSHOT_SELFCHECK_PROXY_CLONES` (name the codex desktop launcher's checkout there) | `agy-proxy/src/`, `codex-proxy/src/` |
| cheapshot binary | `cheapshot --version` and `--help` | `cheapshotBaseVersion`; the subcommands the plugins call |
| cheapshot-mcp | the pin in the three plugin MCP configs | npm: FAIL when the pin is not published, WARN when npm has a newer version |

Then, unless `--no-local`: the paste plugin's tests (`claude plugin test paste-plugin`) and the
`#pixels` hook test against the real binary (`plugin/tests/test-pixels.sh` with `PIXELS_BIN`).

With `--live`, four checks send one short prompt each to the real model, with the synthetic image
`fixtures/aws-key.png` (a fake AWS key, drawn by `make-fixture.swift`):

| Check | Passes when |
|---|---|
| codex-proxy, image | the proxy marks itself, forwards no image item, and the model quotes `[AWS_KEY]` |
| codex-proxy, `#pixels` | the turn is refused with "#pixels is not supported in Codex" |
| codex app-server, no proxy | every model in the managed catalog is text-only (SKIP when no guard is installed) |
| agy launcher, ACP | the proxy marks itself, forwards no image item, and the model quotes `[AWS_KEY]` |

Every live check fails if the fake key, or its 16-character body in any case or spacing, appears anywhere in the output. Any line that holds the key in any
form is withheld from the console and the logs. Steps that use Vision run through `scripts/vision-lock.sh`, so set
`CHEAPSHOT_VISION_LOCK` on a Mac that also runs Vision tests.

The GUI checks (Claude desktop, VS Code, T3 Code, ChatGPT) are not scripted.

## Settings

Run `node scripts/selfcheck/selfcheck.mjs --help` for the full list. Lists are colon-separated.

| Variable | Default |
|---|---|
| `CHEAPSHOT_SELFCHECK_CLAUDE_HOMES` | `~/.claude` |
| `CHEAPSHOT_SELFCHECK_PLUGIN_DIRS` | none (running processes are always read) |
| `CHEAPSHOT_SELFCHECK_AGY_PLUGIN` | `~/.gemini/config/plugins/cheapshot` |
| `CHEAPSHOT_SELFCHECK_CODEX_GUARD` | `/etc/codex/cheapshot` |
| `CHEAPSHOT_SELFCHECK_AGY_LAUNCHER` | `~/.cheapshot/agy-proxy/agy` |
| `CHEAPSHOT_SELFCHECK_PROXY_CLONES` | none |
| `CHEAPSHOT_SELFCHECK_CODEX_PROXY` | this checkout's `codex-proxy/src/proxy.ts` |
| `CHEAPSHOT_SELFCHECK_CODEX_BIN` | `codex` on PATH |
| `CHEAPSHOT_BIN` | `cheapshot` on PATH |

`node --test scripts/selfcheck/test/*.test.mjs` runs its tests.
