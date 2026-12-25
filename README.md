<img src="Support/AppIcon-1024.png" width="96" alt="">

# Lanes

**All your Claude Code sessions in one calm Mac window.** Read and write them as a chat, see at a glance which one needs you, and open what Claude makes beside the conversation. With one Claude account or several, side by side.

![A conversation in Lanes, with a page Claude made open beside it](docs/pictures/chat.png)

Lanes runs Anthropic's official Claude Code, unchanged, signed in by you. It never sees your sign-in, never sits between Claude Code and Anthropic, and sends nothing anywhere. [What Lanes touches, and what it never does](docs/TRUST.md). Lanes isn't made or endorsed by Anthropic.

**[Install it](INSTALL.md)**, on macOS 14 or later.

## What it's like

- **A chat, with the real thing underneath.** Messages, each step Claude took, changes line by line, code with a Copy button. When Claude Code asks something, you answer with a click or a key. Comment on changed lines, ask something on the side, go back, or branch off. ⌥⌘T shows the terminal: it's the same session.
- **Claude at work, as it happens.** Each agent has its own line, with what it's doing now. A workflow shows its phases and everyone in them. You see how far a long command is.
- **What Claude makes, beside the chat.** Web pages, documents, pictures, PDFs, tables and code open next to it, and follow along as Claude changes them. Files it sends you can be dragged straight into another app.
- **Nothing gets lost.** "Needs you" lists every session that's waiting, with what it's asking. ⌘J goes to the next, ⌘K to anything. All your saved conversations are there, whoever started them, and writing to one continues it.
- **Light on your Mac.** Quiet sessions go to sleep and wake when you write to them.
- **Several at once.** Up to eight side by side. A session can have its own copy of the project, so two can't overwrite each other's work.
- **Every language.** Arabic and other right-to-left text reads and types properly.
- **Settings you can find.** Lanes', Claude Code's and each account's, in one place with a search: the model, permissions, connections, plugins and skills.
- **On a schedule.** "Every weekday at 9, in this folder, with this message."

![A workflow under way: its phases, and what each agent is doing](docs/pictures/work.png)

![Settings](docs/pictures/settings.png)

## Several accounts

Work and personal, say. Each account is a Claude Code folder of its own, which is [Anthropic's documented way](https://code.claude.com/docs/en/authentication) to stay signed in to more than one, with its own sign-in, history and browser profile.

- If you like, they share one memory, instructions, skills, settings and MCP servers, so Claude knows the same things in each. You choose what, for each account.
- Lanes never moves work between accounts, never adds their usage up, and never switches when one reaches its limit. It shows the limit, and what Anthropic offers.

## Building it

You need Xcode. You don't need a Claude account, even to try it: the demo has made-up accounts and a stand-in for Claude Code.

```bash
make run                          # build it and open it
make test                         # the tests
scripts/demo/review.sh build && scripts/demo/review.sh start    # the demo
```

[CONTRIBUTING.md](CONTRIBUTING.md) says how to help. [AGENTS.md](AGENTS.md) has the layout, the hard rules and what testing has found. [CHANGELOG.md](CHANGELOG.md) says what's new.

## Licence

[MIT](LICENSE). [What's inside](docs/LICENCES.md) has its own.

Claude and Claude's mark belong to Anthropic. The mark is in Lanes' icon and shows when Claude works; the licence doesn't cover it. Lanes is an independent project: Anthropic didn't make it, doesn't endorse it and has nothing to do with its support. To build Lanes with its own icon: `make icon ICON=lanes`.
