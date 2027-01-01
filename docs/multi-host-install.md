# Installing cheapturn on each host and surface

TLDR: one page for the install step on Claude Code, Codex and Antigravity, on the CLI, the desktop app and T3 Code (and the Antigravity IDE), with a status for each path. Anything marked unconfirmed waits on a live check before anyone relies on it.

The binary install is the same on every host:

```bash
brew install all-caps-dev/tap/cheapturn
```

The agent-facing steps are in [install/AGENT-INSTALL.md](../install/AGENT-INSTALL.md). The Codex config, its limits and its MCP table are in [site/src/content/docs/codex.md](../site/src/content/docs/codex.md). Neither page's `cheapturn-mcp` version is repeated here: the pin belongs on those pages.

Status key:

- confirmed: a live run recorded it, or it is the shipped path this repo already carries.
- unconfirmed: checked from source or docs only, or not yet run on that surface.

One live check is open: CHE-800, the maintainer's own Antigravity retest. Until it passes, the rows it covers stay unconfirmed.

## Claude Code

| Surface | Install step | Status |
|---|---|---|
| CLI | `brew install all-caps-dev/tap/cheapturn`, then `cheapturn setup`, then start a new session. By hand, in place of setup: `claude plugin marketplace add all-caps-dev/cheapturn`, then `claude plugin install cheapturn@all-caps-dev` and `claude plugin install cheapturn-paste@all-caps-dev --scope user`. | confirmed |
| Desktop app | Nothing extra: the Code tab runs Claude Code and loads the same plugin. | confirmed |
| T3 Code | Nothing extra: T3 Code's Claude provider runs Claude Code underneath, so the plugin above reaches it with hooks, skill and MCP tools. | confirmed |

## Codex

