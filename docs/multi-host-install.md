# Installing cheapshot on each host and surface

TLDR: one page for the install step on Claude Code, Codex and Antigravity, on the CLI, the desktop app and T3 Code, with a status for each path. Anything marked unconfirmed waits on a live check before anyone relies on it.

The binary install is the same on every host:

```bash
brew install all-caps-dev/tap/cheapshot
```

The agent-facing steps are in [install/AGENT-INSTALL.md](../install/AGENT-INSTALL.md). The Codex config, its limits and its MCP table are in [site/src/content/docs/codex.md](../site/src/content/docs/codex.md). Neither page's `cheapshot-mcp` version is repeated here: the pin belongs on those pages.

Status key:

- confirmed: a live run recorded it, or it is the shipped path this repo already carries.
- unconfirmed: checked from source or docs only, or not yet run on that surface.

Open live checks: CHE-800 (Antigravity retest, PR #274) and CHE-797 (Codex hold checks, PR #278). Until they pass, the rows they cover stay unconfirmed.

## Claude Code

| Surface | Install step | Status |
|---|---|---|
| CLI | `brew install all-caps-dev/tap/cheapshot`, then `claude plugin marketplace add all-caps-dev/cheapshot`, then `claude plugin install cheapshot@all-caps-dev`, then restart Claude Code. | confirmed |
| Desktop app | Nothing extra: the Code tab runs Claude Code and loads the same plugin. | confirmed |
| T3 Code | Nothing extra: T3 Code's Claude provider runs Claude Code underneath, so the plugin above reaches it with hooks, skill and MCP tools. | confirmed |

## Codex

| Surface | Install step | Status |
|---|---|---|
| CLI | Add the `[mcp_servers.cheapshot]` table and `[features] view_image = false` to `~/.codex/config.toml` as [site/src/content/docs/codex.md](../site/src/content/docs/codex.md) sets out, with the binary installed by brew first. | unconfirmed |
| Desktop app | Settings > MCP servers > Add server (STDIO) adds the table only; add the timeouts and the `[features]` line by hand. A thin PATH may need `npx` by absolute path, as the same page shows. | unconfirmed |
| T3 Code | T3 sets its own `CODEX_HOME` (`CodexManagedRuntime.ts:94`), so the config above must be written into that home, not `~/.codex`. Wait for the live check to name the path before installing. | unconfirmed |

The Codex config was checked against Codex rust-v0.175.0 source on 2026-12-09 and has not been run on Codex yet. The T3 `CODEX_HOME` value is the open question on CHE-797.

## Antigravity

| Surface | Install step | Status |
|---|---|---|
| CLI | Install the agy plugin from PR #274 once it lands (base main has no `agy-plugin` folder yet). The plugin ran live on agy 1.5.28: the hook fired, images came back as text and the MCP tools ran. Two fixes from that run are not yet confirmed live: an empty object read as deny, and a `SessionStart` reply that panicked. Unconfirmed until #274 lands and CHE-800 reruns it with both fixes. | unconfirmed |
| Desktop app | The same plugin in the Antigravity desktop app. Whether a thin PATH breaks a bare `npx` there is unproven. | unconfirmed |
| T3 Code | T3 gives Antigravity its own home at `~/.t3/userdata/providers/antigravity/<id>/config/`. Bridge `~/.gemini/config/plugins` in through `plugins.json` there, or install into the provider's own `config/plugins/` directory. Whether plugin hooks load in ACP mode is unknown. | unconfirmed |

## T3 Code

T3 Code gives each provider its own home:

```text
~/.t3/userdata/providers/<provider>/<id>/
```

An install into `~/.gemini/config/` or `~/.codex/` does not reach T3 Code when T3 overrides the provider home.

| Surface | Install step | Status |
|---|---|---|
| CLI | T3 Code's server runs the Claude provider on Claude Code underneath, so the Claude Code plugin covers it with no separate install. | confirmed |
| Desktop app | The T3 Code app uses the same provider homes as the server; the Claude provider is covered by the plugin. | confirmed |
| T3 Code | Provider homes: Antigravity's home is separate and confirmed by `agy acp --gemini-dir`, but the `plugins.json` bridge and ACP hook loading are not yet confirmed live (CHE-800). Codex: T3 sets `CODEX_HOME`, and the value is not yet confirmed (CHE-797). | unconfirmed |

The helper prints what it would do and writes nothing:

```bash
sh scripts/t3-install-helper.sh --host agy --t3-home ~/.t3/userdata
```

For `agy` it names each `providers/antigravity/<id>/config/plugins.json` it would write or extend with `entries: [{"path": "~/.gemini/config/plugins"}]`. For `codex` it names each `providers/codex/<id>` home found and says `CODEX_HOME` must be checked before installing into it. It exits 2 on a missing or unknown `--host`, a missing `--t3-home`, or a `--t3-home` that is not a folder; it exits 1 when no provider folders are found. `--apply` is refused until the live T3 check confirms the paths: it prints one line and exits 3.

Test the helper with:

```bash
sh scripts/test-t3-install-helper.sh
```

The test also passes under `dash` and proves the fake T3 home is byte-identical before and after every run.
