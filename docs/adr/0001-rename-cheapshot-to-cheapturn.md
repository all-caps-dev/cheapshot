# Rename cheapshot to cheapturn, outside names only

We rename the project to cheapturn before its first public announcement. Another Mac screenshot app is already called cheapshot. What people see changes: the repository, the command, the plugins for Claude Code, Codex and Antigravity, the npm package, the Homebrew formula and the docs. Setting names that start with `CHEAPSHOT_`, the folder that holds the ledger, the MCP server's key and tool names, and names inside the code stay, so settings and savings history keep working.

## Considered options

- **Keep cheapshot.** No work now, but renaming after an announcement means moving everyone it brings in.
- **Rename everything inside as well.** About 5,500 lines in 471 files, with nothing a user would notice.
- **Keep the Claude Code plugin ids, `cheapshot` and `cheapshot-paste`, and change only `displayName`.** This was the first decision, and Claude Code's docs call it the safe way ([rename or remove a plugin](https://code.claude.com/docs/en/plugins/host-marketplace#rename-or-remove-a-plugin)). Changed on December 31, 2026, before the first release under the new name: everyone who arrives now would type an old name to install the new product, and almost nobody has the old plugins.

## The Claude Code plugin ids

`cheapshot` is now `cheapturn`, and `cheapshot-paste` is now `cheapturn-paste`. The marketplace keeps its name, `all-caps-dev`. We tested what happens to an existing install on Claude Code 2.1.358, with these plugins and a stand-in for the model that opens one image:

| After the marketplace update | With the `renames` map | Without it |
|---|---|---|
| First session | the image goes out as pixels | the image goes out as pixels |
| Every later session | text, the new plugins run | the image goes out as pixels |
| New plugins installed before the first session | text | text, but the old plugins stay in the list with an error |

So `.claude-plugin/marketplace.json` has the map, and its entries stay for good. The map does not cover the first session. That is why the install page says to uninstall the old plugins and install the new ones.

## The Codex and Antigravity plugin ids

Both are now `cheapturn` too, changed the same day for the same reason. Codex keys a plugin's settings by [`plugin-name@marketplace-name`](https://developers.openai.com/plugins/build/plugins.md), so they move to `[plugins."cheapturn@all-caps-dev"]`. Antigravity names a plugin's folder and its MCP server after the plugin ([`<plugin-name>_<server-key>`](https://antigravity.google/docs/build-plugins#mcp-servers)), so the server `cheapshot_ocr` is now `cheapturn_ocr`, and a saved permission rule is now `mcp(cheapturn_ocr/*)`. The tools in it keep their names. Neither has a `renames` map here: remove the old plugin, then install the new one.

## Consequences

- The code, its settings and the MCP tool names will keep saying cheapshot. That is deliberate, not an unfinished rename.
- The binary answers to two names: `cheapturn`, and `cheapshot` as a link to it. Hooks, the MCP server and the proxies call the second name, because old and new versions both have it. Called that way, the binary prints `cheapshot:` in its messages and its help, which installed hooks look for.
- The full ids of the plugin's MCP tools follow the plugin id: `mcp__plugin_cheapshot_cheapshot__cheapshot_ocr` is now `mcp__plugin_cheapturn_cheapshot__cheapshot_ocr`. A saved permission rule needs the new one.
- `scripts/check-names.py` lists every old name that stays, with the reason, and fails on a new one.
