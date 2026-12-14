# Install cheapshot (for coding agents)

You are installing cheapshot for the person you are working with. Show them the full plan of changes and get their approval before you run or write anything.

1. Check that macOS is 13 or newer (`sw_vers -productVersion`). Stop and tell them if it isn't.
2. Install the binary: `brew install all-caps-dev/tap/cheapshot`. Video reading also needs ffmpeg (`brew install ffmpeg`), so ask first.
3. If you are Claude Code, run `claude plugin marketplace add all-caps-dev/cheapshot`, then `claude plugin install cheapshot@all-caps-dev`, then tell them to restart Claude Code.
4. If you are another agent, add this stdio MCP server to your own MCP config: command `npx`, args `["-y", "cheapshot-mcp@0.1.7"]`. Show them the config change before saving it.
5. Test it with no screen capture: run `echo 'API_KEY=AKIAIOSFODNN7EXAMPLE' | cheapshot --text -` and show them the output. It should print `API_KEY=[AWS_KEY]`. Then run `cheapshot warm` to check that Vision works.

Never set `CHEAPSHOT_ALLOW_RAW`. Redaction stays on.
