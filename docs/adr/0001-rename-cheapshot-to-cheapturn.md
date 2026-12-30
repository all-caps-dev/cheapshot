# Rename cheapshot to cheapturn, outside names only

We rename the project to cheapturn before its first public announcement. Another Mac screenshot app is already called cheapshot. What people see changes: the repository, the command, the name shown for the plugins, the npm package, the Homebrew formula and the docs. Setting names that start with `CHEAPSHOT_`, the folder that holds the ledger, plugin ids, MCP tool names and names inside the code stay, so existing installs, saved permissions and savings history keep working.

## Considered options

- **Keep cheapshot.** No work now, but renaming after an announcement means moving everyone it brings in.
- **Rename everything inside as well.** About 5,500 lines in 471 files, with nothing a user would notice.
- **Rename the plugin ids too, with Claude Code's `renames` map.** Tested on Claude Code 2.1.357 with a stand-in plugin: in the first session after the marketplace updates, neither the old nor the new plugin's Read hook ran, and an image reached the model as pixels. Claude Code's docs say to change `displayName` and keep `name` ([rename or remove a plugin](https://code.claude.com/docs/en/plugins/host-marketplace#rename-or-remove-a-plugin)), so that is what we do.

## Consequences

- The code, its settings and the plugin ids will keep saying cheapshot. That is deliberate, not an unfinished rename.
- The binary answers to two names: `cheapturn`, and `cheapshot` as a link to it. Hooks, the MCP server and the proxies call the second name, because old and new versions both have it. Called that way, the binary prints `cheapshot:` in its messages and its help, which installed hooks look for.
- `scripts/check-names.py` lists every old name that stays, with the reason, and fails on a new one.
