# Install cheapshot (for coding agents)

You are installing cheapshot for the person you are working with. Show them the full plan of changes and get their approval before you run or write anything.

1. Check that macOS is 13 or newer (`sw_vers -productVersion`). Stop and tell them if it isn't.
2. Install the binary: `brew install all-caps-dev/tap/cheapshot`. Video reading also needs ffmpeg (`brew install ffmpeg`), so ask first. If cheapshot was already installed, run `cheapshot --version`: below 0.7.1, offer `brew upgrade all-caps-dev/tap/cheapshot`, since `#pixels` needs 0.7.1. If the Claude Code plugin is installed too, hold that upgrade until step 3 has updated the plugin.
3. If you are Claude Code, run `claude plugin marketplace add all-caps-dev/cheapshot`, then `claude plugin install cheapshot@all-caps-dev`, then tell them to start a new session. If the plugin was already installed, update it before the binary: run `claude plugin marketplace update all-caps-dev` and `claude plugin update cheapshot@all-caps-dev` first, then the `brew upgrade` from step 2. `#pixels` needs plugin 0.2.0. The plugin also works in the Claude desktop app's Code tab and in T3 Code, from that one install.
4. If you are another agent, add this stdio MCP server to your own MCP config: command `npx`, args `["-y", "cheapshot-mcp@0.1.7"]`. Show them the config change before saving it.
5. Test it with no screen capture: run `echo 'API_KEY=AKIAIOSFODNN7EXAMPLE' | cheapshot --text -` and show them the output. It should print `API_KEY=[AWS_KEY]`. Then run `cheapshot warm` to check that Vision works.

Never set `CHEAPSHOT_ALLOW_RAW`. Redaction stays on.