| Surface | Install step | Status |
|---|---|---|
| CLI | Add the `[mcp_servers.cheapshot]` table and `[features] view_image = false` to `~/.codex/config.toml` as [site/src/content/docs/codex.md](../site/src/content/docs/codex.md) sets out, with the binary installed by brew first. Tried in Codex CLI 0.175.0 on 2026-12-10. | confirmed |
| Desktop app | Settings > MCP servers > Add server (STDIO) adds the table only; add the timeouts and the `[features]` line by hand. A thin PATH may need `npx` by absolute path, as the same page shows. | unconfirmed |
| T3 Code | Works today through the MCP server: the [MCP server page](https://docs.cheapturn.app/mcp/) is the tested route for T3's non-Claude providers. For the full config: T3's default Codex instance (id `codex`) sets no `CODEX_HOME` unless T3 is given a home path for it, so it reads `~/.codex` like the CLI; any other instance runs with `CODEX_HOME` at `~/.t3/userdata/providers/codex/<id>/shadow`, an auth overlay over the shared home (read from T3 Code 0.1.15's bundle). Whether Codex reads config from a shadow home has not been checked. | MCP server: confirmed. Full config: unconfirmed |

The Codex config was checked against Codex rust-v0.175.0 source on 2026-12-09 and tried in Codex CLI 0.175.0 on 2026-12-10. The IDE extension, the desktop app and a T3 instance with a shadow home have not been checked.

## Antigravity

| Surface | Install step | Status |
|---|---|---|
| CLI | Install the agy plugin from the `agy-plugin` folder, as its [README](../agy-plugin/README.md) sets out. The plugin ran live on agy 1.5.28: the hook fired, images came back as text and the MCP tools ran. An agent retest on agy 1.5.30, in a throwaway config folder through `agy acp`, confirmed the two fixes from that run (a pass prints nothing instead of an empty object, and the `SessionStart` reply no longer panics); [agy-plugin/tests/SOURCE.md](../agy-plugin/tests/SOURCE.md) has the record. Unconfirmed until CHE-800, the maintainer's own run, passes. | unconfirmed |
| Desktop app | The same plugin in the Antigravity desktop app. Whether a thin PATH breaks a bare `npx` there is unproven. | unconfirmed |
| Antigravity IDE | Remove the old `cheapshot` folder first, if you have it: old and new must not both be there. Put the `agy-plugin` folder in `~/.gemini/config/plugins/` (all IDE windows) or `.agents/plugins/` in the project root, as Google's plugins page sets out for the standalone IDE. That page lists only workspace and global `hooks.json` for the IDE, no plugin-level hooks (CHE-878), so the read hook may not load there. Until a live run shows it fires, assume an image or PDF the agent reads with `read_file` in the IDE reaches the model as pixels, with no redaction and no deny: have the agent call the `cheapshot_ocr` MCP tool on the file path instead. The IDE does load a workspace or global `hooks.json`; wiring the read hook there is untested. | unconfirmed |
| T3 Code | Works today through the MCP server, as the [MCP server page](https://docs.cheapturn.app/mcp/) sets out. For the plugin: T3 gives Antigravity its own home at `~/.t3/userdata/providers/antigravity/<id>/config/`. Bridge `~/.gemini/config/plugins` in through `plugins.json` there, or install into the provider's own `config/plugins/` directory. Whether plugin hooks load in ACP mode is unknown. | MCP server: confirmed. Plugin: unconfirmed |

Known limit (CHE-885, seen on the CLI): agy 1.5.30 does not wait for plugin MCP servers before the first model call, so a prompt sent in the first few seconds can find no cheapturn MCP tools, and in one of two runs the server started only when turned on by hand. Where the read hook loads (the CLI, and the App per Google's docs) it does not need the MCP server, so `read_file` on an image should still return text; in the IDE, where the hook is unverified, it may not. Before the first image prompt, check the cheapturn MCP server is on; if the tools are missing, turn it on and resend.

## T3 Code

T3 Code gives Antigravity its own home, and non-default Codex instances a shadow home:

```text
~/.t3/userdata/providers/antigravity/<id>/
~/.t3/userdata/providers/codex/<id>/shadow
```

An install into `~/.gemini/config/` does not reach T3's Antigravity provider. T3's default Codex instance has no folder here and reads `~/.codex`. The [MCP server route](https://docs.cheapturn.app/mcp/) works for both providers today.

| Surface | Install step | Status |
|---|---|---|
| CLI | T3 Code's server runs the Claude provider on Claude Code underneath, so the Claude Code plugin covers it with no separate install. | confirmed |
| Desktop app | The T3 Code app uses the same provider homes as the server; the Claude provider is covered by the plugin. | confirmed |
| T3 Code | Antigravity and Codex: the MCP server works today. Provider homes: Antigravity's home is separate and confirmed by `agy acp --gemini-dir`, but the `plugins.json` bridge and ACP hook loading are not yet confirmed live (CHE-800). Codex: the default instance reads `~/.codex`; whether a shadow home's config is read has not been checked. | MCP server: confirmed. Plugin and full config: unconfirmed |

The helper prints what it would do and writes nothing:

```bash
sh scripts/t3-install-helper.sh --host agy --t3-home ~/.t3/userdata
```

For `agy` it names each `providers/antigravity/<id>/config/plugins.json` it would write or extend with `entries: [{"path": "~/.gemini/config/plugins"}]`. For `codex` it names the default instance's home (`~/.codex`), then the `providers/codex/<id>/shadow` home of each other instance folder (a folder named `codex` is the default instance and is skipped), and says that config there has not been checked live (it prints this as waiting on CHE-797). T3 makes `shadow/` when the instance first runs, so a missing one is reported as not created yet. It exits 2 on a missing or unknown `--host`, a missing `--t3-home`, or a `--t3-home` that is not a folder; it exits 1 when a provider folder, an instance folder under it, or an agy instance's `config/` exists but cannot be read, and for `agy` when no provider folders are found (`codex` always has the default instance, so it otherwise exits 0). `--apply` is refused until the live T3 check confirms the paths: it prints one line and exits 3.

Test the helper with:

```bash
sh scripts/test-t3-install-helper.sh
```

CI runs it through `scripts/check-workflows.sh`. It also runs under `dash` when `dash` is installed, and proves the fake T3 home is byte-identical before and after every run.
