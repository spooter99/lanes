"""Made-up Claude Code configuration for the demo's accounts: settings, rules, hooks, connections, plugins,
skills, instructions and notes, so every part of Settings has something to show. The keys in it are made up too."""
import json, os, re

def write(home):
    def put(path, text):
        path = f"{home}/{path}"; os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "w").write(text if isinstance(text, str) else json.dumps(text, indent=2))
    work, personal, main = ".claude-accounts/work", ".claude-accounts/personal", ".claude"
    shop, api = f"{home}/projects/shop", f"{home}/projects/api"
    memory = f"{work}/projects/" + re.sub(r"[^A-Za-z0-9]", "-", shop) + "/memory"

    put(f"{work}/settings.json", {
        "model": "opus", "language": "english", "env": {"MADE_UP_KEY": "not-a-real-key"},
        "permissions": {"allow": ["Bash(npm run *)", "Bash(git diff *)", "WebFetch(domain:docs.swift.org)", "mcp__notion__*"], "ask": ["Bash(git push *)"], "deny": ["Read(./.env)", "Read(./secrets/**)"],
                        "additionalDirectories": [f"{home}/projects/notes"]},
        "hooks": {"PostToolUse": [{"matcher": "Edit|Write", "hooks": [{"type": "command", "command": "npx prettier --write"}]}],
                  "Stop": [{"hooks": [{"type": "command", "command": "~/.claude/hooks/done-sound.sh --key not-a-real-key"}]}]},
        "enabledPlugins": {"review-kit@acme-tools": True, "design-notes@acme-tools": False, "changelog@acme-tools": True}, "promptSuggestionEnabled": False})
    put(f"{personal}/settings.json", {"model": "sonnet", "outputStyle": "Explanatory", "attribution": {"commit": "", "pr": ""}})
    put(f"{main}/settings.json", {"permissions": {"allow": ["Bash(ls *)"]}})
    put(f"{main}/CLAUDE.md", "# How I like things\n\n- Short answers first, detail when I ask\n- Metric units\n")
    put(".claude.json", {"mcpServers": {"calendar": {"type": "http", "url": "https://mcp.calendar.example.com/mcp"}}})

    put(f"{work}/.claude.json", {
        "mcpServers": {"notion": {"type": "http", "url": "https://mcp.notion.com/mcp"}, "airtable": {"command": "npx", "args": ["-y", "airtable-mcp-server"], "env": {"AIRTABLE_API_KEY": "not-a-real-key"}},
                       "status-page": {"type": "http", "url": "https://status.example.invalid/mcp", "headers": {"Authorization": "Bearer not-a-real-key"}}},
        "projects": {shop: {"hasTrustDialogAccepted": True, "mcpServers": {"postgres": {"command": "uvx", "args": ["postgres-mcp", "--url", "postgres://not-a-real-password@localhost/shop"]}}}, api: {"hasTrustDialogAccepted": True}}})
    put(f"{shop[len(home) + 1:]}/.mcp.json", {"mcpServers": {"sentry": {"type": "http", "url": "https://mcp.sentry.dev/mcp"}}})

    installs = {}
    for name, version, what in (("review-kit", "1.4.0", "Reviews a change before you push it, and says what could break."), ("design-notes", "0.3.1", "Keeps notes on colours, type and spacing as you decide them."),
                                ("changelog", "2.0.0", "Writes the changelog from your commits.")):
        folder = f"{work}/plugins/cache/acme-tools/{name}/{version}"
        put(f"{folder}/.claude-plugin/plugin.json", {"name": name, "version": version, "description": what})
        put(f"{folder}/skills/{name}/SKILL.md", f"---\ndescription: {what}\n---\n")
        installs[f"{name}@acme-tools"] = [{"scope": "user", "installPath": f"{home}/{folder}", "version": version}]
    put(f"{work}/plugins/cache/acme-tools/review-kit/1.4.0/.mcp.json", {"mcpServers": {"ci": {"type": "http", "url": "https://ci.example.com/mcp"}}})
    put(f"{work}/plugins/cache/acme-tools/review-kit/1.4.0/agents/reader.md", "---\nname: reader\ndescription: Reads the change first\n---\n")
    put(f"{work}/plugins/installed_plugins.json", {"version": 2, "plugins": installs})

    put(f"{work}/skills/release/SKILL.md", "---\nname: release\ndescription: Ships a new version of the shop, from the changelog to the tag\n---\n\n# Releasing the shop\n\n1. Run every test\n2. Bump the version in `package.json`\n3. Write the changelog from the commits since the last tag\n4. Tag it, and ask before pushing\n")
    put(f"{work}/skills/receipt-copy/SKILL.md", "---\ndescription: The words on receipts and emails, in our tone\n---\n\nFriendly, short, no exclamation marks.\n")
    put(f"{work}/commands/tidy.md", "---\ndescription: Sorts imports and removes what isn't used\n---\n\nTidy the files changed since the last commit.\n")
    put(f"{work}/agents/reviewer.md", "---\nname: reviewer\ndescription: Reads a change with fresh eyes and lists what could go wrong\ntools: Read, Grep\n---\n\nYou review changes.\n")
    put(f"{work}/output-styles/plain.md", "---\nname: Plain words\ndescription: No jargon, short sentences\nkeep-coding-instructions: true\n---\n\nWrite plainly.\n")

    put(f"{work}/CLAUDE.md", "# For every project\n\n- Use **pnpm**, never npm\n- Money is in cents, and rounded once, at the end\n- Ask before adding a dependency\n\n## Commits\n\nOne thing in each, and the first line says what changes for the person.\n")
    put(f"{work}/rules/tests.md", "---\npaths:\n  - \"**/*.test.ts\"\n---\n\nEach test says what it's for in its name.\n")
    put(f"{shop[len(home) + 1:]}/CLAUDE.md", "# The shop\n\nA small online shop for coffee.\n\n| Folder | What's there |\n|:--|:--|\n| `src` | The site |\n| `src/cart.ts` | Totals and rounding |\n\nRun `npm test` before saying it's done.\n")
    put(f"{api[len(home) + 1:]}/AGENTS.md", "# The API\n\nEvery call goes through `withRetry`.\n")
    put(f"{memory}/MEMORY.md", "- [Totals](totals.md): where rounding happens\n- [Tests](test_command.md): how to run them\n")
    put(f"{memory}/totals.md", "---\nname: Totals are rounded once\ndescription: Rounding each line first made orders a cent off\ntype: project\n---\n\nAdd the lines first, then round, in `src/cart.ts`. Refunds use the same function.\n")
    put(f"{memory}/test_command.md", "---\nname: How to run the tests\ndescription: npm test, and cart alone with -- cart\ntype: reference\n---\n\n`npm test` runs all of them.\n")

    # Personal takes a few things from the main folder.
    accounts = f"{home}/Library/Application Support/Lanes/accounts.json"
    state = json.load(open(accounts))
    for account in state["accounts"]:
        if account["name"] == "Personal": account["sharing"] = dict(account["sharing"], instructions=True, mcpServers=True)
    json.dump(state, open(accounts, "w"))
